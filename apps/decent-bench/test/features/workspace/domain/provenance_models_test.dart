import 'package:decent_bench/features/workspace/domain/provenance_models.dart';
import 'package:decent_bench/features/workspace/domain/query_tab_models.dart';
import 'package:decent_bench/features/workspace/domain/saved_query_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final at = DateTime.utc(2026, 12, 8, 12);

  ProvenanceRecord importRecord() {
    return ProvenanceRecord(
      id: 'prov-1',
      kind: ProvenanceEventKind.import,
      occurredAt: at,
      databasePath: '/tmp/app.ddb',
      summary: 'Imported 3 rows',
      sourcePath: '/tmp/orders.csv',
      sourceSizeBytes: 42,
      sourceHeaderSha256: 'abc',
      formatLabel: 'CSV',
      profileName: 'Sales export',
      tables: const <ProvenanceTableRecord>[
        ProvenanceTableRecord(name: 'orders', rowCount: 3),
      ],
      warnings: const <String>['name conflicts renamed'],
      transforms: const <String>['orders: 1 computed column(s)'],
    );
  }

  test('record round-trips through JSON', () {
    final decoded = ProvenanceRecord.fromJson(importRecord().toJson());
    expect(decoded.kind, ProvenanceEventKind.import);
    expect(decoded.sourcePath, '/tmp/orders.csv');
    expect(decoded.sourceHeaderSha256, 'abc');
    expect(decoded.tables.single.name, 'orders');
    expect(decoded.transforms.single, contains('computed'));
    expect(decoded.occurredAt, at);
  });

  test('log round-trips and keeps newest first', () {
    final log = ProvenanceLog.empty
        .add(importRecord())
        .add(
          ProvenanceRecord(
            id: 'prov-2',
            kind: ProvenanceEventKind.mutation,
            occurredAt: at.add(const Duration(minutes: 1)),
            databasePath: '/tmp/app.ddb',
            summary: 'UPDATE orders',
            tables: const <ProvenanceTableRecord>[
              ProvenanceTableRecord(name: 'orders'),
            ],
            sql: 'UPDATE orders SET status = 1',
            rowsAffected: 2,
          ),
        );
    expect(log.records.first.id, 'prov-2');
    final decoded = ProvenanceLog.decode(log.encode());
    expect(decoded.records, hasLength(2));
    expect(decoded.forTable('orders'), hasLength(2));
    expect(decoded.forTable('missing'), isEmpty);
  });

  test('log retention is bounded', () {
    var log = ProvenanceLog.empty;
    for (var index = 0; index < ProvenanceLog.maxRecords + 5; index++) {
      log = log.add(
        ProvenanceRecord(
          id: 'prov-$index',
          kind: ProvenanceEventKind.mutation,
          occurredAt: at,
          databasePath: '/tmp/app.ddb',
          summary: 'event $index',
          tables: const <ProvenanceTableRecord>[
            ProvenanceTableRecord(name: 'orders'),
          ],
        ),
      );
    }
    expect(log.records, hasLength(ProvenanceLog.maxRecords));
    expect(log.records.first.id, 'prov-${ProvenanceLog.maxRecords + 4}');
    expect(log.records.any((record) => record.id == 'prov-0'), isFalse);
  });

  test('impact combines records, saved queries, and open tabs', () {
    final log = ProvenanceLog.empty.add(importRecord());
    final impact = buildProvenanceImpact(
      table: 'orders',
      log: log,
      savedQueries: <SavedQuery>[
        SavedQuery(
          id: 'q1',
          name: 'Orders',
          sql: 'SELECT * FROM orders',
          createdAt: at,
          updatedAt: at,
        ),
        SavedQuery(
          id: 'q2',
          name: 'Customers',
          sql: 'SELECT * FROM customers',
          createdAt: at,
          updatedAt: at,
        ),
      ],
      openTabs: <QueryTabState>[
        QueryTabState.initial(
          id: 't1',
          title: 'Orders',
          sql: 'SELECT * FROM orders',
        ),
        QueryTabState.initial(id: 't2', title: 'Other', sql: 'SELECT 1'),
      ],
    );
    expect(impact.records, hasLength(1));
    expect(impact.savedQueries.single.name, 'Orders');
    expect(impact.openTabs.single.title, 'Orders');
    expect(impact.isEmpty, isFalse);
  });

  test('extracts tables from mutating SQL', () {
    expect(tablesTouchedBySql('UPDATE orders SET a = 1'), <String>['orders']);
    expect(
      tablesTouchedBySql('INSERT INTO "main"."items" VALUES (1)'),
      <String>['items'],
    );
    expect(tablesTouchedBySql('DELETE FROM orders WHERE id = 1;'), <String>[
      'orders',
    ]);
    expect(
      tablesTouchedBySql('CREATE TABLE IF NOT EXISTS audit_log (id INTEGER)'),
      <String>['audit_log'],
    );
    expect(tablesTouchedBySql('SELECT * FROM orders'), isEmpty);
  });

  test('table reference check respects identifier boundaries', () {
    expect(sqlReferencesTable('SELECT * FROM orders', 'orders'), isTrue);
    expect(sqlReferencesTable('SELECT * FROM "orders"', 'orders'), isTrue);
    expect(sqlReferencesTable('SELECT * FROM order_items', 'orders'), isFalse);
    expect(sqlReferencesTable('SELECT * FROM main.orders', 'orders'), isTrue);
    expect(sqlReferencesTable('', 'orders'), isFalse);
  });
}
