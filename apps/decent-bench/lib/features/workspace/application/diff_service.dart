import 'dart:math' as math;

import '../domain/diff_gateway.dart';
import '../domain/diff_models.dart';
import '../domain/schema_models.dart';

/// Pure schema comparison over [SchemaSnapshot] values (ADR-0070).
class SchemaDiffService {
  const SchemaDiffService();

  SchemaDiffResult diffSnapshots({
    required SchemaSnapshot left,
    required SchemaSnapshot right,
    String leftLabel = 'left',
    String rightLabel = 'right',
  }) {
    final leftByName = <String, SchemaObjectSummary>{
      for (final object in left.objects) object.name: object,
    };
    final rightByName = <String, SchemaObjectSummary>{
      for (final object in right.objects) object.name: object,
    };
    final names = <String>{...leftByName.keys, ...rightByName.keys}.toList()
      ..sort();

    final objects = <SchemaObjectDiff>[];
    for (final name in names) {
      final leftObject = leftByName[name];
      final rightObject = rightByName[name];
      if (leftObject == null) {
        objects.add(
          SchemaObjectDiff(
            name: name,
            status: SchemaObjectStatus.added,
            afterSql: rightObject?.sqlText,
          ),
        );
        continue;
      }
      if (rightObject == null) {
        objects.add(
          SchemaObjectDiff(
            name: name,
            status: SchemaObjectStatus.removed,
            beforeSql: leftObject.sqlText,
          ),
        );
        continue;
      }
      objects.add(
        diffObjects(
          leftObject,
          rightObject,
          leftIndexes: left.indexesForObject(name),
          rightIndexes: right.indexesForObject(name),
        ),
      );
    }
    return SchemaDiffResult(
      leftLabel: leftLabel,
      rightLabel: rightLabel,
      objects: objects,
    );
  }

  SchemaObjectDiff diffObjects(
    SchemaObjectSummary left,
    SchemaObjectSummary right, {
    List<IndexSummary> leftIndexes = const <IndexSummary>[],
    List<IndexSummary> rightIndexes = const <IndexSummary>[],
  }) {
    final columnChanges = _columnChanges(left, right);
    final indexChanges = _indexChanges(leftIndexes, rightIndexes);
    final constraintChanges = _setChanges(
      left.exposedConstraintSummaries.toSet(),
      right.exposedConstraintSummaries.toSet(),
      prefix: 'constraint',
    );
    final sqlChanged =
        (left.sqlText ?? '') != (right.sqlText ?? '') && right.isView;
    final changed =
        columnChanges.isNotEmpty ||
        indexChanges.isNotEmpty ||
        constraintChanges.isNotEmpty ||
        left.kind != right.kind ||
        sqlChanged;
    return SchemaObjectDiff(
      name: left.name,
      status: changed
          ? SchemaObjectStatus.changed
          : SchemaObjectStatus.unchanged,
      columnChanges: columnChanges,
      indexChanges: indexChanges,
      constraintChanges: constraintChanges,
      beforeSql: sqlChanged ? left.sqlText : null,
      afterSql: sqlChanged ? right.sqlText : null,
    );
  }

  List<SchemaColumnChange> _columnChanges(
    SchemaObjectSummary left,
    SchemaObjectSummary right,
  ) {
    final leftColumns = <String, SchemaColumn>{
      for (final column in left.columns) column.name: column,
    };
    final rightColumns = <String, SchemaColumn>{
      for (final column in right.columns) column.name: column,
    };
    final changes = <SchemaColumnChange>[];
    for (var index = 0; index < left.columns.length; index++) {
      final column = left.columns[index];
      final other = rightColumns[column.name];
      if (other == null) {
        changes.add(
          SchemaColumnChange(
            name: column.name,
            status: SchemaColumnStatus.removed,
            before: column.descriptor,
          ),
        );
        continue;
      }
      final details = _columnDetails(column, other);
      final otherIndex = right.columns.indexWhere(
        (candidate) => candidate.name == column.name,
      );
      if (otherIndex >= 0 && otherIndex != index) {
        details.add('Moved from position ${index + 1} to ${otherIndex + 1}.');
      }
      if (details.isNotEmpty) {
        changes.add(
          SchemaColumnChange(
            name: column.name,
            status: SchemaColumnStatus.changed,
            before: column.descriptor,
            after: other.descriptor,
            details: details,
          ),
        );
      }
    }
    for (final column in right.columns) {
      if (!leftColumns.containsKey(column.name)) {
        changes.add(
          SchemaColumnChange(
            name: column.name,
            status: SchemaColumnStatus.added,
            after: column.descriptor,
          ),
        );
      }
    }
    return changes;
  }

