import 'package:decent_bench/features/workspace/domain/database_search.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeGateway implements DatabaseSearchGateway {
  _FakeGateway(this.rowsByTable);

  final Map<String, List<Map<String, Object?>>> rowsByTable;
  final List<String> calls = <String>[];
  int failuresRemaining = 0;

  @override
  Future<List<Map<String, Object?>>> runSearchQuery({
    required String sql,
    required List<Object?> params,
    required int limit,
  }) async {
    calls.add(sql);
    if (failuresRemaining > 0) {
      failuresRemaining--;
      throw StateError('table is locked');
    }
    for (final entry in rowsByTable.entries) {
      if (sql.contains('"${entry.key}"')) {
        return entry.value.take(limit).toList(growable: false);
      }
    }
    return const <Map<String, Object?>>[];
  }
}

DatabaseSearchTable table(
  String name, {
  List<String> columns = const <String>['name'],
  bool isView = false,
}) {
  return DatabaseSearchTable(
    name: name,
    columns: <DatabaseSearchColumn>[
      for (final column in columns)
        DatabaseSearchColumn(name: column, type: 'TEXT'),
    ],
    isView: isView,
  );
}

void main() {
  test('builds a parameterized bounded query with rowid for tables', () {
    final sql = buildDatabaseSearchSql(
      table('orders', columns: <String>['customer', 'status']),
      limit: 25,
    );
    expect(sql, contains('rowid AS __rowid'));
    expect(sql, contains('FROM "orders"'));
    expect(sql, contains('LOWER(CAST("customer" AS TEXT)) LIKE \$1'));
    expect(sql, contains('OR LOWER(CAST("status" AS TEXT)) LIKE \$1'));
    expect(sql, contains('LIMIT 25'));
    expect(sql, isNot(contains('alice')));
  });

  test('views do not project rowid', () {
    final sql = buildDatabaseSearchSql(
      table('order_view', isView: true),
      limit: 10,
    );
    expect(sql, isNot(contains('__rowid')));
    expect(sql, contains('FROM "order_view"'));
  });

  test('streams hits per table and completes', () async {
    final gateway = _FakeGateway(<String, List<Map<String, Object?>>>{
      'orders': <Map<String, Object?>>[
        <String, Object?>{'__rowid': 1, 'name': 'Alice'},
        <String, Object?>{'__rowid': 2, 'name': 'Alicia'},
      ],
      'customers': <Map<String, Object?>>[
        <String, Object?>{'__rowid': 9, 'name': 'Alice'},
      ],
    });
    final service = DatabaseSearchService(gateway: gateway, pageSize: 10);
    final updates = await service
        .search(
          term: ' ali ',
          tables: <DatabaseSearchTable>[table('orders'), table('customers')],
        )
        .toList();

    final hits = <DatabaseSearchHit>[
      for (final update in updates) ...update.hits,
    ];
    expect(hits, hasLength(3));
    expect(hits.first.table, 'orders');
    expect(hits.first.matchedColumn, 'name');
    expect(hits.first.rowId, 1);
    expect(updates.last.done, isTrue);
    expect(updates.last.scannedTables, 2);
    expect(gateway.calls, hasLength(2));
  });

  test('reports truncation when a table fills its limit', () async {
    final gateway = _FakeGateway(<String, List<Map<String, Object?>>>{
      'orders': <Map<String, Object?>>[
        for (var index = 0; index < 5; index++)
          <String, Object?>{'__rowid': index, 'name': 'Alice'},
      ],
    });
    final service = DatabaseSearchService(gateway: gateway, pageSize: 5);
    final updates = await service
        .search(term: 'alice', tables: <DatabaseSearchTable>[table('orders')])
        .toList();
    final hits = <DatabaseSearchHit>[
      for (final update in updates) ...update.hits,
    ];
    expect(updates.last.truncated, isTrue);
    expect(hits, hasLength(5));
  });

  test('stops at maxHits across tables', () async {
    final gateway = _FakeGateway(<String, List<Map<String, Object?>>>{
      'a': <Map<String, Object?>>[
        <String, Object?>{'__rowid': 1, 'name': 'Alice'},
      ],
      'b': <Map<String, Object?>>[
        <String, Object?>{'__rowid': 2, 'name': 'Alice'},
      ],
    });
    final service = DatabaseSearchService(
      gateway: gateway,
      pageSize: 5,
      maxHits: 1,
    );
    final updates = await service
        .search(
          term: 'alice',
          tables: <DatabaseSearchTable>[table('a'), table('b')],
        )
        .toList();
    final hits = <DatabaseSearchHit>[
      for (final update in updates) ...update.hits,
    ];
    expect(hits, hasLength(1));
    expect(updates.last.truncated, isTrue);
  });

  test('honors cancellation between tables', () async {
    final gateway = _FakeGateway(<String, List<Map<String, Object?>>>{
      'a': <Map<String, Object?>>[
        <String, Object?>{'__rowid': 1, 'name': 'Alice'},
      ],
      'b': <Map<String, Object?>>[
        <String, Object?>{'__rowid': 2, 'name': 'Alice'},
      ],
    });
    var checks = 0;
    final service = DatabaseSearchService(gateway: gateway);
    final updates = await service
        .search(
          term: 'alice',
          tables: <DatabaseSearchTable>[table('a'), table('b')],
          isCancelled: () => checks++ > 0,
        )
        .toList();
    expect(updates.last.cancelled, isTrue);
    expect(updates.last.done, isTrue);
    expect(gateway.calls, hasLength(1));
  });

  test('continues after a per-table failure and reports it', () async {
    final gateway = _FakeGateway(<String, List<Map<String, Object?>>>{
      'a': <Map<String, Object?>>[
        <String, Object?>{'__rowid': 1, 'name': 'Alice'},
      ],
    });
    gateway.failuresRemaining = 1;
    final service = DatabaseSearchService(gateway: gateway);
    final updates = await service
        .search(term: 'alice', tables: <DatabaseSearchTable>[table('a')])
        .toList();
    expect(updates.last.messages.first, contains('Could not search a'));
    expect(updates.last.done, isTrue);
  });

  test('empty term or no searchable tables finishes immediately', () async {
    final gateway = _FakeGateway(const <String, List<Map<String, Object?>>>{});
    final service = DatabaseSearchService(gateway: gateway);
    final emptyTerm = await service
        .search(term: '  ', tables: <DatabaseSearchTable>[table('a')])
        .toList();
    expect(emptyTerm.last.done, isTrue);
    expect(gateway.calls, isEmpty);

    final noColumns = await service
        .search(
          term: 'alice',
          tables: <DatabaseSearchTable>[
            const DatabaseSearchTable(
              name: 'a',
              columns: <DatabaseSearchColumn>[],
              isView: false,
            ),
          ],
        )
        .toList();
    expect(noColumns.last.done, isTrue);
    expect(gateway.calls, isEmpty);
  });
}
