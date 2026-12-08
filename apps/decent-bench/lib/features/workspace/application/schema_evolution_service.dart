import '../domain/schema_evolution_models.dart';
import '../domain/schema_models.dart';

/// Generates a reviewed migration plan between two schema snapshots (BEN-65).
///
/// The service only emits DDL that DecentDB documents as executable:
/// `CREATE TABLE`, `DROP TABLE`, `ALTER TABLE ... ADD/DROP COLUMN`,
/// `ALTER TABLE ... ALTER COLUMN TYPE` for INT64/FLOAT64/TEXT/BOOL families,
/// `CREATE/DROP INDEX`, and `CREATE [OR REPLACE]/DROP VIEW`. Anything it
/// cannot render safely is reported in [MigrationPlan.warnings] instead of
/// being emitted.
///
/// This class never executes SQL and never talks to the binding; it is a pure
/// function of the two snapshots.
class SchemaEvolutionService {
  const SchemaEvolutionService();

  /// Builds a migration plan that evolves [from] into [to].
  ///
  /// [fromVersionId] and [fromVersionLabel] are copied into the returned plan
  /// so the UI can show which recorded version the plan is based on. They are
  /// optional because a plan can also compare two live snapshots.
  MigrationPlan plan({
    required SchemaSnapshot from,
    required SchemaSnapshot to,
    String? fromVersionId,
    String? fromVersionLabel,
  }) {
    final statements = <MigrationStatement>[];
    final warnings = <String>[];

    final fromByName = <String, SchemaObjectSummary>{
      for (final object in from.objects) object.name: object,
    };
    final toByName = <String, SchemaObjectSummary>{
      for (final object in to.objects) object.name: object,
    };
    final fromIndexes = <String, IndexSummary>{
      for (final index in from.indexes) index.name: index,
    };
    final toIndexes = <String, IndexSummary>{
      for (final index in to.indexes) index.name: index,
    };

    final removedObjects = <SchemaObjectSummary>[
      for (final object in from.objects)
        if (!toByName.containsKey(object.name)) object,
    ];
    final addedObjects = <SchemaObjectSummary>[
      for (final object in to.objects)
        if (!fromByName.containsKey(object.name)) object,
    ];
    final removedTables = removedObjects
        .where((object) => object.isTable)
        .toList();
    final removedViews = removedObjects
        .where((object) => object.isView)
        .toList();
    final addedTables = addedObjects.where((object) => object.isTable).toList();
    final addedViews = addedObjects.where((object) => object.isView).toList();

    final droppedTableNames = <String>{
      for (final table in removedTables) table.name,
    };
    _warnAboutDependentsOfRemovedObjects(
      removedTableNames: droppedTableNames,
      removedViewNames: <String>{for (final view in removedViews) view.name},
      target: to,
      warnings: warnings,
    );

    // 1. Drop removed views before their dependencies disappear.
    for (final view in _orderViewsForDrop(removedViews)) {
      statements.add(
        MigrationStatement(
          sql: 'DROP VIEW ${_quoteIdentifier(view.name)};',
          description: 'Drop view ${view.name}.',
          destructive: true,
          backwardCompatible: false,
        ),
      );
      _warn(
        warnings,
        'Dropping view ${view.name} removes its definition; queries and '
        'dependent views may break.',
      );
    }

    // 2. Drop removed or changed indexes before table alterations, because
    // ALTER TABLE is rejected for tables that still define expression indexes.
    for (final name in _sortedIndexNames(fromIndexes, toIndexes)) {
      final before = fromIndexes[name];
      final after = toIndexes[name];
      if (before != null && droppedTableNames.contains(before.table)) {
        continue;
      }
      if (after != null && droppedTableNames.contains(after.table)) {
        continue;
      }
      final removed = before != null && after == null;
      final changed =
          before != null &&
          after != null &&
          _indexSignature(before) != _indexSignature(after);
      if (!removed && !changed) {
        continue;
      }
      if (changed &&
          _createIndexSql(
                after,
                _columnNamesForTable(after.table, from, to),
                <String>[],
              ) ==
              null) {
        // Keep the old index when the new definition cannot be rendered;
        // dropping it would silently remove an index the target still needs.
        _warn(
          warnings,
          'Index ${before.name} changed but its new definition cannot be '
          'rendered; the existing index was left in place and must be '
          'recreated manually.',
        );
        continue;
      }
      statements.add(
        MigrationStatement(
          sql: 'DROP INDEX ${_quoteIdentifier(before.name)};',
          description: changed
              ? 'Drop index ${before.name} before recreating its changed '
                    'definition.'
              : 'Drop index ${before.name}.',
          destructive: false,
          backwardCompatible: true,
        ),
      );
    }

    // 3. Drop removed tables, children before parents.
    final dropOrder = _orderTablesForCreate(removedTables, warnings).reversed;
    for (final table in dropOrder) {
      final rowCount = table.rowCount;
      final rowSuffix = rowCount == null
          ? 'all of its rows'
          : '$rowCount row(s)';
      statements.add(
        MigrationStatement(
          sql: 'DROP TABLE ${_quoteIdentifier(table.name)};',
          description: 'Drop table ${table.name}, deleting $rowSuffix.',
          destructive: true,
          backwardCompatible: false,
        ),
      );
      _warn(
        warnings,
        'Dropping table ${table.name} permanently deletes $rowSuffix.',
      );
      final referencingTables = <String>{
        for (final other in to.tables)
          if (other.name != table.name &&
              (other.foreignKeys.any(
                    (foreignKey) => foreignKey.referencedTable == table.name,
                  ) ||
                  other.columns.any((column) => column.refTable == table.name)))
            other.name,
      }.toList()..sort();
      if (referencingTables.isNotEmpty) {
        _warn(
          warnings,
          'Table(s) ${referencingTables.join(', ')} reference table '
          '${table.name} with a foreign key; DROP TABLE may be rejected until '
          'those constraints are removed.',
        );
      }
    }

    // 4. Create added tables, parents before children.
    final createOrder = _orderTablesForCreate(addedTables, warnings);
    for (final table in createOrder) {
      final sql = _createTableSql(table, toByName, warnings);
      if (sql == null) {
        continue;
      }
      statements.add(
        MigrationStatement(
          sql: sql,
          description: 'Create table ${table.name}.',
          destructive: false,
          backwardCompatible: true,
        ),
      );
    }

    // 5. Alter tables that exist on both sides.
    for (final name in _sortedCommonNames(fromByName, toByName)) {
      final fromObject = fromByName[name]!;
      final toObject = toByName[name]!;
      if (fromObject.kind != toObject.kind) {
        _warn(
          warnings,
          'Object $name changed kind from ${fromObject.kind.name} to '
          '${toObject.kind.name}; recreate it manually.',
        );
        continue;
      }
      if (fromObject.isView) {
        // View additions and replacements are emitted together in step 7 so a
        // changed view can depend on a view that is added by the same plan.
        continue;
      }
      _compareTableMetadata(fromObject, toObject, warnings);
      if (!_canAlterTable(
        toObject,
        to.indexesForObject(toObject.name),
        warnings,
      )) {
        continue;
      }
      _planColumnChanges(fromObject, toObject, statements, warnings);
    }

    // 6. Create added or changed indexes after their tables exist.
    for (final name in _sortedIndexNames(fromIndexes, toIndexes)) {
      final after = toIndexes[name];
      if (after == null) {
        continue;
      }
      final before = fromIndexes[name];
      final added = before == null;
      final changed =
          before != null && _indexSignature(before) != _indexSignature(after);
      if (!added && !changed) {
        continue;
      }
      final tableColumns = _columnNamesForTable(after.table, from, to);
      final sql = _createIndexSql(after, tableColumns, warnings);
      if (sql == null) {
        continue;
      }
      statements.add(
        MigrationStatement(
          sql: sql,
          description: changed
              ? 'Recreate index ${after.name} on table ${after.table}.'
              : 'Create index ${after.name} on table ${after.table}.',
          destructive: false,
          backwardCompatible: true,
        ),
      );
    }

    // 7. Create added views and replace changed view definitions, each after
    // the views they depend on.
    final changedViews = <SchemaObjectSummary>[
      for (final name in _sortedCommonNames(fromByName, toByName))
        if (fromByName[name]!.isView && toByName[name]!.isView) toByName[name]!,
    ];
    final viewsToWrite = <SchemaObjectSummary>[...addedViews, ...changedViews];
    for (final view in _orderViewsForCreate(viewsToWrite, warnings)) {
      final fromView = fromByName[view.name];
      if (fromView == null) {
        final sql = _createViewSql(view, toByName, warnings);
        if (sql == null) {
          continue;
        }
        statements.add(
          MigrationStatement(
            sql: sql,
            description: 'Create view ${view.name}.',
            destructive: false,
            backwardCompatible: true,
          ),
        );
        continue;
      }
      _planViewChange(fromView, view, toByName, statements, warnings);
    }

    _warnAboutTriggerChanges(from, to, warnings);

    return MigrationPlan(
      fromVersionId: fromVersionId,
      fromVersionLabel: fromVersionLabel,
      statements: statements,
      warnings: warnings,
      destructive: statements.any((statement) => statement.destructive),
    );
  }