  List<String> _columnDetails(SchemaColumn left, SchemaColumn right) {
    final details = <String>[];
    void compare(String label, Object? a, Object? b) {
      if (a != b) {
        details.add('$label: ${a ?? 'none'} -> ${b ?? 'none'}.');
      }
    }

    compare('Type', left.type, right.type);
    compare('Not null', left.notNull, right.notNull);
    compare('Unique', left.unique, right.unique);
    compare('Primary key', left.primaryKey, right.primaryKey);
    compare('Default', left.defaultExpr, right.defaultExpr);
    compare('Generated expression', left.generatedExpr, right.generatedExpr);
    compare('Generated stored', left.generatedStored, right.generatedStored);
    compare('Auto increment', left.autoIncrement, right.autoIncrement);
    compare('References table', left.refTable, right.refTable);
    compare('References column', left.refColumn, right.refColumn);
    compare('On delete', left.refOnDelete, right.refOnDelete);
    compare('On update', left.refOnUpdate, right.refOnUpdate);
    return details;
  }

  List<String> _indexChanges(
    List<IndexSummary> left,
    List<IndexSummary> right,
  ) {
    String signature(IndexSummary index) {
      return '${index.name}: ${index.columns.join(', ')}'
          '${index.unique ? ' unique' : ''}'
          '${index.predicateSql == null ? '' : ' where ${index.predicateSql}'}';
    }

    return _setChanges(
      left.map(signature).toSet(),
      right.map(signature).toSet(),
      prefix: 'index',
    );
  }

  List<String> _setChanges(
    Set<String> left,
    Set<String> right, {
    required String prefix,
  }) {
    final changes = <String>[];
    for (final entry in right.difference(left)) {
      changes.add('Added $prefix: $entry');
    }
    for (final entry in left.difference(right)) {
      changes.add('Removed $prefix: $entry');
    }
    return changes;
  }
}

/// Streaming table-data comparison in one open database (ADR-0070).
class TableDataDiffService {
  TableDataDiffService({
    required this._gateway,
    this.pageSize = 200,
    this.maxRows = 100000,
    this.maxMismatches = 100,
  });

  final DiffQueryGateway _gateway;
  final int pageSize;
  final int maxRows;
  final int maxMismatches;

