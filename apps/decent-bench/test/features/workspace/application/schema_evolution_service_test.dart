import 'package:decent_bench/features/workspace/application/schema_evolution_service.dart';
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
  String? refTable,
  String? refColumn,
  String? refOnDelete,
}) {
  return SchemaColumn(
    name: name,
    type: type,
    notNull: notNull,
    unique: unique,
    primaryKey: primaryKey,
    defaultExpr: defaultExpr,
    generatedExpr: generatedExpr,
    refTable: refTable,
    refColumn: refColumn,
    refOnDelete: refOnDelete,
    refOnUpdate: null,
  );
}

SchemaObjectSummary _table(
  String name, {
  List<SchemaColumn> columns = const <SchemaColumn>[],
  List<String> primaryKeyColumns = const <String>[],
  List<SchemaForeignKey> foreignKeys = const <SchemaForeignKey>[],
  List<SchemaCheckConstraint> checks = const <SchemaCheckConstraint>[],
  int? rowCount,
}) {
  return SchemaObjectSummary(
    name: name,
    kind: SchemaObjectKind.table,
    columns: columns,
    primaryKeyColumns: primaryKeyColumns,
    foreignKeys: foreignKeys,
    checks: checks,
    rowCount: rowCount,
  );
}

SchemaObjectSummary _view(
  String name, {
  required String sqlText,
  List<String> viewDependencies = const <String>[],
  List<String> columnNames = const <String>['id'],
}) {
  return SchemaObjectSummary(
    name: name,
    kind: SchemaObjectKind.view,
    sqlText: sqlText,
    viewDependencies: viewDependencies,
    columns: <SchemaColumn>[
      for (final columnName in columnNames) _column(columnName, type: 'ANY'),
    ],
  );
}

IndexSummary _index(
  String name, {
  String table = 'users',
  List<String> columns = const <String>['email'],
  List<String> includeColumns = const <String>[],
  bool unique = false,
  String kind = 'btree',
  String? predicateSql,
}) {
  return IndexSummary(
    name: name,
    table: table,
    columns: columns,
    includeColumns: includeColumns,
    unique: unique,
    kind: kind,
    predicateSql: predicateSql,
  );
}

SchemaSnapshot _snapshot({
  List<SchemaObjectSummary> objects = const <SchemaObjectSummary>[],
  List<IndexSummary> indexes = const <IndexSummary>[],
  List<TriggerSummary> triggers = const <TriggerSummary>[],
}) {
  return SchemaSnapshot(
    objects: objects,
    indexes: indexes,
    triggers: triggers,
    loadedAt: DateTime.utc(2026, 12, 8),
  );
}

List<String> _sql(MigrationPlan plan) {
  return <String>[for (final statement in plan.statements) statement.sql];
}