  void _planColumnChanges(
    SchemaObjectSummary fromTable,
    SchemaObjectSummary toTable,
    List<MigrationStatement> statements,
    List<String> warnings,
  ) {
    final fromColumns = <String, SchemaColumn>{
      for (final column in fromTable.columns) column.name: column,
    };
    final toColumns = <String, SchemaColumn>{
      for (final column in toTable.columns) column.name: column,
    };
    final hasAddedColumns = toColumns.keys.any(
      (name) => !fromColumns.containsKey(name),
    );
    final hasDroppedColumns = fromColumns.keys.any(
      (name) => !toColumns.containsKey(name),
    );

    // Additions first so later changes can reference the new columns.
    for (final column in toTable.columns) {
      if (fromColumns.containsKey(column.name)) {
        continue;
      }
      _planAddedColumn(fromTable, column, statements, warnings);
    }

    for (final column in toTable.columns) {
      final before = fromColumns[column.name];
      if (before == null) {
        continue;
      }
      _planTypeChange(fromTable, toTable, before, column, statements, warnings);
      _planColumnProperties(toTable.name, before, column, warnings);
    }

    for (final column in fromTable.columns) {
      if (toColumns.containsKey(column.name)) {
        continue;
      }
      _planDroppedColumn(fromTable, column, statements, warnings);
    }

    if (hasAddedColumns && hasDroppedColumns) {
      _warn(
        warnings,
        'Renames are not detected: table ${toTable.name} has both added and '
        'removed columns. If a column was renamed, use ALTER TABLE ... RENAME '
        'COLUMN ... instead to preserve its data.',
      );
    }
  }

