import 'package:decent_bench/features/workspace/application/diff_service.dart';
import 'package:decent_bench/features/workspace/domain/diff_gateway.dart';
import 'package:decent_bench/features/workspace/domain/diff_models.dart';
import 'package:decent_bench/features/workspace/domain/query_result_models.dart';
import 'package:decent_bench/features/workspace/domain/schema_models.dart';
import 'package:flutter_test/flutter_test.dart';

SchemaColumn _column(
  String name, {
  String type = 'TEXT',
  bool notNull = false,
  bool primaryKey = false,
}) {
  return SchemaColumn(
    name: name,
    type: type,
    notNull: notNull,
    unique: false,
    primaryKey: primaryKey,
    refTable: null,
    refColumn: null,
    refOnDelete: null,
    refOnUpdate: null,
  );
}

SchemaObjectSummary _table(
  String name,
  List<SchemaColumn> columns, {
  List<String> primaryKeyColumns = const <String>[],
  String? sqlText,
}) {
  return SchemaObjectSummary(
    name: name,
    kind: SchemaObjectKind.table,
    columns: columns,
    primaryKeyColumns: primaryKeyColumns,
    sqlText: sqlText,
  );
}

SchemaSnapshot _snapshot(
  List<SchemaObjectSummary> objects, {
  List<IndexSummary> indexes = const <IndexSummary>[],
}) {
  return SchemaSnapshot(
    objects: objects,
    indexes: indexes,
    loadedAt: DateTime.utc(2026, 12, 8),
  );
}

class _FakeDiffGateway implements DiffQueryGateway {
  _FakeDiffGateway({required this.tables});

  final Map<String, List<Map<String, Object?>>> tables;
  final Map<String, _FakeCursor> _cursors = <String, _FakeCursor>{};
  int _nextCursor = 1;
  bool releasedAny = false;

  @override
  Future<QueryResultPage> runQuery({
    required String sql,
    required List<Object?> params,
    required int pageSize,
    Duration? timeout,
  }) async {
    final table = _tableName(sql);
    final rows = tables[table] ?? const <Map<String, Object?>>[];
    if (sql.contains('COUNT(*)')) {
      return QueryResultPage(
        cursorId: null,
        columns: const <String>['__diff_count'],
        rows: <Map<String, Object?>>[
          <String, Object?>{'__diff_count': rows.length},
        ],
        done: true,
        rowsAffected: null,
        elapsed: Duration.zero,
      );
    }
    final projected = <Map<String, Object?>>[];
    final wantsRowId = sql.contains('rowid AS');
    if (wantsRowId) {
      for (var index = 0; index < rows.length; index++) {
        projected.add(<String, Object?>{
          '__decent_bench_diff_rowid': index + 1,
          ...rows[index],
        });
      }
    } else {
      projected.addAll(rows);
    }
    final orderColumn = wantsRowId
        ? '__decent_bench_diff_rowid'
        : _orderColumn(sql);
    if (orderColumn != null) {
      projected.sort(
        (a, b) => (a[orderColumn] as num).compareTo(b[orderColumn] as num),
      );
    }
    final cursorId = 'cursor-${_nextCursor++}';
    _cursors[cursorId] = _FakeCursor(rows: projected, offset: 0);
    return _page(cursorId, pageSize);
  }

  @override
  Future<QueryResultPage> fetchNextPage({
    required String cursorId,
    required int pageSize,
    Duration? timeout,
  }) async {
    final cursor = _cursors[cursorId];
    if (cursor == null) {
      throw StateError('Unknown cursor $cursorId');
    }
    return _page(cursorId, pageSize);
  }

  @override
  Future<void> cancelQuery(String cursorId) async {
    releasedAny = true;
    _cursors.remove(cursorId);
  }

