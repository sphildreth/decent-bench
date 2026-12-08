import 'dart:convert';

import 'package:decent_bench/features/workspace/domain/schema_evolution_models.dart';
import 'package:decent_bench/features/workspace/domain/schema_models.dart';
import 'package:flutter_test/flutter_test.dart';

SchemaColumn _column(
  String name, {
  String type = 'TEXT',
  bool notNull = false,
  bool unique = false,
  bool primaryKey = false,
  String? defaultExpr,
  String? generatedExpr,
  bool generatedStored = false,
  bool autoIncrement = false,
  String? refTable,
  String? refColumn,
  String? refOnDelete,
  String? refOnUpdate,
}) {
  return SchemaColumn(
    name: name,
    type: type,
    notNull: notNull,
    unique: unique,
    primaryKey: primaryKey,
    defaultExpr: defaultExpr,
    generatedExpr: generatedExpr,
    generatedStored: generatedStored,
    autoIncrement: autoIncrement,
    refTable: refTable,
    refColumn: refColumn,
    refOnDelete: refOnDelete,
    refOnUpdate: refOnUpdate,
  );
}

SchemaSnapshot _snapshot({
  required List<SchemaObjectSummary> objects,
  List<IndexSummary> indexes = const <IndexSummary>[],
  List<TriggerSummary> triggers = const <TriggerSummary>[],
  DateTime? loadedAt,
}) {
  return SchemaSnapshot(
    objects: objects,
    indexes: indexes,
    triggers: triggers,
    loadedAt: loadedAt ?? DateTime.utc(2026, 12, 8, 12),
  );
}

SchemaObjectSummary _table(
  String name, {
  List<SchemaColumn> columns = const <SchemaColumn>[],
  List<String> primaryKeyColumns = const <String>[],
  List<SchemaForeignKey> foreignKeys = const <SchemaForeignKey>[],
  List<SchemaCheckConstraint> checks = const <SchemaCheckConstraint>[],
  int? rowCount,
  String? ddl,
}) {
  return SchemaObjectSummary(
    name: name,
    kind: SchemaObjectKind.table,
    columns: columns,
    primaryKeyColumns: primaryKeyColumns,
    foreignKeys: foreignKeys,
    checks: checks,
    rowCount: rowCount,
    ddl: ddl,
  );
}

SchemaObjectSummary _view(
  String name, {
  String? sqlText,
  List<String> viewDependencies = const <String>[],
  List<SchemaColumn> columns = const <SchemaColumn>[],
  String? ddl,
}) {
  return SchemaObjectSummary(
    name: name,
    kind: SchemaObjectKind.view,
    columns: columns,
    sqlText: sqlText,
    viewDependencies: viewDependencies,
    ddl: ddl,
  );
}

SchemaSnapshot _richSnapshot({int rowCount = 7, bool fresh = true}) {
  return _snapshot(
    loadedAt: DateTime.utc(2026, 12, 8, 12, 30),
    objects: <SchemaObjectSummary>[
      _table(
        'users',
        rowCount: rowCount,
        ddl: 'CREATE TABLE users (...);',
        primaryKeyColumns: const <String>['id'],
        checks: const <SchemaCheckConstraint>[
          SchemaCheckConstraint(name: 'name_len', exprSql: 'LENGTH(name) > 0'),
        ],
        foreignKeys: const <SchemaForeignKey>[
          SchemaForeignKey(
            name: 'fk_users_org',
            columns: <String>['org_id'],
            referencedTable: 'orgs',
            referencedColumns: <String>['id'],
            onDelete: 'CASCADE',
            onUpdate: 'NO ACTION',
          ),
        ],
        columns: <SchemaColumn>[
          _column(
            'id',
            type: 'INT64',
            notNull: true,
            primaryKey: true,
            autoIncrement: true,
          ),
          _column(
            'name',
            notNull: true,
            defaultExpr: "'anonymous'",
            unique: true,
          ),
          _column('email', type: 'TEXT'),
          _column(
            'name_lower',
            generatedExpr: 'LOWER(name)',
            generatedStored: true,
          ),
          _column(
            'org_id',
            type: 'INT64',
            refTable: 'orgs',
            refColumn: 'id',
            refOnDelete: 'CASCADE',
            refOnUpdate: 'NO ACTION',
          ),
        ],
      ),
      _view(
        'active_users',
        sqlText: 'SELECT id, name FROM users',
        viewDependencies: const <String>['users'],
        ddl: 'CREATE VIEW active_users AS SELECT id, name FROM users;',
        columns: <SchemaColumn>[
          _column('id', type: 'ANY'),
          _column('name', type: 'ANY'),
        ],
      ),
    ],
    indexes: <IndexSummary>[
      IndexSummary(
        name: 'idx_users_email',
        table: 'users',
        columns: const <String>['email'],
        includeColumns: const <String>['name'],
        unique: true,
        kind: 'btree',
        temporary: false,
        predicateSql: 'email IS NOT NULL',
        ddl: 'CREATE UNIQUE INDEX idx_users_email ON users (email);',
        fresh: fresh,
      ),
    ],
    triggers: <TriggerSummary>[
      TriggerSummary(
        name: 'users_after_insert',
        targetName: 'users',
        targetKind: 'table',
        timing: 'AFTER',
        events: const <String>['insert', 'update'],
        eventsMask: 3,
        forEachRow: true,
        temporary: false,
        actionSql: "INSERT INTO audit(action) VALUES ('write')",
        ddl:
            'CREATE TRIGGER users_after_insert AFTER INSERT ON users FOR EACH ROW '
            "EXECUTE FUNCTION decentdb_exec_sql('INSERT INTO audit(action) VALUES (''write'')');",
      ),
    ],
  );
}