  void _planAddedColumn(
    SchemaObjectSummary table,
    SchemaColumn column,
    List<MigrationStatement> statements,
    List<String> warnings,
  ) {
    if (column.isGenerated) {
      _warn(
        warnings,
        'Column ${table.name}.${column.name} is a generated column; DecentDB '
        'does not support adding generated columns to an existing table, so '
        'manual migration required.',
      );
      return;
    }
    final type = _declarationType(column.type);
    if (type == null) {
      _warn(
        warnings,
        'Column ${table.name}.${column.name} has no usable type metadata; '
        'manual migration required.',
      );
      return;
    }
    final definition = StringBuffer('${_quoteIdentifier(column.name)} $type');
    if (column.notNull) {
      definition.write(' NOT NULL');
    }
    if (column.hasDefault) {
      definition.write(' DEFAULT ${column.defaultExpr!.trim()}');
    }
    statements.add(
      MigrationStatement(
        sql:
            'ALTER TABLE ${_quoteIdentifier(table.name)} ADD COLUMN '
            '${definition.toString()};',
        description: 'Add column ${table.name}.${column.name}.',
        destructive: false,
        backwardCompatible: !column.notNull || column.hasDefault,
      ),
    );
    if (column.notNull && !column.hasDefault) {
      _warn(
        warnings,
        'Adding NOT NULL column ${table.name}.${column.name} without a DEFAULT '
        'fails on a table that already contains rows; add it as nullable, '
        'backfill, then enforce NOT NULL manually.',
      );
    }
    if (column.primaryKey) {
      _warn(
        warnings,
        'Column ${table.name}.${column.name} is part of the primary key; '
        'DecentDB cannot add a primary key with ADD COLUMN, so manual '
        'migration required.',
      );
    }
    if (column.unique) {
      _warn(
        warnings,
        'Column ${table.name}.${column.name} declares UNIQUE; create the '
        'supporting unique index manually after the column exists.',
      );
    }
    if (column.hasForeignKey) {
      _warn(
        warnings,
        'Column ${table.name}.${column.name} declares a foreign key; add it '
        'manually with ALTER TABLE ... ADD CONSTRAINT.',
      );
    }
  }

  void _planTypeChange(
    SchemaObjectSummary fromTable,
    SchemaObjectSummary toTable,
    SchemaColumn before,
    SchemaColumn after,
    List<MigrationStatement> statements,
    List<String> warnings,
  ) {
    if (before.type.trim() == after.type.trim()) {
      return;
    }
    final fromFamily = _typeFamily(before.type);
    final toFamily = _typeFamily(after.type);
    if (fromFamily != null && fromFamily == toFamily) {
      return;
    }
    final label = '${toTable.name}.${after.name}';
    final keyColumn =
        _isKeyColumn(fromTable, after.name) ||
        _isKeyColumn(toTable, after.name);
    if (keyColumn) {
      _warn(
        warnings,
        'Type change for $label is not supported for primary-key or '
        'foreign-key columns; manual migration required.',
      );
      return;
    }
    if (before.isGenerated || after.isGenerated) {
      _warn(
        warnings,
        'Type change for $label targets a generated column; manual migration '
        'required.',
      );
      return;
    }
    if (fromFamily == null || toFamily == null) {
      _warn(
        warnings,
        'Type change for $label from ${before.type} to ${after.type} is not '
        'supported by DecentDB (ALTER COLUMN TYPE accepts only INT64, FLOAT64, '
        'TEXT, and BOOL); manual migration required.',
      );
      return;
    }
    final destructive = _isNarrowingTypeChange(fromFamily, toFamily);
    statements.add(
      MigrationStatement(
        sql:
            'ALTER TABLE ${_quoteIdentifier(toTable.name)} ALTER COLUMN '
            '${_quoteIdentifier(after.name)} TYPE $toFamily;',
        description:
            'Change type of $label from ${before.type} to ${after.type}.',
        destructive: destructive,
        backwardCompatible: false,
      ),
    );
    if (destructive) {
      _warn(
        warnings,
        'Type change for $label from $fromFamily to $toFamily may lose data; '
        'review the conversion before applying.',
      );
    }
  }