  QueryResultPage _page(String cursorId, int pageSize) {
    final cursor = _cursors[cursorId]!;
    final slice = cursor.rows
        .skip(cursor.offset)
        .take(pageSize)
        .toList(growable: false);
    cursor.offset += slice.length;
    final done = cursor.offset >= cursor.rows.length;
    if (done) {
      _cursors.remove(cursorId);
    }
    return QueryResultPage(
      cursorId: done ? null : cursorId,
      columns: cursor.rows.isEmpty
          ? const <String>[]
          : cursor.rows.first.keys.toList(growable: false),
      rows: slice,
      done: done,
      rowsAffected: null,
      elapsed: Duration.zero,
    );
  }

  String _tableName(String sql) {
    final match = RegExp(r'FROM "([^"]+)"').firstMatch(sql);
    if (match == null) {
      throw StateError('Unsupported fake query: $sql');
    }
    return match.group(1)!.replaceAll('""', '"');
  }

  String? _orderColumn(String sql) {
    final match = RegExp(r'ORDER BY "([^"]+)"').firstMatch(sql);
    return match?.group(1);
  }
}

class _FakeCursor {
  _FakeCursor({required this.rows, required this.offset});

  final List<Map<String, Object?>> rows;
  int offset;
}

void main() {
  group('SchemaDiffService', () {
    test('reports added, removed, and changed objects', () {
      final left = _snapshot(<SchemaObjectSummary>[
        _table('users', <SchemaColumn>[
          _column('id', type: 'INT64', primaryKey: true),
          _column('name'),
        ]),
        _table('orders', <SchemaColumn>[
          _column('id', type: 'INT64', primaryKey: true),
        ]),
      ]);
      final right = _snapshot(<SchemaObjectSummary>[
        _table('users', <SchemaColumn>[
          _column('id', type: 'INT64', primaryKey: true),
          _column('name', notNull: true),
          _column('email'),
        ]),
        _table('customers', <SchemaColumn>[
          _column('id', type: 'INT64', primaryKey: true),
        ]),
      ]);

      final diff = const SchemaDiffService().diffSnapshots(
        left: left,
        right: right,
        leftLabel: 'before',
        rightLabel: 'after',
      );

      expect(diff.addedCount, 1);
      expect(diff.removedCount, 1);
      expect(diff.changedCount, 1);
      expect(diff.hasChanges, isTrue);
      expect(diff.objectNamed('customers')!.status, SchemaObjectStatus.added);
      expect(diff.objectNamed('orders')!.status, SchemaObjectStatus.removed);
      final users = diff.objectNamed('users')!;
      expect(users.status, SchemaObjectStatus.changed);
      expect(
        users.columnChanges.map((change) => change.name),
        containsAll(<String>['name', 'email']),
      );
      final added = users.columnChanges.singleWhere(
        (change) => change.name == 'email',
      );
      expect(added.status, SchemaColumnStatus.added);
      final changedName = users.columnChanges.singleWhere(
        (change) => change.name == 'name',
      );
      expect(changedName.details.join(' '), contains('Not null'));
    });

    test('reports identical snapshots as unchanged', () {
      final snapshot = _snapshot(<SchemaObjectSummary>[
        _table('users', <SchemaColumn>[_column('id', primaryKey: true)]),
      ]);
      final diff = const SchemaDiffService().diffSnapshots(
        left: snapshot,
        right: snapshot,
      );
      expect(diff.hasChanges, isFalse);
      expect(diff.changedCount, 0);
    });

    test('detects index changes for a shared table', () {
      final users = _table('users', <SchemaColumn>[_column('id')]);
      final left = _snapshot(
        <SchemaObjectSummary>[users],
        indexes: const <IndexSummary>[
          IndexSummary(
            name: 'idx_users_id',
            table: 'users',
            columns: <String>['id'],
            unique: false,
            kind: 'btree',
          ),
        ],
      );
      final right = _snapshot(
        <SchemaObjectSummary>[users],
        indexes: const <IndexSummary>[
          IndexSummary(
            name: 'idx_users_id_unique',
            table: 'users',
            columns: <String>['id'],
            unique: true,
            kind: 'btree',
          ),
        ],
      );
      final diff = const SchemaDiffService().diffSnapshots(
        left: left,
        right: right,
      );
      final change = diff.objectNamed('users')!;
      expect(change.status, SchemaObjectStatus.changed);
      expect(change.indexChanges, hasLength(2));
      expect(
        change.indexChanges.join('\n'),
        contains('Removed index: idx_users_id'),
      );
      expect(
        change.indexChanges.join('\n'),
        contains('Added index: idx_users_id_unique'),
      );
    });
  });

  group('TableDataDiffService', () {
    late _FakeDiffGateway gateway;
    late TableDataDiffService service;

    setUp(() {
      gateway = _FakeDiffGateway(
        tables: <String, List<Map<String, Object?>>>{
          'left': <Map<String, Object?>>[
            <String, Object?>{'id': 1, 'value': 'a'},
            <String, Object?>{'id': 2, 'value': 'b'},
            <String, Object?>{'id': 3, 'value': 'c'},
          ],
          'right': <Map<String, Object?>>[
            <String, Object?>{'id': 1, 'value': 'a'},
            <String, Object?>{'id': 2, 'value': 'B'},
            <String, Object?>{'id': 4, 'value': 'd'},
          ],
        },
      );
      service = TableDataDiffService(gateway: gateway, pageSize: 2);
    });

    test('matches, changes, and additions are counted', () async {
      final result = await service.diffTables(
        leftTable: 'left',
        rightTable: 'right',
        primaryKeyColumns: const <String>['id'],
      );

      expect(result.leftRowCount, 3);
      expect(result.rightRowCount, 3);
      expect(result.matchedCount, 1);
      expect(result.changedCount, 1);
      expect(result.onlyLeftCount, 1);
      expect(result.onlyRightCount, 1);
      expect(result.totalDifferences, 3);
      expect(result.truncated, isFalse);
      expect(result.isEqual, isFalse);
      expect(result.warning, isNull);
      expect(gateway.releasedAny, isTrue, reason: 'Cursors must be released.');
      final changed = result.mismatches.singleWhere(
        (mismatch) => mismatch.change == TableRowChange.changed,
      );
      expect(changed.key, 'id=2');
      expect(changed.left!['value'], 'b');
      expect(changed.right!['value'], 'B');
    });

    test('identical tables compare equal', () async {
      gateway.tables['copy'] = <Map<String, Object?>>[
        <String, Object?>{'id': 1, 'value': 'a'},
        <String, Object?>{'id': 2, 'value': 'b'},
      ];
      gateway.tables['copy2'] = <Map<String, Object?>>[
        <String, Object?>{'id': 1, 'value': 'a'},
        <String, Object?>{'id': 2, 'value': 'b'},
      ];

      final result = await service.diffTables(
        leftTable: 'copy',
        rightTable: 'copy2',
        primaryKeyColumns: const <String>['id'],
      );
      expect(result.isEqual, isTrue);
      expect(result.totalDifferences, 0);
    });

    test('stops at maxRows and marks the comparison truncated', () async {
      final limited = TableDataDiffService(
        gateway: gateway,
        pageSize: 2,
        maxRows: 1,
      );
      final result = await limited.diffTables(
        leftTable: 'left',
        rightTable: 'right',
        primaryKeyColumns: const <String>['id'],
      );
      expect(result.truncated, isTrue);
      expect(result.warning, contains('Comparison stopped after 1 rows'));
    });

    test('compares by rowid when no primary key is given', () async {
      final result = await service.diffTables(
        leftTable: 'left',
        rightTable: 'right',
      );
      expect(result.warning, contains('no primary key'));
      expect(result.mismatches, isNotEmpty);
      expect(result.mismatches.first.key, startsWith('rowid '));
    });
  });
}