  Future<TableDataDiffResult> diffTables({
    required String leftTable,
    required String rightTable,
    List<String> primaryKeyColumns = const <String>[],
  }) async {
    final leftCount = await _countRows(leftTable);
    final rightCount = await _countRows(rightTable);
    final hasPrimaryKey = primaryKeyColumns.isNotEmpty;
    final orderBy = hasPrimaryKey
        ? primaryKeyColumns.map(_quoteIdentifier).join(', ')
        : _quoteIdentifier(_rowIdAlias);
    final projection = hasPrimaryKey
        ? '*'
        : 'rowid AS ${_quoteIdentifier(_rowIdAlias)}, *';
    final leftCursor = _RowCursor(
      gateway: _gateway,
      sql:
          'SELECT $projection FROM ${_quoteIdentifier(leftTable)} '
          'ORDER BY $orderBy',
      pageSize: pageSize,
    );
    final rightCursor = _RowCursor(
      gateway: _gateway,
      sql:
          'SELECT $projection FROM ${_quoteIdentifier(rightTable)} '
          'ORDER BY $orderBy',
      pageSize: pageSize,
    );

    var matched = 0;
    var onlyLeft = 0;
    var onlyRight = 0;
    var changed = 0;
    var compared = 0;
    var truncated = false;
    final mismatches = <TableRowMismatch>[];

    try {
      var leftRow = await leftCursor.next();
      var rightRow = await rightCursor.next();
      while (leftRow != null || rightRow != null) {
        if (compared >= maxRows) {
          truncated = true;
          break;
        }
        if (leftRow == null) {
          onlyRight++;
          _record(
            mismatches,
            TableRowMismatch(
              change: TableRowChange.onlyRight,
              key: _keyFromRow(rightRow!, primaryKeyColumns),
              right: _stripRowId(rightRow),
            ),
          );
          rightRow = await rightCursor.next();
          compared++;
          continue;
        }
        if (rightRow == null) {
          onlyLeft++;
          _record(
            mismatches,
            TableRowMismatch(
              change: TableRowChange.onlyLeft,
              key: _keyFromRow(leftRow, primaryKeyColumns),
              left: _stripRowId(leftRow),
            ),
          );
          leftRow = await leftCursor.next();
          compared++;
          continue;
        }
        final comparison = _compareKeys(
          _keyValues(leftRow, primaryKeyColumns),
          _keyValues(rightRow, primaryKeyColumns),
        );
        if (comparison == 0) {
          if (_rowsEqual(leftRow, rightRow)) {
            matched++;
          } else {
            changed++;
            _record(
              mismatches,
              TableRowMismatch(
                change: TableRowChange.changed,
                key: _keyFromRow(leftRow, primaryKeyColumns),
                left: _stripRowId(leftRow),
                right: _stripRowId(rightRow),
              ),
            );
          }
          leftRow = await leftCursor.next();
          rightRow = await rightCursor.next();
        } else if (comparison < 0) {
          onlyLeft++;
          _record(
            mismatches,
            TableRowMismatch(
              change: TableRowChange.onlyLeft,
              key: _keyFromRow(leftRow, primaryKeyColumns),
              left: _stripRowId(leftRow),
            ),
          );
          leftRow = await leftCursor.next();
        } else {
          onlyRight++;
          _record(
            mismatches,
            TableRowMismatch(
              change: TableRowChange.onlyRight,
              key: _keyFromRow(rightRow, primaryKeyColumns),
              right: _stripRowId(rightRow),
            ),
          );
          rightRow = await rightCursor.next();
        }
        compared++;
      }
    } finally {
      await leftCursor.close();
      await rightCursor.close();
    }

    return TableDataDiffResult(
      leftTable: leftTable,
      rightTable: rightTable,
      leftRowCount: leftCount,
      rightRowCount: rightCount,
      matchedCount: matched,
      onlyLeftCount: onlyLeft,
      onlyRightCount: onlyRight,
      changedCount: changed,
      comparedRows: compared,
      mismatches: mismatches,
      truncated: truncated,
      warning: truncated
          ? 'Comparison stopped after $maxRows rows; the counts are partial.'
          : (hasPrimaryKey
                ? null
                : 'Tables have no primary key; rows were matched by rowid.'),
    );
  }

  static const String _rowIdAlias = '__decent_bench_diff_rowid';

  Future<int> _countRows(String table) async {
    final page = await _gateway.runQuery(
      sql:
          'SELECT COUNT(*) AS ${_quoteIdentifier('__diff_count')} '
          'FROM ${_quoteIdentifier(table)}',
      params: const <Object?>[],
      pageSize: 1,
    );
    final cursorId = page.cursorId;
    if (cursorId != null && !page.done) {
      try {
        await _gateway.cancelQuery(cursorId);
      } catch (_) {
        // Best-effort cursor release.
      }
    }
    if (page.rows.isEmpty) {
      return 0;
    }
    final value = page.rows.first['__diff_count'];
    return value is num ? value.toInt() : 0;
  }

  void _record(List<TableRowMismatch> mismatches, TableRowMismatch mismatch) {
    if (mismatches.length < maxMismatches) {
      mismatches.add(mismatch);
    }
  }