  void _planColumnProperties(
    String tableName,
    SchemaColumn before,
    SchemaColumn after,
    List<String> warnings,
  ) {
    final label = '$tableName.${after.name}';
    if (before.notNull != after.notNull) {
      _warn(
        warnings,
        'Column $label changed NOT NULL; DecentDB has no ALTER COLUMN SET/DROP '
        'NOT NULL, so manual migration required.',
      );
    }
    if ((before.defaultExpr ?? '') != (after.defaultExpr ?? '')) {
      _warn(
        warnings,
        'Column $label changed its DEFAULT expression; DecentDB has no ALTER '
        'COLUMN SET/DROP DEFAULT, so manual migration required.',
      );
    }
    if (before.unique != after.unique) {
      _warn(
        warnings,
        'Column $label changed UNIQUE; manage the unique index manually.',
      );
    }
    if ((before.generatedExpr ?? '') != (after.generatedExpr ?? '') ||
        before.generatedStored != after.generatedStored) {
      _warn(
        warnings,
        'Column $label changed its generated expression; manual migration '
        'required.',
      );
    }
    if (before.autoIncrement != after.autoIncrement) {
      _warn(
        warnings,
        'Column $label changed AUTOINCREMENT behavior; manual migration '
        'required.',
      );
    }
  }

  void _planDroppedColumn(
    SchemaObjectSummary table,
    SchemaColumn column,
    List<MigrationStatement> statements,
    List<String> warnings,
  ) {
    statements.add(
      MigrationStatement(
        sql:
            'ALTER TABLE ${_quoteIdentifier(table.name)} DROP COLUMN '
            '${_quoteIdentifier(column.name)};',
        description: 'Drop column ${table.name}.${column.name}.',
        destructive: true,
        backwardCompatible: false,
      ),
    );
    _warn(
      warnings,
      'Dropping column ${table.name}.${column.name} permanently deletes its '
      'data.',
    );
    if (_isKeyColumn(table, column.name)) {
      _warn(
        warnings,
        'Column ${table.name}.${column.name} is part of a primary or foreign '
        'key; review whether the key must be rebuilt first.',
      );
    }
  }

  void _planViewChange(
    SchemaObjectSummary fromView,
    SchemaObjectSummary toView,
    Map<String, SchemaObjectSummary> targetObjects,
    List<MigrationStatement> statements,
    List<String> warnings,
  ) {
    if ((fromView.sqlText ?? '').trim() == (toView.sqlText ?? '').trim()) {
      return;
    }
    final missing = <String>[
      for (final dependency in toView.viewDependencies)
        if (!targetObjects.containsKey(dependency)) dependency,
    ];
    if (missing.isNotEmpty) {
      _warn(
        warnings,
        'View ${toView.name} depends on missing object(s) ${missing.join(', ')}; '
        'its changed definition was not generated.',
      );
      return;
    }
    final body = _viewBody(toView);
    if (body == null) {
      _warn(
        warnings,
        'View ${toView.name} has no SQL text or DDL in the snapshot; its '
        'changed definition requires manual migration.',
      );
      return;
    }
    final beforeColumns = <String>[
      for (final column in fromView.columns) column.name,
    ];
    final afterColumns = <String>[
      for (final column in toView.columns) column.name,
    ];
    final sameShape = _sameStringList(beforeColumns, afterColumns);
    statements.add(
      MigrationStatement(
        sql:
            'CREATE OR REPLACE VIEW ${_quoteIdentifier(toView.name)} AS '
            '${_stripTrailingSemicolon(body)};',
        description: 'Replace the definition of view ${toView.name}.',
        destructive: false,
        backwardCompatible: sameShape,
      ),
    );
    if (!sameShape) {
      _warn(
        warnings,
        'View ${toView.name} changed its output columns; dependent queries '
        'may break.',
      );
    }
  }

  String? _createViewSql(
    SchemaObjectSummary view,
    Map<String, SchemaObjectSummary> targetObjects,
    List<String> warnings,
  ) {
    final missing = <String>[
      for (final dependency in view.viewDependencies)
        if (!targetObjects.containsKey(dependency)) dependency,
    ];
    if (missing.isNotEmpty) {
      _warn(
        warnings,
        'View ${view.name} depends on missing object(s) ${missing.join(', ')}; '
        'the CREATE VIEW statement was not generated.',
      );
      return null;
    }
    final body = _viewBody(view);
    if (body == null) {
      _warn(
        warnings,
        'View ${view.name} has no SQL text or DDL in the snapshot; create it '
        'manually.',
      );
      return null;
    }
    return 'CREATE VIEW ${_quoteIdentifier(view.name)} '
        'AS ${_stripTrailingSemicolon(body)};';
  }

  String? _viewBody(SchemaObjectSummary view) {
    final sqlText = view.sqlText?.trim();
    if (sqlText != null && sqlText.isNotEmpty) {
      return sqlText;
    }
    final ddl = view.ddl?.trim();
    if (ddl != null && ddl.isNotEmpty) {
      return ddl;
    }
    return null;
  }

