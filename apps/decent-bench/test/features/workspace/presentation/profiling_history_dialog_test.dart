import 'package:decent_bench/features/workspace/domain/profiling_history_models.dart';
import 'package:decent_bench/features/workspace/presentation/profiling_history_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ProfilingSnapshot _snapshot({
  required String id,
  required String table,
  required DateTime recordedAt,
  required int rowCount,
  required String fingerprint,
  required double nullPercent,
}) {
  return ProfilingSnapshot(
    id: id,
    recordedAt: recordedAt,
    table: table,
    rowCount: rowCount,
    schemaFingerprint: fingerprint,
    columns: <ProfilingColumnSnapshot>[
      ProfilingColumnSnapshot(column: 'email', nullPercent: nullPercent),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('browses trends, records a snapshot, and deletes history', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    var history = ProfilingHistory.empty
        .add(
          _snapshot(
            id: 's1',
            table: 'orders',
            recordedAt: DateTime.utc(2026, 12, 8, 10),
            rowCount: 100,
            fingerprint: 'fingerprint-a',
            nullPercent: 1,
          ),
        )
        .add(
          _snapshot(
            id: 's2',
            table: 'orders',
            recordedAt: DateTime.utc(2026, 12, 8, 11),
            rowCount: 130,
            fingerprint: 'fingerprint-b',
            nullPercent: 5,
          ),
        );
    String? recordedTable;
    String? deletedTable;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return ProfilingHistoryDialog(
                history: history,
                tables: const <String>['orders', 'users'],
                onRecordSnapshot: (table) async {
                  recordedTable = table;
                  history = history.add(
                    _snapshot(
                      id: 'recorded-$table',
                      table: table,
                      recordedAt: DateTime.utc(2026, 12, 8, 12),
                      rowCount: 150,
                      fingerprint: 'fingerprint-b',
                      nullPercent: 7,
                    ),
                  );
                  setState(() {});
                },
                onDeleteTable: (table) async {
                  deletedTable = table;
                  history = history.removeTable(table);
                  setState(() {});
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Profiling History'), findsOneWidget);
    expect(find.text('+30'), findsOneWidget);
    expect(find.text('Drift'), findsOneWidget);
    expect(find.text('Schema drift'), findsOneWidget);
    expect(find.text('1.0% -> 5.0% null'), findsOneWidget);
    expect(find.text('2 snapshots'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('profiling_history.record')),
    );
    await tester.pumpAndSettle();

    expect(recordedTable, 'orders');
    expect(find.text('3 snapshots'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('profiling_history.status')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('profiling_history.table')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('users').last);
    await tester.pumpAndSettle();

    expect(find.text('No snapshots recorded for "users" yet.'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('profiling_history.record')),
    );
    await tester.pumpAndSettle();
    expect(recordedTable, 'users');

    await tester.tap(
      find.byKey(const ValueKey<String>('profiling_history.table')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('orders').last);
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('profiling_history.delete')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Delete profiling history?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(deletedTable, 'orders');
    expect(
      find.text('No snapshots recorded for "orders" yet.'),
      findsOneWidget,
    );
  });
}
