import 'package:decent_bench/features/workspace/domain/schema_evolution_models.dart';
import 'package:decent_bench/features/workspace/domain/schema_models.dart';
import 'package:decent_bench/features/workspace/presentation/schema_evolution_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

SchemaColumn _column(
  String name, {
  String type = 'TEXT',
  bool primaryKey = false,
}) {
  return SchemaColumn(
    name: name,
    type: type,
    notNull: false,
    unique: false,
    primaryKey: primaryKey,
    refTable: null,
    refColumn: null,
    refOnDelete: null,
    refOnUpdate: null,
  );
}

SchemaSnapshot _snapshot(List<SchemaColumn> columns) {
  return SchemaSnapshot(
    objects: <SchemaObjectSummary>[
      SchemaObjectSummary(
        name: 'users',
        kind: SchemaObjectKind.table,
        columns: columns,
        primaryKeyColumns: const <String>['id'],
      ),
    ],
    indexes: const <IndexSummary>[],
    triggers: const <TriggerSummary>[],
    loadedAt: DateTime.utc(2026, 12, 8),
  );
}

SchemaVersion _version({
  required String id,
  required String label,
  required SchemaSnapshot snapshot,
}) {
  return SchemaVersion(
    id: id,
    label: label,
    recordedAt: DateTime.utc(2026, 12, 8),
    fingerprint: schemaFingerprint(snapshot),
    snapshot: snapshot,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('lists statements, badges destructive changes, and opens SQL', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final baseline = _snapshot(<SchemaColumn>[
      _column('id', type: 'INT64', primaryKey: true),
      _column('legacy'),
    ]);
    final current = _snapshot(<SchemaColumn>[
      _column('id', type: 'INT64', primaryKey: true),
      _column('email'),
    ]);
    final library = SchemaVersionLibrary()
      ..add(_version(id: 'v1', label: 'v1 - baseline', snapshot: baseline));
    var openedSql = '';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SchemaEvolutionDialog(
            versions: library,
            current: current,
            onRecordVersion: (label) async {
              library.add(
                _version(
                  id: 'recorded-${library.versions.length}',
                  label: label,
                  snapshot: current,
                ),
              );
            },
            onOpenSql: (sql) {
              openedSql = sql;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Schema Evolution'), findsOneWidget);
    expect(find.text('Recorded versions'), findsOneWidget);
    expect(find.text('v1 - baseline'), findsOneWidget);
    expect(find.text('Migration plan from v1 - baseline'), findsOneWidget);
    expect(find.textContaining('ADD COLUMN "email"'), findsOneWidget);
    expect(find.textContaining('DROP COLUMN "legacy"'), findsOneWidget);
    expect(find.text('Destructive'), findsWidgets);

    await tester.tap(find.text('Open in SQL editor'));
    await tester.pumpAndSettle();

    expect(openedSql, contains('ALTER TABLE "users" ADD COLUMN "email" TEXT;'));
    expect(openedSql, contains('ALTER TABLE "users" DROP COLUMN "legacy";'));
    expect(openedSql.split('\n'), hasLength(2));
    expect(find.textContaining('Nothing was executed'), findsOneWidget);
  });

  testWidgets('records the current schema and selects the new baseline', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final baseline = _snapshot(<SchemaColumn>[
      _column('id', type: 'INT64', primaryKey: true),
    ]);
    final current = _snapshot(<SchemaColumn>[
      _column('id', type: 'INT64', primaryKey: true),
      _column('email'),
    ]);
    final library = SchemaVersionLibrary()
      ..add(_version(id: 'v1', label: 'v1', snapshot: baseline));
    final recordedLabels = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SchemaEvolutionDialog(
            versions: library,
            current: current,
            onRecordVersion: (label) async {
              recordedLabels.add(label);
              library.add(
                _version(
                  id: 'recorded-${library.versions.length}',
                  label: label,
                  snapshot: current,
                ),
              );
            },
            onOpenSql: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'v2 - after email');
    await tester.tap(find.text('Record current schema'));
    await tester.pumpAndSettle();

    expect(recordedLabels, <String>['v2 - after email']);
    expect(find.text('v2 - after email'), findsOneWidget);
    expect(
      find.text('Recorded schema version "v2 - after email".'),
      findsOneWidget,
    );
    expect(find.text('Migration plan from v2 - after email'), findsOneWidget);
    expect(
      find.text(
        'The current schema matches the baseline. No migration '
        'statements are needed.',
      ),
      findsOneWidget,
    );
  });
}