  String? _createTableSql(
    SchemaObjectSummary table,
    Map<String, SchemaObjectSummary> targetObjects,
    List<String> warnings,
  ) {
    if (table.columns.isEmpty) {
      _warn(
        warnings,
        'Table ${table.name} has no column metadata; CREATE TABLE was not '
        'generated.',
      );
      return null;
    }
    final columnNames = <String>{
      for (final column in table.columns) column.name,
    };
    final declaredPrimaryKey = _primaryKeyColumns(table);
    final primaryKeyColumns = declaredPrimaryKey
        .where(columnNames.contains)
        .toList();
    if (primaryKeyColumns.length != declaredPrimaryKey.length) {
      _warn(
        warnings,
        'Table ${table.name} declares a primary key column that is missing '
        'from its column list; the primary key was not generated.',
      );
    }

    final simpleForeignKeys = <String, SchemaForeignKey>{};
    final compositeForeignKeys = <SchemaForeignKey>[];
    for (final foreignKey in table.foreignKeys) {
      if (foreignKey.columns.length == 1 &&
          foreignKey.referencedColumns.length == 1) {
        simpleForeignKeys.putIfAbsent(
          foreignKey.columns.single,
          () => foreignKey,
        );
      } else {
        compositeForeignKeys.add(foreignKey);
      }
    }
    for (final column in table.columns) {
      if (!column.hasForeignKey) {
        continue;
      }
      simpleForeignKeys.putIfAbsent(
        column.name,
        () => SchemaForeignKey(
          columns: <String>[column.name],
          referencedTable: column.refTable!,
          referencedColumns: <String>[column.refColumn!],
          onDelete: column.refOnDelete,
          onUpdate: column.refOnUpdate,
        ),
      );
    }

    final lines = <String>[];
    for (final column in table.columns) {
      final type = _declarationType(column.type);
      if (type == null) {
        _warn(
          warnings,
          'Column ${table.name}.${column.name} has no usable type metadata; '
          'TEXT was used as a placeholder.',
        );
      }
      final parts = <String>[_quoteIdentifier(column.name), type ?? 'TEXT'];
      if (column.notNull) {
        parts.add('NOT NULL');
      }
      if (column.unique) {
        parts.add('UNIQUE');
      }
      if (column.hasDefault) {
        parts.add('DEFAULT ${column.defaultExpr!.trim()}');
      }
      if (column.isGenerated) {
        parts.add(
          'GENERATED ALWAYS AS (${column.generatedExpr!.trim()}) '
          '${column.generatedStored ? 'STORED' : 'VIRTUAL'}',
        );
      }
      final foreignKey = simpleForeignKeys[column.name];
      if (foreignKey != null) {
        if (targetObjects.containsKey(foreignKey.referencedTable)) {
          final actions = _foreignKeyActions(foreignKey, table.name, warnings);
          parts.add(
            'REFERENCES ${_quoteIdentifier(foreignKey.referencedTable)}'
            '(${_quoteIdentifier(foreignKey.referencedColumns.single)})'
            '$actions',
          );
        } else {
          _warn(
            warnings,
            'Table ${table.name} references missing table '
            '${foreignKey.referencedTable} through a foreign key; the '
            'constraint was omitted.',
          );
        }
      }
      lines.add('  ${parts.join(' ')}');
    }
    if (primaryKeyColumns.isNotEmpty) {
      lines.add(
        '  PRIMARY KEY (${primaryKeyColumns.map(_quoteIdentifier).join(', ')})',
      );
    }
    for (final check in table.checks) {
      final expression = check.exprSql.trim();
      if (expression.isEmpty) {
        continue;
      }
      lines.add('  CHECK ($expression)');
    }
    if (table.checks.any((check) => check.name.isNotEmpty)) {
      _warn(
        warnings,
        'CHECK constraint names on table ${table.name} are not preserved in '
        'the generated CREATE TABLE statement.',
      );
    }
    for (final foreignKey in compositeForeignKeys) {
      final name = foreignKey.name == null
          ? 'Composite foreign key'
          : 'Composite foreign key ${foreignKey.name}';
      _warn(
        warnings,
        '$name on table ${table.name} cannot be rendered from the snapshot; '
        'add it manually with ALTER TABLE ... ADD CONSTRAINT.',
      );
    }
    final keyword = table.temporary ? 'CREATE TEMP TABLE' : 'CREATE TABLE';
    return '$keyword ${_quoteIdentifier(table.name)} (\n'
        '${lines.join(',\n')}\n'
        ');';
  }

  String _foreignKeyActions(
    SchemaForeignKey foreignKey,
    String tableName,
    List<String> warnings,
  ) {
    final buffer = StringBuffer();
    for (final entry in <String, String?>{
      'ON DELETE': foreignKey.onDelete,
      'ON UPDATE': foreignKey.onUpdate,
    }.entries) {
      final action = entry.value?.trim();
      if (action == null || action.isEmpty) {
        continue;
      }
      if (!_allowedForeignKeyActions.contains(action.toUpperCase())) {
        _warn(
          warnings,
          'Foreign key on table $tableName uses an unknown ${entry.key} '
          'action ($action); the action was omitted.',
        );
        continue;
      }
      buffer.write(' ${entry.key} $action');
    }
    return buffer.toString();
  }