void main() {
  group('SchemaVersion JSON', () {
    test('round-trips metadata, objects, indexes, and triggers', () {
      final snapshot = _richSnapshot();
      final version = SchemaVersion(
        id: 'v1',
        label: 'v1 - before billing',
        recordedAt: DateTime.utc(2026, 12, 8, 13),
        fingerprint: schemaFingerprint(snapshot),
        snapshot: snapshot,
      );

      final decoded = SchemaVersion.fromJson(
        jsonDecode(jsonEncode(version.toJson())) as Map<String, Object?>,
      );

      expect(decoded.id, 'v1');
      expect(decoded.label, 'v1 - before billing');
      expect(decoded.recordedAt, DateTime.utc(2026, 12, 8, 13));
      expect(decoded.fingerprint, version.fingerprint);
      expect(decoded.snapshot.loadedAt, snapshot.loadedAt);
      expect(decoded.snapshot.objects, hasLength(2));

      final users = decoded.snapshot.objectNamed('users')!;
      expect(users.isTable, isTrue);
      expect(users.rowCount, 7);
      expect(users.ddl, 'CREATE TABLE users (...);');
      expect(users.primaryKeyColumns, <String>['id']);
      expect(users.checks, hasLength(1));
      expect(users.checks.single.name, 'name_len');
      expect(users.checks.single.exprSql, 'LENGTH(name) > 0');
      expect(users.foreignKeys, hasLength(1));
      expect(users.foreignKeys.single.columns, <String>['org_id']);
      expect(users.foreignKeys.single.onDelete, 'CASCADE');
      expect(users.foreignKeys.single.onUpdate, 'NO ACTION');
      expect(users.columns, hasLength(5));

      final id = users.columns.first;
      expect(id.name, 'id');
      expect(id.type, 'INT64');
      expect(id.notNull, isTrue);
      expect(id.primaryKey, isTrue);
      expect(id.autoIncrement, isTrue);

      final name = users.columns[1];
      expect(name.defaultExpr, "'anonymous'");
      expect(name.unique, isTrue);

      final generated = users.columns[3];
      expect(generated.generatedExpr, 'LOWER(name)');
      expect(generated.generatedStored, isTrue);

      final foreignKeyColumn = users.columns[4];
      expect(foreignKeyColumn.refTable, 'orgs');
      expect(foreignKeyColumn.refColumn, 'id');
      expect(foreignKeyColumn.refOnDelete, 'CASCADE');

      final view = decoded.snapshot.objectNamed('active_users')!;
      expect(view.isView, isTrue);
      expect(view.sqlText, 'SELECT id, name FROM users');
      expect(view.viewDependencies, <String>['users']);
      expect(
        view.ddl,
        'CREATE VIEW active_users AS SELECT id, name FROM users;',
      );

      final index = decoded.snapshot.indexes.single;
      expect(index.name, 'idx_users_email');
      expect(index.table, 'users');
      expect(index.columns, <String>['email']);
      expect(index.includeColumns, <String>['name']);
      expect(index.unique, isTrue);
      expect(index.kind, 'btree');
      expect(index.predicateSql, 'email IS NOT NULL');
      expect(index.fresh, isTrue);
      expect(index.ddl, contains('CREATE UNIQUE INDEX'));

      final trigger = decoded.snapshot.triggers.single;
      expect(trigger.name, 'users_after_insert');
      expect(trigger.targetName, 'users');
      expect(trigger.timing, 'AFTER');
      expect(trigger.events, <String>['insert', 'update']);
      expect(trigger.eventsMask, 3);
      expect(trigger.forEachRow, isTrue);
      expect(trigger.actionSql, "INSERT INTO audit(action) VALUES ('write')");
      expect(trigger.ddl, contains('CREATE TRIGGER'));
    });

    test('recomputes a missing fingerprint from the snapshot', () {
      final snapshot = _richSnapshot();
      final json = <String, Object?>{
        'id': 'v2',
        'label': 'v2',
        'recordedAt': DateTime.utc(2026, 12, 8).toIso8601String(),
        'snapshot': schemaSnapshotToMap(snapshot),
      };

      final decoded = SchemaVersion.fromJson(json);

      expect(decoded.fingerprint, schemaFingerprint(snapshot));
      expect(decoded.shortFingerprint, hasLength(12));
    });

    test('record computes the fingerprint and timestamp', () {
      final snapshot = _richSnapshot();
      final version = SchemaVersion.record(
        id: 'v3',
        label: 'v3',
        snapshot: snapshot,
      );

      expect(version.fingerprint, schemaFingerprint(snapshot));
      expect(version.recordedAt.isUtc, isTrue);
      expect(version.snapshot, same(snapshot));
    });

    test('rejects a version without a snapshot', () {
      expect(
        () => SchemaVersion.fromJson(<String, Object?>{
          'id': 'v1',
          'label': 'v1',
          'recordedAt': DateTime.utc(2026, 12, 8).toIso8601String(),
        }),
        throwsFormatException,
      );
    });
  });

  group('schemaFingerprint', () {
    test('ignores volatile metadata but tracks structural changes', () {
      final base = _richSnapshot(rowCount: 7, fresh: true);
      final volatileChange = _richSnapshot(rowCount: 9000, fresh: false);
      final otherLoadTime = _snapshot(
        objects: base.objects,
        indexes: base.indexes,
        triggers: base.triggers,
        loadedAt: DateTime.utc(2030, 1, 1),
      );

      expect(schemaFingerprint(volatileChange), schemaFingerprint(base));
      expect(schemaFingerprint(otherLoadTime), schemaFingerprint(base));

      final changed = _snapshot(
        objects: <SchemaObjectSummary>[
          _table(
            'users',
            columns: <SchemaColumn>[
              ...base.objectNamed('users')!.columns,
              _column('nickname'),
            ],
          ),
          base.objectNamed('active_users')!,
        ],
        indexes: base.indexes,
        triggers: base.triggers,
      );
      expect(schemaFingerprint(changed), isNot(schemaFingerprint(base)));
    });
  });

  group('SchemaVersionLibrary', () {
    SchemaVersion version(String id) {
      final snapshot = _richSnapshot();
      return SchemaVersion(
        id: id,
        label: id,
        recordedAt: DateTime.utc(2026, 12, 8),
        fingerprint: schemaFingerprint(snapshot),
        snapshot: snapshot,
      );
    }

    test('adds newest first and caps retention at 50', () {
      final library = SchemaVersionLibrary();
      for (var index = 0; index < 55; index++) {
        library.add(version('v$index'));
      }

      expect(library.versions, hasLength(SchemaVersionLibrary.maxVersions));
      expect(library.versions.first.id, 'v54');
      expect(library.versions.last.id, 'v5');
      expect(library.byId('v54'), isNotNull);
      expect(library.byId('v0'), isNull);
    });

    test('re-adding an id replaces it and moves it to the front', () {
      final library = SchemaVersionLibrary()
        ..add(version('v1'))
        ..add(version('v2'))
        ..add(version('v1'));

      expect(library.versions.map((entry) => entry.id), <String>['v1', 'v2']);
    });

    test('remove deletes only matching versions', () {
      final library = SchemaVersionLibrary()
        ..add(version('v1'))
        ..add(version('v2'));

      expect(library.remove('v1'), isTrue);
      expect(library.remove('v1'), isFalse);
      expect(library.versions.map((entry) => entry.id), <String>['v2']);
    });

    test('encodes and decodes the library document', () {
      final library = SchemaVersionLibrary()
        ..add(version('v1'))
        ..add(version('v2'));

      final decoded = SchemaVersionLibrary.decode(library.encode());

      expect(decoded.versions, hasLength(2));
      expect(decoded.versions.first.id, 'v2');
      expect(
        decoded.versions.first.fingerprint,
        schemaFingerprint(_richSnapshot()),
      );
      expect(decoded.versions.last.id, 'v1');
    });

    test('rejects a newer library format version', () {
      expect(
        () => SchemaVersionLibrary.fromJson(<String, Object?>{
          'formatVersion': SchemaVersionLibrary.currentFormatVersion + 1,
          'versions': const <Object?>[],
        }),
        throwsFormatException,
      );
    });
  });

  group('MigrationPlan', () {
    test('joins statements and summarizes compatibility and risk', () {
      const plan = MigrationPlan(
        fromVersionId: 'v1',
        fromVersionLabel: 'v1',
        statements: <MigrationStatement>[
          MigrationStatement(
            sql: 'ALTER TABLE "users" ADD COLUMN "email" TEXT;',
            description: 'Add column users.email.',
            destructive: false,
            backwardCompatible: true,
          ),
          MigrationStatement(
            sql: 'ALTER TABLE "users" DROP COLUMN "legacy";',
            description: 'Drop column users.legacy.',
            destructive: true,
            backwardCompatible: false,
          ),
        ],
        warnings: <String>[
          'Dropping column users.legacy permanently deletes its data.',
        ],
        destructive: true,
      );

      expect(plan.hasChanges, isTrue);
      expect(plan.destructive, isTrue);
      expect(plan.backwardCompatible, isFalse);
      expect(plan.toSql(), contains('ADD COLUMN "email"'));
      expect(plan.toSql(), contains('DROP COLUMN "legacy"'));
      expect(plan.toSql().split('\n'), hasLength(2));
    });
  });
}
