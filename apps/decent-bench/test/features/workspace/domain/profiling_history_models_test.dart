import 'dart:convert';

import 'package:decent_bench/features/workspace/domain/profiling_history_models.dart';
import 'package:flutter_test/flutter_test.dart';

ProfilingColumnSnapshot _column(
  String name, {
  double? nullPercent,
  int? distinctCount,
  String? minValue,
  String? maxValue,
}) {
  return ProfilingColumnSnapshot(
    column: name,
    nullPercent: nullPercent,
    distinctCount: distinctCount,
    minValue: minValue,
    maxValue: maxValue,
  );
}

ProfilingSnapshot _snapshot({
  required String id,
  required String table,
  required DateTime recordedAt,
  required int rowCount,
  String fingerprint = 'fingerprint-a',
  List<ProfilingColumnSnapshot> columns = const <ProfilingColumnSnapshot>[],
  int? duplicateGroupCount,
}) {
  return ProfilingSnapshot(
    id: id,
    recordedAt: recordedAt,
    table: table,
    rowCount: rowCount,
    schemaFingerprint: fingerprint,
    columns: columns,
    duplicateGroupCount: duplicateGroupCount,
  );
}

DateTime _at(int minute) => DateTime.utc(2026, 12, 8, 10, minute);

void main() {
  group('ProfilingSnapshot JSON', () {
    test('round-trips every metric including unknown values', () {
      final snapshot = _snapshot(
        id: 'snapshot-1',
        table: 'orders',
        recordedAt: _at(1),
        rowCount: 1200,
        fingerprint: 'sha256:abc',
        duplicateGroupCount: 3,
        columns: <ProfilingColumnSnapshot>[
          _column(
            'id',
            nullPercent: 0,
            distinctCount: 1200,
            minValue: '1',
            maxValue: '1200',
          ),
          const ProfilingColumnSnapshot(column: 'notes'),
        ],
      );

      final restored = ProfilingSnapshot.fromJson(snapshot.toJson());

      expect(restored, snapshot);
      expect(restored.columns.first.minValue, '1');
      expect(restored.columns.last.nullPercent, isNull);
      expect(restored.columns.last.distinctCount, isNull);
      expect(restored.duplicateGroupCount, 3);
    });

    test('tolerates missing fields', () {
      final restored = ProfilingSnapshot.fromJson(const <String, Object?>{});

      expect(restored.id, isEmpty);
      expect(restored.table, isEmpty);
      expect(restored.rowCount, 0);
      expect(restored.columns, isEmpty);
      expect(restored.duplicateGroupCount, isNull);
    });
  });

  group('ProfilingHistory', () {
    test('adds newest first and replaces a duplicate id', () {
      final first = _snapshot(
        id: 'a',
        table: 'orders',
        recordedAt: _at(1),
        rowCount: 10,
      );
      final second = _snapshot(
        id: 'b',
        table: 'orders',
        recordedAt: _at(2),
        rowCount: 20,
      );

      var history = ProfilingHistory.empty.add(first).add(second);
      expect(history.snapshots.map((item) => item.id), <String>['b', 'a']);

      history = history.add(
        _snapshot(id: 'b', table: 'orders', recordedAt: _at(3), rowCount: 25),
      );
      expect(history.snapshots.map((item) => item.id), <String>['b', 'a']);
      expect(history.snapshots.first.rowCount, 25);
    });

    test('retains at most 200 snapshots in total', () {
      var history = ProfilingHistory.empty;
      for (var index = 1; index <= 50; index++) {
        for (final table in <String>['t1', 't2', 't3', 't4', 't5']) {
          history = history.add(
            _snapshot(
              id: '$table-$index',
              table: table,
              recordedAt: _at(index),
              rowCount: index,
            ),
          );
        }
      }

      expect(history.snapshots, hasLength(ProfilingHistory.maxSnapshots));
      expect(history.snapshots.first.id, 't5-50');
      expect(history.snapshots.last.id, 't1-11');
      for (final table in history.tables) {
        expect(
          history.forTable(table).length,
          lessThanOrEqualTo(ProfilingHistory.maxSnapshotsPerTable),
        );
      }
    });

    test('retains at most 50 snapshots per table', () {
      var history = ProfilingHistory.empty.add(
        _snapshot(
          id: 'users-1',
          table: 'users',
          recordedAt: _at(0),
          rowCount: 1,
        ),
      );
      for (var index = 1; index <= 60; index++) {
        history = history.add(
          _snapshot(
            id: 'orders-$index',
            table: 'orders',
            recordedAt: _at(index),
            rowCount: index,
          ),
        );
      }

      expect(history.forTable('orders'), hasLength(50));
      expect(history.forTable('orders').first.id, 'orders-60');
      expect(history.forTable('orders').last.id, 'orders-11');
      expect(history.forTable('users'), hasLength(1));
      expect(history.snapshots, hasLength(51));
    });

    test('filters by table, lists tables newest-first, and removes tables', () {
      final history = ProfilingHistory.empty
          .add(
            _snapshot(
              id: 'orders-1',
              table: 'orders',
              recordedAt: _at(1),
              rowCount: 1,
            ),
          )
          .add(
            _snapshot(
              id: 'users-1',
              table: 'users',
              recordedAt: _at(2),
              rowCount: 2,
            ),
          )
          .add(
            _snapshot(
              id: 'orders-2',
              table: 'orders',
              recordedAt: _at(3),
              rowCount: 3,
            ),
          );

      expect(history.tables, <String>['orders', 'users']);
      expect(history.forTable('orders').map((item) => item.id), <String>[
        'orders-2',
        'orders-1',
      ]);

      final removed = history.removeTable('orders');
      expect(removed.tables, <String>['users']);
      expect(removed.forTable('orders'), isEmpty);
      expect(removed.snapshots, hasLength(1));
      expect(removed.version, history.version);
    });

    test('encodes and decodes without losing order or fields', () {
      final history = ProfilingHistory.empty
          .add(
            _snapshot(
              id: 'orders-1',
              table: 'orders',
              recordedAt: _at(1),
              rowCount: 100,
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 2.5, distinctCount: 90),
              ],
            ),
          )
          .add(
            _snapshot(
              id: 'orders-2',
              table: 'orders',
              recordedAt: _at(2),
              rowCount: 130,
              fingerprint: 'fingerprint-b',
              duplicateGroupCount: 4,
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 5),
              ],
            ),
          );

      final restored = ProfilingHistory.decode(history.encode());

      expect(restored.version, ProfilingHistory.currentVersion);
      expect(restored.snapshots, history.snapshots);
      expect(restored.forTable('orders').first.id, 'orders-2');
      expect(restored.encode(), history.encode());
    });

    test('rejects unsupported history versions', () {
      expect(
        () => ProfilingHistory.decode(
          jsonEncode(<String, Object?>{
            'history_version': 99,
            'snapshots': <Object?>[],
          }),
        ),
        throwsFormatException,
      );
      expect(() => ProfilingHistory.decode('[]'), throwsFormatException);
    });
  });

  group('computeProfilingTrend', () {
    test('compares oldest to newest inside the requested window', () {
      final history = ProfilingHistory.empty
          .add(
            _snapshot(
              id: 's1',
              table: 'orders',
              recordedAt: _at(1),
              rowCount: 100,
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 0, distinctCount: 90),
              ],
            ),
          )
          .add(
            _snapshot(
              id: 's2',
              table: 'orders',
              recordedAt: _at(2),
              rowCount: 120,
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 1, distinctCount: 100),
              ],
            ),
          )
          .add(
            _snapshot(
              id: 's3',
              table: 'orders',
              recordedAt: _at(3),
              rowCount: 110,
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 2, distinctCount: 100),
              ],
            ),
          )
          .add(
            _snapshot(
              id: 's4',
              table: 'orders',
              recordedAt: _at(4),
              rowCount: 150,
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 5, distinctCount: 140),
              ],
            ),
          );

      final full = computeProfilingTrend(history, 'orders');
      expect(full.from?.id, 's1');
      expect(full.to?.id, 's4');
      expect(full.rowCountDelta, 50);
      expect(full.comparedSnapshotCount, 4);
      expect(full.columnTrends.single.column, 'email');
      expect(full.columnTrends.single.fromNullPercent, 0);
      expect(full.columnTrends.single.toNullPercent, 5);
      expect(full.columnTrends.single.deltaPercent, 5);

      final windowed = computeProfilingTrend(
        history,
        'orders',
        maxSnapshots: 3,
      );
      expect(windowed.from?.id, 's2');
      expect(windowed.to?.id, 's4');
      expect(windowed.rowCountDelta, 30);
      expect(windowed.comparedSnapshotCount, 3);
      expect(windowed.columnTrends.single.deltaPercent, 4);
    });

    test('includes added and removed columns with unknown deltas', () {
      final history = ProfilingHistory.empty
          .add(
            _snapshot(
              id: 's1',
              table: 'orders',
              recordedAt: _at(1),
              rowCount: 10,
              columns: <ProfilingColumnSnapshot>[
                _column('legacy', nullPercent: null),
              ],
            ),
          )
          .add(
            _snapshot(
              id: 's2',
              table: 'orders',
              recordedAt: _at(2),
              rowCount: 10,
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 5),
              ],
            ),
          );

      final trend = computeProfilingTrend(history, 'orders');
      expect(trend.columnTrends.map((item) => item.column), <String>[
        'email',
        'legacy',
      ]);
      expect(trend.columnTrends.first.fromNullPercent, isNull);
      expect(trend.columnTrends.first.toNullPercent, 5);
      expect(trend.columnTrends.first.deltaPercent, isNull);
      expect(trend.columnTrends.last.deltaPercent, isNull);
    });

    test('detects schema drift from the fingerprint', () {
      final sameSchema = ProfilingHistory.empty
          .add(
            _snapshot(
              id: 's1',
              table: 'orders',
              recordedAt: _at(1),
              rowCount: 10,
            ),
          )
          .add(
            _snapshot(
              id: 's2',
              table: 'orders',
              recordedAt: _at(2),
              rowCount: 12,
            ),
          );
      expect(computeProfilingTrend(sameSchema, 'orders').schemaDrift, isFalse);

      final drifted = ProfilingHistory.empty
          .add(
            _snapshot(
              id: 's1',
              table: 'orders',
              recordedAt: _at(1),
              rowCount: 10,
            ),
          )
          .add(
            _snapshot(
              id: 's2',
              table: 'orders',
              recordedAt: _at(2),
              rowCount: 12,
              fingerprint: 'fingerprint-b',
            ),
          );
      expect(computeProfilingTrend(drifted, 'orders').schemaDrift, isTrue);

      final single = ProfilingHistory.empty.add(
        _snapshot(id: 's1', table: 'orders', recordedAt: _at(1), rowCount: 10),
      );
      final trend = computeProfilingTrend(single, 'orders');
      expect(trend.schemaDrift, isFalse);
      expect(trend.rowCountDelta, 0);
      expect(trend.comparedSnapshotCount, 1);
    });

    test('returns an empty trend for an unknown table', () {
      final trend = computeProfilingTrend(ProfilingHistory.empty, 'orders');

      expect(trend.isEmpty, isTrue);
      expect(trend.from, isNull);
      expect(trend.to, isNull);
      expect(trend.rowCountDelta, isNull);
      expect(trend.columnTrends, isEmpty);
      expect(trend.schemaDrift, isFalse);
      expect(trend.comparedSnapshotCount, 0);
      expect(profilingTrendSummary(trend), contains('no profiling snapshots'));
    });

    test('rejects a non-positive window', () {
      expect(
        () => computeProfilingTrend(
          ProfilingHistory.empty,
          'orders',
          maxSnapshots: 0,
        ),
        throwsArgumentError,
      );
    });
  });

  group('profilingTrendSummary', () {
    test('summarizes row, null percentage, and schema movement', () {
      final history = ProfilingHistory.empty
          .add(
            _snapshot(
              id: 's1',
              table: 'orders',
              recordedAt: _at(1),
              rowCount: 100,
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 1.5),
              ],
            ),
          )
          .add(
            _snapshot(
              id: 's2',
              table: 'orders',
              recordedAt: _at(2),
              rowCount: 150,
              fingerprint: 'fingerprint-b',
              columns: <ProfilingColumnSnapshot>[
                _column('email', nullPercent: 4.25),
              ],
            ),
          );

      final summary = profilingTrendSummary(
        computeProfilingTrend(history, 'orders'),
      );

      expect(
        summary,
        'orders over 2 snapshots: rows +50 (100 -> 150); '
        'email null% +2.75pp; schema drift detected.',
      );
      expect(
        profilingTrendSummary(computeProfilingTrend(history, 'orders')),
        summary,
      );
    });

    test('explains a single snapshot', () {
      final history = ProfilingHistory.empty.add(
        _snapshot(id: 's1', table: 'orders', recordedAt: _at(1), rowCount: 100),
      );

      expect(
        profilingTrendSummary(computeProfilingTrend(history, 'orders')),
        'orders: latest snapshot has 100 row(s); no trend yet.',
      );
    });
  });
}