  String? _createIndexSql(
    IndexSummary index,
    Set<String> tableColumns,
    List<String> warnings,
  ) {
    final table = index.table.trim();
    if (table.isEmpty) {
      _warn(
        warnings,
        'Index ${index.name} has no table metadata; create it manually.',
      );
      return null;
    }
    final columns = index.columns;
    if (columns.isEmpty) {
      _warn(
        warnings,
        'Index ${index.name} has no key columns in the snapshot; create it '
        'manually.',
      );
      return null;
    }
    for (final column in columns) {
      if (!_isPlainColumn(column, tableColumns)) {
        _warn(
          warnings,
          'Index ${index.name} uses expression or unknown column "$column"; '
          'the CREATE INDEX statement was not generated. Recreate the index '
          'manually.',
        );
        return null;
      }
    }
    for (final column in index.includeColumns) {
      if (!_isPlainColumn(column, tableColumns)) {
        _warn(
          warnings,
          'Index ${index.name} includes unknown column "$column"; the CREATE '
          'INDEX statement was not generated.',
        );
        return null;
      }
    }
    final kind = index.kind.trim().toLowerCase();
    if (kind == 'fulltext') {
      _warn(
        warnings,
        'Full-text index ${index.name} cannot be recreated from snapshot '
        'metadata because its WITH options are not captured; create it '
        'manually.',
      );
      return null;
    }
    if (kind == 'trigram' || kind == 'spatial') {
      if (columns.length != 1 ||
          index.includeColumns.isNotEmpty ||
          (index.predicateSql?.trim().isNotEmpty ?? false) ||
          index.unique) {
        _warn(
          warnings,
          'Index ${index.name} uses the $kind index kind with options that '
          'cannot be rendered from the snapshot; create it manually.',
        );
        return null;
      }
      return 'CREATE INDEX ${_quoteIdentifier(index.name)} ON '
          '${_quoteIdentifier(table)} USING $kind'
          '(${_quoteIdentifier(columns.single)});';
    }
    if (kind.isNotEmpty &&
        kind != 'btree' &&
        kind != 'b_tree' &&
        kind != 'b-tree') {
      _warn(
        warnings,
        'Index ${index.name} uses the unsupported index kind "$kind"; create '
        'it manually.',
      );
      return null;
    }
    final buffer = StringBuffer('CREATE ');
    if (index.unique) {
      buffer.write('UNIQUE ');
    }
    buffer.write(
      'INDEX ${_quoteIdentifier(index.name)} ON ${_quoteIdentifier(table)} '
      '(${columns.map(_quoteIdentifier).join(', ')})',
    );
    if (index.includeColumns.isNotEmpty) {
      buffer.write(
        ' INCLUDE (${index.includeColumns.map(_quoteIdentifier).join(', ')})',
      );
    }
    final predicate = index.predicateSql?.trim();
    if (predicate != null && predicate.isNotEmpty) {
      buffer.write(' WHERE $predicate');
    }
    buffer.write(';');
    return buffer.toString();
  }

  bool _canAlterTable(
    SchemaObjectSummary table,
    List<IndexSummary> targetIndexes,
    List<String> warnings,
  ) {
    final reasons = <String>[];
    if (table.checks.isNotEmpty) {
      reasons.add('CHECK constraints');
    }
    final tableColumns = <String>{
      for (final column in table.columns) column.name,
    };
    final expressionIndexes = <String>[
      for (final index in targetIndexes)
        if (index.columns.any(
          (column) => !_isPlainColumn(column, tableColumns),
        ))
          index.name,
    ];
    if (expressionIndexes.isNotEmpty) {
      reasons.add('expression index ${expressionIndexes.join(', ')}');
    }
    if (reasons.isEmpty) {
      return true;
    }
    _warn(
      warnings,
      'ALTER TABLE is rejected by DecentDB for table ${table.name} because it '
      'defines ${reasons.join(' and ')}; column changes require manual '
      'migration.',
    );
    return false;
  }

  void _compareTableMetadata(
    SchemaObjectSummary fromTable,
    SchemaObjectSummary toTable,
    List<String> warnings,
  ) {
    final beforePrimaryKey = _primaryKeyColumns(fromTable);
    final afterPrimaryKey = _primaryKeyColumns(toTable);
    if (!_sameStringList(beforePrimaryKey, afterPrimaryKey)) {
      _warn(
        warnings,
        'Primary-key changes on table ${toTable.name} require manual '
        'migration; DecentDB does not generate ADD/DROP PRIMARY KEY here.',
      );
    }
    final beforeForeignKeys = _foreignKeySignatures(fromTable);
    final afterForeignKeys = _foreignKeySignatures(toTable);
    if (!_sameStringSet(beforeForeignKeys, afterForeignKeys)) {
      _warn(
        warnings,
        'Foreign-key changes on table ${toTable.name} require manual '
        'migration.',
      );
    }
    final beforeChecks = <String>{
      for (final check in fromTable.checks)
        '${check.name}\u0000${check.exprSql.trim()}',
    };
    final afterChecks = <String>{
      for (final check in toTable.checks)
        '${check.name}\u0000${check.exprSql.trim()}',
    };
    if (!_sameStringSet(beforeChecks, afterChecks)) {
      _warn(
        warnings,
        'CHECK constraint changes on table ${toTable.name} require manual '
        'migration.',
      );
    }
  }

