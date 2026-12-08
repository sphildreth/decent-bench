import 'package:decent_bench/features/workspace/domain/schema_documentation.dart';
import 'package:decent_bench/features/workspace/domain/schema_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  SchemaColumn column(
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

  SchemaObjectSummary table(
    String name, {
    List<SchemaColumn> columns = const <SchemaColumn>[],
    List<SchemaCheckConstraint> checks = const <SchemaCheckConstraint>[],
    List<SchemaForeignKey> foreignKeys = const <SchemaForeignKey>[],
    List<String> primaryKeyColumns = const <String>[],
  }) {
    return SchemaObjectSummary(
      name: name,
      kind: SchemaObjectKind.table,
      columns: columns,
      checks: checks,
      foreignKeys: foreignKeys,
      primaryKeyColumns: primaryKeyColumns,
    );
  }

  SchemaObjectSummary view(
    String name, {
    List<SchemaColumn> columns = const <SchemaColumn>[],
    String? sqlText,
    String? ddl,
  }) {
    return SchemaObjectSummary(
      name: name,
      kind: SchemaObjectKind.view,
      columns: columns,
      sqlText: sqlText,
      ddl: ddl,
    );
  }

  SchemaSnapshot snapshot({
    List<SchemaObjectSummary> objects = const <SchemaObjectSummary>[],
    List<IndexSummary> indexes = const <IndexSummary>[],
    List<TriggerSummary> triggers = const <TriggerSummary>[],
  }) {
    return SchemaSnapshot(
      objects: objects,
      indexes: indexes,
      triggers: triggers,
      loadedAt: DateTime(2026, 12, 8),
    );
  }

  IndexSummary index(
    String name, {
    required String tableName,
    required List<String> columns,
    bool unique = false,
    String kind = 'btree',
    String? predicateSql,
  }) {
    return IndexSummary(
      name: name,
      table: tableName,
      columns: columns,
      unique: unique,
      kind: kind,
      predicateSql: predicateSql,
    );
  }

  TriggerSummary trigger(
    String name, {
    required String targetName,
    String timing = 'AFTER',
    List<String> events = const <String>['INSERT'],
    String actionSql = 'SELECT 1',
  }) {
    return TriggerSummary(
      name: name,
      targetName: targetName,
      targetKind: 'table',
      timing: timing,
      events: events,
      eventsMask: 1,
      forEachRow: true,
      temporary: false,
      actionSql: actionSql,
      ddl: 'CREATE TRIGGER $name',
    );
  }

  test('repeated generation emits identical output with sorted sections', () {
    final schema = snapshot(
      objects: <SchemaObjectSummary>[
        table(
          'zeta',
          columns: <SchemaColumn>[column('z_col'), column('a_col')],
        ),
        table('alpha', columns: <SchemaColumn>[column('id')]),
        view('z_view', sqlText: 'SELECT 1'),
        view('a_view', sqlText: 'SELECT 2'),
      ],
      indexes: <IndexSummary>[
        index('z_idx', tableName: 'zeta', columns: const <String>['z_col']),
        index('a_idx', tableName: 'zeta', columns: const <String>['a_col']),
      ],
    );

    final first = generateSchemaDocumentation(schema);
    final second = generateSchemaDocumentation(schema);

    expect(first.content, second.content);
    expect(first.warnings, second.warnings);
    expect(
      first.content.indexOf('### alpha'),
      lessThan(first.content.indexOf('### zeta')),
    );
    expect(
      first.content.indexOf('### a_view'),
      lessThan(first.content.indexOf('### z_view')),
    );
    expect(
      first.content.indexOf('- a_idx:'),
      lessThan(first.content.indexOf('- z_idx:')),
    );
    expect(
      first.content.indexOf('| z_col |'),
      lessThan(first.content.indexOf('| a_col |')),
    );
  });

  test(
    'markdown documents columns, keys, indexes, constraints, and triggers',
    () {
      final users = table(
        'users',
        primaryKeyColumns: const <String>['id'],
        columns: <SchemaColumn>[
          column(
            'id',
            type: 'INTEGER',
            notNull: true,
            unique: true,
            primaryKey: true,
          ),
          column(
            'email',
            notNull: true,
            unique: true,
            defaultExpr: "'unknown'",
          ),
          column(
            'display_name',
            generatedExpr: 'first_name || last_name',
            generatedStored: true,
          ),
          column(
            'org_id',
            type: 'INTEGER',
            refTable: 'orgs',
            refColumn: 'id',
            refOnDelete: 'CASCADE',
          ),
        ],
        checks: <SchemaCheckConstraint>[
          const SchemaCheckConstraint(
            name: 'email_present',
            exprSql: "email <> ''",
          ),
        ],
        foreignKeys: <SchemaForeignKey>[
          const SchemaForeignKey(
            name: 'fk_users_org',
            columns: <String>['org_id'],
            referencedTable: 'orgs',
            referencedColumns: <String>['id'],
            onDelete: 'CASCADE',
          ),
        ],
      );
      final schema = snapshot(
        objects: <SchemaObjectSummary>[users],
        indexes: <IndexSummary>[
          index(
            'idx_users_email',
            tableName: 'users',
            columns: const <String>['email'],
            unique: true,
          ),
          index(
            'idx_users_org',
            tableName: 'users',
            columns: const <String>['org_id'],
            predicateSql: 'org_id IS NOT NULL',
          ),
        ],
        triggers: <TriggerSummary>[
          trigger(
            'users_audit',
            targetName: 'users',
            events: const <String>['INSERT', 'UPDATE'],
            actionSql: 'INSERT INTO audit (user_id) VALUES (NEW.id)',
          ),
        ],
      );

      final result = generateSchemaDocumentation(schema);

      expect(result.tableCount, 1);
      expect(result.columnCount, 4);
      expect(result.warnings, isEmpty);
      expect(
        result.content,
        contains('| Name | Type | Nullability | Default | Generated | Key |'),
      );
      expect(
        result.content,
        contains('| id | INTEGER | NOT NULL | - | - | PK |'),
      );
      expect(
        result.content,
        contains("| email | TEXT | NOT NULL | 'unknown' | - | UNIQUE |"),
      );
      expect(result.content, contains(r'first_name \|\| last_name (stored)'));
      expect(
        result.content,
        contains('| org_id | INTEGER | NULL | - | - | FK -> orgs(id) |'),
      );
      expect(result.content, contains('- PRIMARY KEY (id)'));
      expect(result.content, contains('- UNIQUE (email)'));
      expect(result.content, contains("CHECK email_present (email <> '')"));
      expect(
        result.content,
        contains(
          'FK fk_users_org (org_id) REFERENCES orgs(id) ON DELETE CASCADE',
        ),
      );
      expect(
        result.content,
        contains('idx_users_email: unique, btree on email'),
      );
      expect(
        result.content,
        contains('idx_users_org: btree on org_id where org_id IS NOT NULL'),
      );
      expect(
        result.content,
        contains('users_audit: AFTER INSERT, UPDATE FOR EACH ROW'),
      );
      expect(result.content, contains('#### Indexes'));
      expect(result.content, contains('#### Constraints'));
      expect(result.content, contains('#### Triggers'));
      expect(result.content, contains('(#users)'));
      expect(result.content, isNot(contains('#### Sample rows')));
    },
  );

  test('html output escapes values and stays self-contained', () {
    final schema = snapshot(
      objects: <SchemaObjectSummary>[
        table(
          'orders<&"\'>',
          columns: <SchemaColumn>[
            column(
              'total<&"\'>',
              type: 'INT<&>',
              notNull: true,
              defaultExpr: '"<&"',
            ),
          ],
        ),
      ],
    );

    final result = generateSchemaDocumentation(
      schema,
      options: const SchemaDocumentationOptions(
        format: SchemaDocFormat.html,
        title: 'Report <& "quotes">',
      ),
    );

    expect(result.content, startsWith('<!DOCTYPE html>'));
    expect(result.content, contains('<html lang="en">'));
    expect(result.content, contains('<table>'));
    expect(result.content, contains('<thead>'));
    expect(result.content, contains('<th scope="col">Name</th>'));
    expect(result.content, contains('&lt;'));
    expect(result.content, contains('&amp;'));
    expect(result.content, contains('&quot;'));
    expect(result.content, contains('&#39;'));
    expect(
      result.content,
      contains('<title>Report &lt;&amp; &quot;quotes&quot;&gt;</title>'),
    );
    expect(result.content, isNot(contains('orders<&')));
    expect(result.content, isNot(contains('total<&')));
    expect(result.content, isNot(contains('INT<&>')));
    expect(result.content, isNot(contains('<script')));
    expect(result.content, isNot(contains('<link')));
    expect(result.content, isNot(contains('http://')));
    expect(result.content, isNot(contains('https://')));
  });

  test('markdown escapes pipes and newlines in table cells', () {
    final schema = snapshot(
      objects: <SchemaObjectSummary>[
        table('pipe_table', columns: <SchemaColumn>[column('a|b')]),
      ],
    );

    final result = generateSchemaDocumentation(
      schema,
      options: const SchemaDocumentationOptions(includeSamples: true),
      samples: <String, List<Map<String, Object?>>>{
        'pipe_table': <Map<String, Object?>>[
          <String, Object?>{'a|b': 'first\nsecond | last'},
        ],
      },
    );

    expect(result.content, contains(r'a\|b'));
    expect(result.content, contains(r'first<br>second \| last'));
    expect(result.content, isNot(contains('first\nsecond')));
    expect(result.content, contains(r'| first<br>second \| last |'));
    expect(result.warnings, isEmpty);
  });

  test('samples are opt-in and capped by sampleRows', () {
    final schema = snapshot(
      objects: <SchemaObjectSummary>[
        table('users', columns: <SchemaColumn>[column('id', type: 'INTEGER')]),
      ],
    );
    final samples = <String, List<Map<String, Object?>>>{
      'users': <Map<String, Object?>>[
        <String, Object?>{'id': 1},
        <String, Object?>{'id': 2},
        <String, Object?>{'id': 3},
        <String, Object?>{'id': 4},
        <String, Object?>{'id': 5},
      ],
    };

    final withoutSamples = generateSchemaDocumentation(schema);
    expect(withoutSamples.content, isNot(contains('#### Sample rows')));

    final defaultCap = generateSchemaDocumentation(
      schema,
      options: const SchemaDocumentationOptions(includeSamples: true),
      samples: samples,
    );
    expect(defaultCap.content, contains('#### Sample rows'));
    expect(defaultCap.content, contains('| 1 |'));
    expect(defaultCap.content, contains('| 3 |'));
    expect(defaultCap.content, isNot(contains('| 4 |')));
    expect(defaultCap.content, isNot(contains('| 5 |')));
    expect(defaultCap.warnings, isEmpty);

    final explicitCap = generateSchemaDocumentation(
      schema,
      options: const SchemaDocumentationOptions(
        includeSamples: true,
        sampleRows: 2,
      ),
      samples: samples,
    );
    expect(explicitCap.content, contains('| 2 |'));
    expect(explicitCap.content, isNot(contains('| 3 |')));
  });

  test('empty schema still produces a titled document with zero counts', () {
    final markdown = generateSchemaDocumentation(SchemaSnapshot.empty());

    expect(markdown.tableCount, 0);
    expect(markdown.columnCount, 0);
    expect(markdown.warnings, isEmpty);
    expect(markdown.content, contains('# Schema Documentation'));
    expect(markdown.content, contains('## Table of Contents'));
    expect(markdown.content, contains('_No tables or views._'));

    final html = generateSchemaDocumentation(
      SchemaSnapshot.empty(),
      options: const SchemaDocumentationOptions(format: SchemaDocFormat.html),
    );
    expect(html.content, startsWith('<!DOCTYPE html>'));
    expect(html.content, contains('<title>Schema Documentation</title>'));
    expect(html.content, contains('No tables or views were found.'));
    expect(html.tableCount, 0);
    expect(html.columnCount, 0);
  });

  test('view sections include the definition', () {
    final schema = snapshot(
      objects: <SchemaObjectSummary>[
        view(
          'active_users',
          columns: <SchemaColumn>[
            column('id', type: 'INTEGER'),
            column('email'),
          ],
          sqlText: 'SELECT id, email FROM users WHERE active = 1;',
        ),
      ],
    );

    final markdown = generateSchemaDocumentation(schema);

    expect(markdown.tableCount, 0);
    expect(markdown.columnCount, 2);
    expect(markdown.content, contains('## Views'));
    expect(markdown.content, contains('### active_users'));
    expect(markdown.content, contains('_View_'));
    expect(markdown.content, contains('#### Definition'));
    expect(
      markdown.content,
      contains('SELECT id, email FROM users WHERE active = 1;'),
    );

    final html = generateSchemaDocumentation(
      schema,
      options: const SchemaDocumentationOptions(format: SchemaDocFormat.html),
    );
    expect(html.content, contains('<h2 id="views">Views</h2>'));
    expect(html.content, contains('<h3 id="active_users">active_users</h3>'));
    expect(
      html.content,
      contains(
        '<pre><code>SELECT id, email FROM users WHERE active = 1;</code></pre>',
      ),
    );
  });

  test('warns when samples are requested but unavailable', () {
    final schema = snapshot(
      objects: <SchemaObjectSummary>[
        table('users', columns: <SchemaColumn>[column('id')]),
      ],
    );

    final requested = generateSchemaDocumentation(
      schema,
      options: const SchemaDocumentationOptions(includeSamples: true),
    );
    expect(requested.warnings, <String>[
      'No sample rows were provided for "users".',
    ]);
    expect(requested.content, isNot(contains('#### Sample rows')));

    final supplied = generateSchemaDocumentation(
      schema,
      options: const SchemaDocumentationOptions(includeSamples: true),
      samples: <String, List<Map<String, Object?>>>{
        'users': <Map<String, Object?>>[
          <String, Object?>{'id': 1},
        ],
      },
    );
    expect(supplied.warnings, isEmpty);

    final notRequested = generateSchemaDocumentation(schema);
    expect(notRequested.warnings, isEmpty);
  });

  test('long view definitions are truncated with a warning', () {
    final longDefinition =
        '${List<String>.filled(2100, 'x').join()}TAIL_MARKER';
    final schema = snapshot(
      objects: <SchemaObjectSummary>[
        view('wide_view', sqlText: longDefinition),
      ],
    );

    final result = generateSchemaDocumentation(schema);

    expect(result.warnings, hasLength(1));
    expect(result.warnings.single, contains('wide_view'));
    expect(result.warnings.single, contains('truncated to 2000 characters'));
    expect(result.content, isNot(contains('TAIL_MARKER')));
    expect(result.content, contains('...'));
    expect(
      result.content,
      contains(
        '${List<String>.filled(schemaDocumentationMaxDefinitionLength, 'x').join()}...',
      ),
    );
  });

  test('section options can suppress indexes, constraints, and triggers', () {
    final schema = snapshot(
      objects: <SchemaObjectSummary>[
        table(
          'users',
          columns: <SchemaColumn>[
            column('id', type: 'INTEGER', primaryKey: true),
          ],
          checks: <SchemaCheckConstraint>[
            const SchemaCheckConstraint(name: 'id_positive', exprSql: 'id > 0'),
          ],
        ),
      ],
      indexes: <IndexSummary>[
        index(
          'idx_users_id',
          tableName: 'users',
          columns: const <String>['id'],
        ),
      ],
      triggers: <TriggerSummary>[trigger('users_audit', targetName: 'users')],
    );

    final result = generateSchemaDocumentation(
      schema,
      options: const SchemaDocumentationOptions(
        includeIndexes: false,
        includeTriggers: false,
        includeConstraints: false,
      ),
    );

    expect(result.content, contains('#### Columns'));
    expect(result.content, isNot(contains('#### Indexes')));
    expect(result.content, isNot(contains('#### Constraints')));
    expect(result.content, isNot(contains('#### Triggers')));
    expect(result.content, isNot(contains('idx_users_id')));
    expect(result.content, isNot(contains('users_audit')));
  });
}