  List<Object?> _keyValues(
    Map<String, Object?> row,
    List<String> primaryKeyColumns,
  ) {
    if (primaryKeyColumns.isEmpty) {
      return <Object?>[row[_rowIdAlias]];
    }
    return <Object?>[for (final column in primaryKeyColumns) row[column]];
  }

  String _keyFromRow(Map<String, Object?> row, List<String> primaryKeyColumns) {
    final values = _keyValues(row, primaryKeyColumns);
    if (primaryKeyColumns.isEmpty) {
      return 'rowid ${values.single}';
    }
    return <String>[
      for (var index = 0; index < primaryKeyColumns.length; index++)
        '${primaryKeyColumns[index]}=${values[index] ?? 'NULL'}',
    ].join(', ');
  }

  Map<String, Object?> _stripRowId(Map<String, Object?> row) {
    return <String, Object?>{
      for (final entry in row.entries)
        if (entry.key != _rowIdAlias) entry.key: entry.value,
    };
  }

  int _compareKeys(List<Object?> left, List<Object?> right) {
    final length = math.min(left.length, right.length);
    for (var index = 0; index < length; index++) {
      final comparison = _compareValues(left[index], right[index]);
      if (comparison != 0) {
        return comparison;
      }
    }
    return left.length.compareTo(right.length);
  }

  int _compareValues(Object? left, Object? right) {
    if (identical(left, right)) {
      return 0;
    }
    if (left == null) {
      return -1;
    }
    if (right == null) {
      return 1;
    }
    if (left is num && right is num) {
      return left.compareTo(right);
    }
    if (left is DateTime && right is DateTime) {
      return left.isAtSameMomentAs(right) ? 0 : left.compareTo(right);
    }
    if (left is String && right is String) {
      return left.compareTo(right);
    }
    return left.toString().compareTo(right.toString());
  }

  bool _rowsEqual(Map<String, Object?> left, Map<String, Object?> right) {
    final leftKeys = left.keys.where((key) => key != _rowIdAlias).toList();
    final rightKeys = right.keys.where((key) => key != _rowIdAlias).toList();
    if (leftKeys.length != rightKeys.length) {
      return false;
    }
    for (final key in leftKeys) {
      if (!right.containsKey(key)) {
        return false;
      }
      if (!_valuesEqual(left[key], right[key])) {
        return false;
      }
    }
    return true;
  }

  bool _valuesEqual(Object? left, Object? right) {
    if (identical(left, right)) {
      return true;
    }
    if (left is num && right is num) {
      return left == right;
    }
    if (left is DateTime && right is DateTime) {
      return left.isAtSameMomentAs(right);
    }
    if (left is List<int> && right is List<int>) {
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
    return left == right;
  }

  String _quoteIdentifier(String identifier) {
    return '"${identifier.replaceAll('"', '""')}"';
  }
}

class _RowCursor {
  _RowCursor({
    required this._gateway,
    required this.sql,
    required this.pageSize,
  });

  final DiffQueryGateway _gateway;
  final String sql;
  final int pageSize;
  final List<Map<String, Object?>> _buffer = <Map<String, Object?>>[];
  int _index = 0;
  String? _cursorId;
  bool _done = false;

  Future<Map<String, Object?>?> next() async {
    while (true) {
      if (_index < _buffer.length) {
        return _buffer[_index++];
      }
      if (_done) {
        return null;
      }
      final page = _cursorId == null
          ? await _gateway.runQuery(
              sql: sql,
              params: const <Object?>[],
              pageSize: pageSize,
            )
          : await _gateway.fetchNextPage(
              cursorId: _cursorId!,
              pageSize: pageSize,
            );
      _cursorId = page.cursorId ?? _cursorId;
      _buffer
        ..clear()
        ..addAll(page.rows);
      _index = 0;
      _done = page.done;
    }
  }

  Future<void> close() async {
    final cursorId = _cursorId;
    if (cursorId == null) {
      return;
    }
    _cursorId = null;
    _done = true;
    try {
      await _gateway.cancelQuery(cursorId);
    } catch (_) {
      // Releasing a finished cursor is best-effort.
    }
  }
}