  void _warnAboutDependentsOfRemovedObjects({
    required Set<String> removedTableNames,
    required Set<String> removedViewNames,
    required SchemaSnapshot target,
    required List<String> warnings,
  }) {
    final removed = <String>{...removedTableNames, ...removedViewNames};
    if (removed.isEmpty) {
      return;
    }
    for (final view in target.views) {
      for (final dependency in view.viewDependencies) {
        if (!removed.contains(dependency)) {
          continue;
        }
        _warn(
          warnings,
          'View ${view.name} still depends on $dependency, which this plan '
          'drops; redefine the view first.',
        );
      }
    }
  }

  void _warnAboutTriggerChanges(
    SchemaSnapshot from,
    SchemaSnapshot to,
    List<String> warnings,
  ) {
    String signature(TriggerSummary trigger) {
      final events = List<String>.of(trigger.events)..sort();
      return <String>[
        trigger.targetName,
        trigger.name,
        trigger.timing.toLowerCase(),
        events.join(','),
        trigger.forEachRow ? 'row' : 'statement',
        trigger.actionSql.trim(),
      ].join('\u0000');
    }

    final before = <String>{
      for (final trigger in from.triggers) signature(trigger),
    };
    final after = <String>{
      for (final trigger in to.triggers) signature(trigger),
    };
    if (_sameStringSet(before, after)) {
      return;
    }
    _warn(
      warnings,
      'Trigger definitions changed; this plan does not generate CREATE/DROP '
      'TRIGGER statements, so review triggers manually.',
    );
  }

  List<SchemaObjectSummary> _orderTablesForCreate(
    List<SchemaObjectSummary> tables,
    List<String> warnings,
  ) {
    if (tables.length <= 1) {
      return List<SchemaObjectSummary>.of(tables);
    }
    final byName = <String, SchemaObjectSummary>{
      for (final table in tables) table.name: table,
    };
    final dependencies = <String, Set<String>>{
      for (final table in tables)
        table.name: <String>{
          for (final foreignKey in table.foreignKeys)
            if (foreignKey.referencedTable != table.name &&
                byName.containsKey(foreignKey.referencedTable))
              foreignKey.referencedTable,
          for (final column in table.columns)
            if (column.refTable != null &&
                column.refTable != table.name &&
                byName.containsKey(column.refTable))
              column.refTable!,
        },
    };
    final result = <SchemaObjectSummary>[];
    final remaining = Set<String>.of(byName.keys);
    while (remaining.isNotEmpty) {
      final ready = <String>[
        for (final name in remaining)
          if (dependencies[name]!.every((dep) => !remaining.contains(dep)))
            name,
      ]..sort();
      if (ready.isEmpty) {
        final leftover = remaining.toList()..sort();
        _warn(
          warnings,
          'Circular foreign keys among tables ${leftover.join(', ')}; '
          'creation order may need manual adjustment.',
        );
        result.addAll(<SchemaObjectSummary>[
          for (final name in leftover) byName[name]!,
        ]);
        break;
      }
      for (final name in ready) {
        result.add(byName[name]!);
        remaining.remove(name);
      }
    }
    return result;
  }

  List<SchemaObjectSummary> _orderViewsForCreate(
    List<SchemaObjectSummary> views,
    List<String> warnings,
  ) {
    if (views.length <= 1) {
      return List<SchemaObjectSummary>.of(views);
    }
    final byName = <String, SchemaObjectSummary>{
      for (final view in views) view.name: view,
    };
    final dependencies = <String, Set<String>>{
      for (final view in views)
        view.name: <String>{
          for (final dependency in view.viewDependencies)
            if (dependency != view.name && byName.containsKey(dependency))
              dependency,
        },
    };
    final result = <SchemaObjectSummary>[];
    final remaining = Set<String>.of(byName.keys);
    while (remaining.isNotEmpty) {
      final ready = <String>[
        for (final name in remaining)
          if (dependencies[name]!.every((dep) => !remaining.contains(dep)))
            name,
      ]..sort();
      if (ready.isEmpty) {
        final leftover = remaining.toList()..sort();
        _warn(
          warnings,
          'Circular view dependencies among ${leftover.join(', ')}; creation '
          'order may need manual adjustment.',
        );
        result.addAll(<SchemaObjectSummary>[
          for (final name in leftover) byName[name]!,
        ]);
        break;
      }
      for (final name in ready) {
        result.add(byName[name]!);
        remaining.remove(name);
      }
    }
    return result;
  }

  List<SchemaObjectSummary> _orderViewsForDrop(
    List<SchemaObjectSummary> views,
  ) {
    final createOrder = _orderViewsForCreate(views, <String>[]);
    return createOrder.reversed.toList();
  }

  List<String> _sortedIndexNames(
    Map<String, IndexSummary> from,
    Map<String, IndexSummary> to,
  ) {
    final names = <String>{...from.keys, ...to.keys}.toList()..sort();
    return names;
  }

  List<String> _sortedCommonNames(
    Map<String, SchemaObjectSummary> from,
    Map<String, SchemaObjectSummary> to,
  ) {
    final names = <String>{
      for (final name in from.keys)
        if (to.containsKey(name)) name,
    }.toList()..sort();
    return names;
  }

  Set<String> _columnNamesForTable(
    String tableName,
    SchemaSnapshot from,
    SchemaSnapshot to,
  ) {
    final table = to.objectNamed(tableName) ?? from.objectNamed(tableName);
    return <String>{
      for (final column in table?.columns ?? const <SchemaColumn>[])
        column.name,
    };
  }