void main() {
  const service = SchemaEvolutionService();

  test('returns an empty plan for identical schemas', () {
    final snapshot = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          primaryKeyColumns: const <String>['id'],
          columns: <SchemaColumn>[
            _column('id', type: 'INT64', primaryKey: true),
            _column('email'),
          ],
        ),
      ],
      indexes: <IndexSummary>[_index('idx_users_email')],
    );

    final plan = service.plan(from: snapshot, to: snapshot);

    expect(plan.statements, isEmpty);
    expect(plan.warnings, isEmpty);
    expect(plan.destructive, isFalse);
    expect(plan.hasChanges, isFalse);
    expect(plan.backwardCompatible, isTrue);
  });

  test('emits CREATE TABLE with columns, constraints, and simple FKs', () {
    final from = _snapshot();
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          primaryKeyColumns: const <String>['id'],
          checks: const <SchemaCheckConstraint>[
            SchemaCheckConstraint(
              name: 'name_len',
              exprSql: 'LENGTH(name) > 0',
            ),
          ],
          columns: <SchemaColumn>[
            _column('id', type: 'INT64', notNull: true, primaryKey: true),
            _column(
              'name',
              notNull: true,
              defaultExpr: "'anonymous'",
              unique: true,
            ),
            _column(
              'org_id',
              type: 'INT64',
              refTable: 'orgs',
              refColumn: 'id',
              refOnDelete: 'CASCADE',
            ),
          ],
        ),
        _table(
          'orgs',
          primaryKeyColumns: const <String>['id'],
          columns: <SchemaColumn>[
            _column('id', type: 'INT64', notNull: true, primaryKey: true),
          ],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);
    final sql = _sql(plan);

    expect(sql, hasLength(2));
    final usersSql = sql.firstWhere((entry) => entry.contains('"users"'));
    expect(usersSql, startsWith('CREATE TABLE "users" ('));
    expect(usersSql, contains('"id" INT64 NOT NULL'));
    expect(
      usersSql,
      contains('"name" TEXT NOT NULL UNIQUE DEFAULT \'anonymous\''),
    );
    expect(usersSql, contains('PRIMARY KEY ("id")'));
    expect(usersSql, contains('CHECK (LENGTH(name) > 0)'));
    expect(
      usersSql,
      contains('"org_id" INT64 REFERENCES "orgs"("id") ON DELETE CASCADE'),
    );
    expect(plan.destructive, isFalse);
    expect(
      plan.warnings,
      contains(contains('CHECK constraint names on table users')),
    );
    // The parent table is created first so the REFERENCES target exists.
    expect(sql.first, contains('"orgs"'));
  });

  test('orders added tables from per-column foreign keys, not just names', () {
    final from = _snapshot();
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'a_children',
          columns: <SchemaColumn>[
            _column('id', type: 'INT64'),
            _column(
              'parent_id',
              type: 'INT64',
              refTable: 'z_parents',
              refColumn: 'id',
            ),
          ],
        ),
        _table(
          'z_parents',
          primaryKeyColumns: const <String>['id'],
          columns: <SchemaColumn>[
            _column('id', type: 'INT64', primaryKey: true),
          ],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);
    final sql = _sql(plan);

    expect(sql, hasLength(2));
    expect(sql.first, contains('CREATE TABLE "z_parents"'));
    final childSql = sql.firstWhere((entry) => entry.contains('"a_children"'));
    expect(
      childSql,
      contains('"parent_id" INT64 REFERENCES "z_parents"("id")'),
    );
  });

  test('emits DROP TABLE as destructive with a row-loss warning', () {
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'legacy',
          rowCount: 3,
          columns: <SchemaColumn>[_column('id', type: 'INT64')],
        ),
      ],
    );
    final to = _snapshot();

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>['DROP TABLE "legacy";']);
    expect(plan.statements.single.destructive, isTrue);
    expect(plan.statements.single.backwardCompatible, isFalse);
    expect(plan.destructive, isTrue);
    expect(plan.warnings, contains(contains('permanently deletes 3 row(s)')));
  });

  test('emits ADD COLUMN for nullable and defaulted additions', () {
    final base = _table(
      'users',
      primaryKeyColumns: const <String>['id'],
      columns: <SchemaColumn>[_column('id', type: 'INT64', primaryKey: true)],
    );
    final from = _snapshot(objects: <SchemaObjectSummary>[base]);
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          primaryKeyColumns: const <String>['id'],
          columns: <SchemaColumn>[
            _column('id', type: 'INT64', primaryKey: true),
            _column('email'),
            _column('status', notNull: true, defaultExpr: "'active'"),
          ],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'ALTER TABLE "users" ADD COLUMN "email" TEXT;',
      'ALTER TABLE "users" ADD COLUMN "status" TEXT NOT NULL DEFAULT '
          "'active';",
    ]);
    expect(
      plan.statements.every((statement) => !statement.destructive),
      isTrue,
    );
    expect(
      plan.statements.every((statement) => statement.backwardCompatible),
      isTrue,
    );
    expect(
      plan.warnings.where((warning) => warning.contains('NOT NULL')),
      isEmpty,
    );
  });

  test('warns when a NOT NULL column is added without a DEFAULT', () {
    final base = _table(
      'users',
      columns: <SchemaColumn>[_column('id', type: 'INT64')],
    );
    final from = _snapshot(objects: <SchemaObjectSummary>[base]);
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          columns: <SchemaColumn>[
            _column('id', type: 'INT64'),
            _column('email', notNull: true),
          ],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'ALTER TABLE "users" ADD COLUMN "email" TEXT NOT NULL;',
    ]);
    expect(plan.statements.single.backwardCompatible, isFalse);
    expect(
      plan.warnings,
      contains(
        contains('Adding NOT NULL column users.email without a DEFAULT fails'),
      ),
    );
  });

  test('emits DROP COLUMN as destructive and warns about data loss', () {
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          columns: <SchemaColumn>[
            _column('id', type: 'INT64'),
            _column('legacy'),
          ],
        ),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table('users', columns: <SchemaColumn>[_column('id', type: 'INT64')]),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>['ALTER TABLE "users" DROP COLUMN "legacy";']);
    expect(plan.statements.single.destructive, isTrue);
    expect(plan.destructive, isTrue);
    expect(
      plan.warnings,
      contains(contains('Dropping column users.legacy permanently deletes')),
    );
  });

  test('emits ALTER COLUMN TYPE for supported type families', () {
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          primaryKeyColumns: const <String>['id'],
          columns: <SchemaColumn>[
            _column('id', type: 'INT64', primaryKey: true),
            _column('age', type: 'INT64'),
          ],
        ),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          primaryKeyColumns: const <String>['id'],
          columns: <SchemaColumn>[
            _column('id', type: 'INT64', primaryKey: true),
            _column('age', type: 'TEXT'),
          ],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'ALTER TABLE "users" ALTER COLUMN "age" TYPE TEXT;',
    ]);
    expect(plan.statements.single.destructive, isFalse);
    expect(
      plan.warnings.where((warning) => warning.contains('manual migration')),
      isEmpty,
    );
  });

  test('skips unsupported type changes and asks for a manual migration', () {
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'events',
          columns: <SchemaColumn>[_column('starts_at', type: 'TEXT')],
        ),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'events',
          columns: <SchemaColumn>[_column('starts_at', type: 'DATE')],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(plan.statements, isEmpty);
    expect(plan.warnings, contains(contains('manual migration required')));
  });

  test('never emits ALTER COLUMN TYPE for key columns', () {
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          primaryKeyColumns: const <String>['id'],
          columns: <SchemaColumn>[
            _column('id', type: 'INT64', primaryKey: true),
          ],
        ),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          primaryKeyColumns: const <String>['id'],
          columns: <SchemaColumn>[
            _column('id', type: 'TEXT', primaryKey: true),
          ],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(plan.statements, isEmpty);
    expect(
      plan.warnings,
      contains(contains('primary-key or foreign-key columns')),
    );
  });

  test('never emits ALTER COLUMN TYPE for FK child columns', () {
    final column = _column(
      'user_id',
      type: 'INT64',
      refTable: 'users',
      refColumn: 'id',
    );
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table('orders', columns: <SchemaColumn>[column]),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'orders',
          columns: <SchemaColumn>[
            _column(
              'user_id',
              type: 'TEXT',
              refTable: 'users',
              refColumn: 'id',
            ),
          ],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(plan.statements, isEmpty);
    expect(
      plan.warnings,
      contains(contains('primary-key or foreign-key columns')),
    );
  });

  test('creates indexes with unique, INCLUDE, and partial options', () {
    final table = _table(
      'users',
      columns: <SchemaColumn>[
        _column('id', type: 'INT64', primaryKey: true),
        _column('email'),
        _column('name'),
      ],
    );
    final from = _snapshot(objects: <SchemaObjectSummary>[table]);
    final to = _snapshot(
      objects: <SchemaObjectSummary>[table],
      indexes: <IndexSummary>[
        _index(
          'idx_users_email',
          includeColumns: const <String>['name'],
          unique: true,
          predicateSql: 'email IS NOT NULL',
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'CREATE UNIQUE INDEX "idx_users_email" ON "users" ("email") '
          'INCLUDE ("name") WHERE email IS NOT NULL;',
    ]);
    expect(plan.statements.single.destructive, isFalse);
  });

  test('drops removed indexes, but not indexes on dropped tables', () {
    final table = _table('users', columns: <SchemaColumn>[_column('email')]);
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        table,
        _table(
          'old_table',
          columns: <SchemaColumn>[_column('id', type: 'INT64')],
        ),
      ],
      indexes: <IndexSummary>[
        _index('idx_users_email'),
        _index(
          'idx_old_table_id',
          table: 'old_table',
          columns: const <String>['id'],
        ),
      ],
    );
    final to = _snapshot(objects: <SchemaObjectSummary>[table]);

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'DROP INDEX "idx_users_email";',
      'DROP TABLE "old_table";',
    ]);
    expect(plan.statements.first.destructive, isFalse);
  });

  test('skips indexes it cannot render and warns', () {
    final table = _table('users', columns: <SchemaColumn>[_column('email')]);
    final from = _snapshot(objects: <SchemaObjectSummary>[table]);
    final to = _snapshot(
      objects: <SchemaObjectSummary>[table],
      indexes: <IndexSummary>[
        _index(
          'idx_users_lower_email',
          columns: const <String>['LOWER(email)'],
        ),
        _index('idx_users_email_fulltext', kind: 'fulltext'),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(plan.statements, isEmpty);
    expect(
      plan.warnings,
      contains(contains('expression or unknown column "LOWER(email)"')),
    );
    expect(
      plan.warnings,
      contains(contains('Full-text index idx_users_email_fulltext')),
    );
  });

  test('recreates a changed index definition', () {
    final table = _table(
      'users',
      columns: <SchemaColumn>[_column('email'), _column('name')],
    );
    final from = _snapshot(
      objects: <SchemaObjectSummary>[table],
      indexes: <IndexSummary>[_index('idx_users_email')],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[table],
      indexes: <IndexSummary>[
        _index('idx_users_email', columns: const <String>['email', 'name']),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'DROP INDEX "idx_users_email";',
      'CREATE INDEX "idx_users_email" ON "users" ("email", "name");',
    ]);
    expect(plan.destructive, isFalse);
  });

  test('drops an index explicitly before dropping its column', () {
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          columns: <SchemaColumn>[_column('email'), _column('legacy')],
        ),
      ],
      indexes: <IndexSummary>[
        _index('idx_users_legacy', columns: const <String>['legacy']),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table('users', columns: <SchemaColumn>[_column('email')]),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'DROP INDEX "idx_users_legacy";',
      'ALTER TABLE "users" DROP COLUMN "legacy";',
    ]);
    expect(
      plan.warnings.where(
        (warning) => warning.contains('dropped automatically'),
      ),
      isEmpty,
    );
  });

  test('creates and drops views', () {
    final base = _table(
      'users',
      columns: <SchemaColumn>[_column('id', type: 'INT64')],
    );
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        base,
        _view('old_view', sqlText: 'SELECT id FROM users'),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        base,
        _view(
          'active_users',
          sqlText: 'SELECT id FROM users WHERE id > 0',
          viewDependencies: const <String>['users'],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'DROP VIEW "old_view";',
      'CREATE VIEW "active_users" AS SELECT id FROM users WHERE id > 0;',
    ]);
    expect(plan.statements.first.destructive, isTrue);
    expect(plan.statements.last.destructive, isFalse);
  });

  test('replaces a changed view definition', () {
    final base = _table(
      'users',
      columns: <SchemaColumn>[_column('id', type: 'INT64')],
    );
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        base,
        _view('active_users', sqlText: 'SELECT id FROM users'),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        base,
        _view(
          'active_users',
          sqlText: 'SELECT id FROM users WHERE id > 0',
          viewDependencies: const <String>['users'],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>[
      'CREATE OR REPLACE VIEW "active_users" AS '
          'SELECT id FROM users WHERE id > 0;',
    ]);
  });

  test('warns when a target view still depends on a dropped object', () {
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table('users', columns: <SchemaColumn>[_column('id')]),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _view(
          'user_ids',
          sqlText: 'SELECT id FROM users',
          viewDependencies: const <String>['users'],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(_sql(plan), <String>['DROP TABLE "users";']);
    expect(
      plan.warnings,
      contains(contains('View user_ids still depends on users')),
    );
  });

  test('refuses ALTER TABLE on tables with CHECK constraints', () {
    final from = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          columns: <SchemaColumn>[_column('id', type: 'INT64')],
          checks: const <SchemaCheckConstraint>[
            SchemaCheckConstraint(name: 'id_positive', exprSql: 'id > 0'),
          ],
        ),
      ],
    );
    final to = _snapshot(
      objects: <SchemaObjectSummary>[
        _table(
          'users',
          columns: <SchemaColumn>[
            _column('id', type: 'INT64'),
            _column('email'),
          ],
          checks: const <SchemaCheckConstraint>[
            SchemaCheckConstraint(name: 'id_positive', exprSql: 'id > 0'),
          ],
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(plan.statements, isEmpty);
    expect(
      plan.warnings,
      contains(contains('ALTER TABLE is rejected by DecentDB')),
    );
  });

  test('warns about trigger changes without emitting trigger DDL', () {
    final base = _table(
      'users',
      columns: <SchemaColumn>[_column('id', type: 'INT64')],
    );
    final from = _snapshot(objects: <SchemaObjectSummary>[base]);
    final to = _snapshot(
      objects: <SchemaObjectSummary>[base],
      triggers: <TriggerSummary>[
        TriggerSummary(
          name: 'users_after_insert',
          targetName: 'users',
          targetKind: 'table',
          timing: 'AFTER',
          events: const <String>['insert'],
          eventsMask: 1,
          forEachRow: true,
          temporary: false,
          actionSql: 'INSERT INTO audit(id) VALUES (1)',
          ddl: 'CREATE TRIGGER users_after_insert ...;',
        ),
      ],
    );

    final plan = service.plan(from: from, to: to);

    expect(plan.statements, isEmpty);
    expect(
      plan.warnings,
      contains(contains('does not generate CREATE/DROP TRIGGER')),
    );
  });

  test('copies the recorded baseline identity into the plan', () {
    final plan = service.plan(
      from: _snapshot(),
      to: _snapshot(),
      fromVersionId: 'v3',
      fromVersionLabel: 'v3 - baseline',
    );

    expect(plan.fromVersionId, 'v3');
    expect(plan.fromVersionLabel, 'v3 - baseline');
    expect(plan.statements, isEmpty);
  });
}