  String _indexSignature(IndexSummary index) {
    return <String>[
      index.table,
      index.columns.join(','),
      index.includeColumns.join(','),
      index.unique ? 'unique' : 'plain',
      index.kind.toLowerCase(),
      index.predicateSql ?? '',
    ].join('\u0000');
  }

  List<String> _primaryKeyColumns(SchemaObjectSummary table) {
    if (table.primaryKeyColumns.isNotEmpty) {
      return table.primaryKeyColumns;
    }
    return <String>[
      for (final column in table.columns)
        if (column.primaryKey) column.name,
    ];
  }

  Set<String> _foreignKeySignatures(SchemaObjectSummary table) {
    return <String>{
      for (final foreignKey in table.foreignKeys)
        <String>[
          foreignKey.name ?? '',
          foreignKey.columns.join(','),
          foreignKey.referencedTable,
          foreignKey.referencedColumns.join(','),
          foreignKey.onDelete ?? '',
          foreignKey.onUpdate ?? '',
        ].join('\u0000'),
      for (final column in table.columns)
        if (column.hasForeignKey)
          <String>[
            '',
            column.name,
            column.refTable!,
            column.refColumn!,
            column.refOnDelete ?? '',
            column.refOnUpdate ?? '',
          ].join('\u0000'),
    };
  }

  bool _isKeyColumn(SchemaObjectSummary table, String columnName) {
    if (_primaryKeyColumns(table).contains(columnName)) {
      return true;
    }
    if (table.foreignKeys.any(
      (foreignKey) => foreignKey.columns.contains(columnName),
    )) {
      return true;
    }
    for (final column in table.columns) {
      if (column.name == columnName && column.hasForeignKey) {
        return true;
      }
    }
    return false;
  }

  bool _isPlainColumn(String value, Set<String> tableColumns) {
    if (tableColumns.contains(value)) {
      return true;
    }
    return _looksLikeIdentifier(value);
  }

  bool _looksLikeIdentifier(String value) {
    return _simpleIdentifierPattern.hasMatch(value.trim());
  }

  String _quoteIdentifier(String value) {
    return '"${value.replaceAll('"', '""')}"';
  }

  String? _declarationType(String type) {
    final trimmed = type.trim();
    if (trimmed.isEmpty || trimmed.toUpperCase() == 'ANY') {
      return null;
    }
    return trimmed;
  }

  String? _typeFamily(String type) {
    final normalized = type.trim().toUpperCase();
    final match = _typePattern.firstMatch(normalized);
    final base = match?.group(0)?.trim();
    if (base == null || base.isEmpty) {
      return null;
    }
    if (_int64Types.contains(base)) {
      return 'INT64';
    }
    if (_float64Types.contains(base)) {
      return 'FLOAT64';
    }
    if (_textTypes.contains(base)) {
      return 'TEXT';
    }
    if (_boolTypes.contains(base)) {
      return 'BOOL';
    }
    return null;
  }

  bool _isNarrowingTypeChange(String fromFamily, String toFamily) {
    if (fromFamily == toFamily || toFamily == 'TEXT') {
      return false;
    }
    if (fromFamily == 'TEXT') {
      return true;
    }
    if (fromFamily == 'FLOAT64' &&
        (toFamily == 'INT64' || toFamily == 'BOOL')) {
      return true;
    }
    if (fromFamily == 'INT64' && toFamily == 'BOOL') {
      return true;
    }
    return false;
  }

  String _stripTrailingSemicolon(String sql) {
    var result = sql.trim();
    while (result.endsWith(';')) {
      result = result.substring(0, result.length - 1).trimRight();
    }
    return result;
  }

  bool _sameStringList(List<String> left, List<String> right) {
    if (left.length != right.length) {
      return false;
    }
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) {
        return false;
      }
    }
    return true;
  }

  bool _sameStringSet(Set<String> left, Set<String> right) {
    return left.length == right.length && left.containsAll(right);
  }

  void _warn(List<String> warnings, String message) {
    if (!warnings.contains(message)) {
      warnings.add(message);
    }
  }

  static const Set<String> _int64Types = <String>{
    'INT64',
    'INT',
    'INTEGER',
    'BIGINT',
  };
  static const Set<String> _float64Types = <String>{
    'FLOAT64',
    'FLOAT',
    'REAL',
    'DOUBLE',
    'DOUBLE PRECISION',
  };
  static const Set<String> _textTypes = <String>{
    'TEXT',
    'VARCHAR',
    'CHAR',
    'STRING',
    'CLOB',
  };
  static const Set<String> _boolTypes = <String>{'BOOL', 'BOOLEAN'};
  static const Set<String> _allowedForeignKeyActions = <String>{
    'NO ACTION',
    'RESTRICT',
    'CASCADE',
    'SET NULL',
    'SET DEFAULT',
  };
  static final RegExp _typePattern = RegExp(r'^[A-Z][A-Z0-9_ ]*');
  static final RegExp _simpleIdentifierPattern = RegExp(
    r'^[A-Za-z_][A-Za-z0-9_$]*$',
  );
}
