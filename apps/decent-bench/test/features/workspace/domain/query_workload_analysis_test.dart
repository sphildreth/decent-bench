import 'package:decent_bench/features/workspace/domain/query_phase_models.dart';
import 'package:decent_bench/features/workspace/domain/query_tab_models.dart';
import 'package:decent_bench/features/workspace/domain/query_workload_analysis.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalization', () {
    test('groups case, whitespace, comments, and trailing semicolons', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry("SELECT * FROM tasks WHERE status = 'open';", at: base),
          _entry(
            "select   *\nfrom tasks where status = 'open'",
            at: base.add(const Duration(minutes: 1)),
          ),
          _entry(
            "SELECT * FROM tasks WHERE status = 'open' -- latest",
            at: base.add(const Duration(minutes: 2)),
          ),
        ],
        schemaTables: const <String>{'tasks'},
      );

      expect(analysis.mostFrequent, hasLength(1));
      final stat = analysis.mostFrequent.single;
      expect(stat.runCount, 3);
      expect(stat.normalizedSql, "SELECT * FROM tasks WHERE status = 'open'");
      expect(stat.totalElapsed, const Duration(milliseconds: 30));
    });

    test('keeps different literals in separate groups', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry("SELECT * FROM tasks WHERE status = 'open'", at: base),
          _entry(
            "SELECT * FROM tasks WHERE status = 'closed'",
            at: base.add(const Duration(minutes: 1)),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base.add(const Duration(minutes: 2)),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 2',
            at: base.add(const Duration(minutes: 3)),
          ),
        ],
        schemaTables: const <String>{'tasks'},
      );

      expect(analysis.mostFrequent, hasLength(4));
      expect(
        analysis.mostFrequent.map((stat) => stat.runCount),
        everyElement(1),
      );
      expect(
        analysis.mostFrequent.map((stat) => stat.normalizedSql),
        containsAll(<String>[
          "SELECT * FROM tasks WHERE status = 'open'",
          "SELECT * FROM tasks WHERE status = 'closed'",
          'SELECT * FROM tasks WHERE id = 1',
          'SELECT * FROM tasks WHERE id = 2',
        ]),
      );
    });

    test(
      'normalizeWorkloadSql preserves literals, identifiers, and quotes',
      () {
        expect(
          normalizeWorkloadSql('''  select  "Mixed Case"."Odd Name"
          from [My Table] where "Mixed Case"."Odd Name" = 'Keep Me' ;  '''),
          'SELECT "Mixed Case"."Odd Name" FROM [My Table] '
          "WHERE \"Mixed Case\".\"Odd Name\" = 'Keep Me'",
        );
      },
    );
  });

  group('statistics', () {
    test('aggregates outcomes, elapsed values, and latest SQL', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base,
            elapsed: const Duration(milliseconds: 10),
          ),
          _entry(
            'select * from tasks where id = 1',
            at: base.add(const Duration(minutes: 1)),
            elapsed: const Duration(milliseconds: 30),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base.add(const Duration(minutes: 2)),
            elapsed: const Duration(milliseconds: 40),
            outcome: QueryHistoryOutcome.failed,
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base.add(const Duration(minutes: 3)),
            elapsed: const Duration(milliseconds: 60),
            outcome: QueryHistoryOutcome.cancelled,
          ),
        ],
        schemaTables: const <String>{'tasks'},
      );

      final stat = analysis.mostFrequent.single;
      expect(stat.runCount, 4);
      expect(stat.successCount, 2);
      expect(stat.failureCount, 1);
      expect(stat.totalElapsed, const Duration(milliseconds: 140));
      expect(stat.averageElapsed, const Duration(milliseconds: 35));
      expect(stat.maxElapsed, const Duration(milliseconds: 60));
      expect(stat.lastRanAt, base.add(const Duration(minutes: 3)));
      expect(stat.sql, 'SELECT * FROM tasks WHERE id = 1');
      expect(stat.tables, const <String>['tasks']);
      expect(analysis.failing.single.failureCount, 1);
    });

    test('most frequent returns top ten ordered by run count', () {
      final entries = <QueryHistoryEntry>[];
      var at = DateTime.utc(2026, 1, 1, 12);
      for (var statement = 0; statement < 12; statement++) {
        for (var run = 0; run <= statement; run++) {
          entries.add(
            _entry('SELECT * FROM tasks WHERE id = $statement', at: at),
          );
          at = at.add(const Duration(seconds: 1));
        }
      }

      final analysis = analyzeQueryWorkload(
        entries: entries,
        schemaTables: const <String>{'tasks'},
      );

      expect(analysis.mostFrequent, hasLength(10));
      expect(analysis.mostFrequent.map((stat) => stat.runCount).toList(), <int>[
        12,
        11,
        10,
        9,
        8,
        7,
        6,
        5,
        4,
        3,
      ]);
      expect(
        analysis.mostFrequent.first.normalizedSql,
        'SELECT * FROM tasks WHERE id = 11',
      );
    });

    test('slowest orders by average elapsed time', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base,
            elapsed: const Duration(milliseconds: 10),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base.add(const Duration(minutes: 1)),
            elapsed: const Duration(milliseconds: 10),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base.add(const Duration(minutes: 2)),
            elapsed: const Duration(milliseconds: 10),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 2',
            at: base.add(const Duration(minutes: 3)),
            elapsed: const Duration(milliseconds: 100),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 3',
            at: base.add(const Duration(minutes: 4)),
            elapsed: const Duration(milliseconds: 60),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 3',
            at: base.add(const Duration(minutes: 5)),
            elapsed: const Duration(milliseconds: 60),
          ),
        ],
        schemaTables: const <String>{'tasks'},
      );

      expect(analysis.slowest, hasLength(3));
      expect(
        analysis.slowest.map((stat) => stat.averageElapsed).toList(),
        const <Duration>[
          Duration(milliseconds: 100),
          Duration(milliseconds: 60),
          Duration(milliseconds: 10),
        ],
      );
    });

    test('failing excludes clean statements and orders by failures', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base,
            outcome: QueryHistoryOutcome.failed,
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base.add(const Duration(minutes: 1)),
            outcome: QueryHistoryOutcome.failed,
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 2',
            at: base.add(const Duration(minutes: 2)),
            elapsed: const Duration(seconds: 5),
            outcome: QueryHistoryOutcome.failed,
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 3',
            at: base.add(const Duration(minutes: 3)),
            outcome: QueryHistoryOutcome.completed,
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 4',
            at: base.add(const Duration(minutes: 4)),
            outcome: QueryHistoryOutcome.cancelled,
          ),
        ],
        schemaTables: const <String>{'tasks'},
      );

      expect(analysis.failing, hasLength(2));
      expect(analysis.failing.first.normalizedSql, contains('id = 1'));
      expect(analysis.failing.first.failureCount, 2);
      expect(analysis.failing.last.normalizedSql, contains('id = 2'));
      expect(
        analysis.failing.map((stat) => stat.normalizedSql),
        isNot(contains(contains('id = 3'))),
      );
      expect(
        analysis.failing.map((stat) => stat.normalizedSql),
        isNot(contains(contains('id = 4'))),
      );
    });
  });

  group('tables', () {
    test('unused tables exclude only completed query references', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry("SELECT * FROM tasks WHERE status = 'open'", at: base),
          _entry(
            'SELECT * FROM users',
            at: base.add(const Duration(minutes: 1)),
          ),
          _entry(
            'SELECT * FROM logs WHERE id = 1',
            at: base.add(const Duration(minutes: 2)),
            outcome: QueryHistoryOutcome.failed,
          ),
        ],
        schemaTables: const <String>{'tasks', 'users', 'logs'},
      );

      expect(analysis.unusedTables, const <String>['logs']);
    });

    test('unused table matching ignores table name case', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry('SELECT * FROM tasks', at: base),
          _entry(
            'SELECT * FROM users',
            at: base.add(const Duration(minutes: 1)),
          ),
        ],
        schemaTables: const <String>{'Tasks', 'Missing'},
      );

      expect(analysis.unusedTables, const <String>['Missing']);
    });

    test('empty history reports supplied tables as unused with a warning', () {
      final analysis = analyzeQueryWorkload(
        entries: const <QueryHistoryEntry>[],
        schemaTables: const <String>{'users', 'tasks'},
      );

      expect(analysis.analyzedCount, 0);
      expect(analysis.windowStart, isNull);
      expect(analysis.windowEnd, isNull);
      expect(analysis.mostFrequent, isEmpty);
      expect(analysis.slowest, isEmpty);
      expect(analysis.failing, isEmpty);
      expect(analysis.indexHints, isEmpty);
      expect(analysis.elapsedTrend, isEmpty);
      expect(analysis.unusedTables, const <String>['tasks', 'users']);
      expect(analysis.warnings, contains(contains('No query history entries')));
      expect(analysis.warnings, contains(contains('reported as unused')));
    });

    test('empty schema yields no unused table claims', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[_entry('SELECT * FROM tasks', at: base)],
        schemaTables: const <String>{},
      );

      expect(analysis.unusedTables, isEmpty);
      expect(analysis.indexHints, isEmpty);
      expect(
        analysis.warnings,
        contains(contains('No schema tables were supplied')),
      );
    });
  });

  group('index hints', () {
    test('suggests equality columns for filters and joins', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      const sql =
          'SELECT * FROM tasks t JOIN users u ON t.user_id = u.id '
          "WHERE t.status = 'open'";
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry(sql, at: base),
          _entry(sql, at: base.add(const Duration(minutes: 1))),
        ],
        schemaTables: const <String>{'tasks', 'users'},
      );

      expect(analysis.indexHints, hasLength(3));
      expect(_hintOccurrences(analysis, 'tasks', 'status'), 2);
      expect(_hintOccurrences(analysis, 'tasks', 'user_id'), 2);
      expect(_hintOccurrences(analysis, 'users', 'id'), 2);
      final statusHint = _hint(analysis, 'tasks', 'status');
      expect(statusHint.reason, contains('advisory'));
      expect(statusHint.columns, const <String>['status']);
      expect(analysis.warnings, contains(contains('advisory only')));
    });

    test('attributes unqualified equality columns for a single table', () {
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry(
            "SELECT * FROM tasks WHERE status = 'open'",
            at: DateTime.utc(2026, 1, 1, 12),
          ),
        ],
        schemaTables: const <String>{'tasks'},
      );

      expect(_hintOccurrences(analysis, 'tasks', 'status'), 1);
    });

    test('does not guess unqualified columns when several tables join', () {
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry(
            'SELECT * FROM tasks t JOIN users u ON t.id = u.id '
            "WHERE status = 'open'",
            at: DateTime.utc(2026, 1, 1, 12),
          ),
        ],
        schemaTables: const <String>{'tasks', 'users'},
      );

      expect(
        analysis.indexHints.any((hint) => hint.columns.contains('status')),
        isFalse,
      );
      expect(_hintOccurrences(analysis, 'tasks', 'id'), 1);
      expect(_hintOccurrences(analysis, 'users', 'id'), 1);
    });

    test('ignores SET assignments and select expressions', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry("UPDATE tasks SET status = 'done' WHERE id = 1", at: base),
          _entry(
            'SELECT (status = 1) AS flag FROM tasks',
            at: base.add(const Duration(minutes: 1)),
          ),
        ],
        schemaTables: const <String>{'tasks'},
      );

      expect(_hintOccurrences(analysis, 'tasks', 'status'), 0);
      expect(_hintOccurrences(analysis, 'tasks', 'id'), 1);
    });
  });

  group('bounded window', () {
    test('uses only the newest maxEntries runs', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final entries = <QueryHistoryEntry>[
        for (var index = 0; index < 600; index++)
          _entry(
            'SELECT * FROM tasks WHERE id = $index',
            at: base.add(Duration(minutes: index)),
            elapsed: Duration(milliseconds: index),
          ),
      ];

      final analysis = analyzeQueryWorkload(
        entries: entries,
        schemaTables: const <String>{'tasks'},
        maxEntries: 100,
      );

      expect(analysis.analyzedCount, 100);
      expect(analysis.windowStart, base.add(const Duration(minutes: 500)));
      expect(analysis.windowEnd, base.add(const Duration(minutes: 599)));
      expect(analysis.warnings, contains(contains('last 100 of 600 entries')));
    });

    test('ignores entries after now and handles a zero cap', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final entries = <QueryHistoryEntry>[
        for (var index = 0; index < 200; index++)
          _entry(
            'SELECT * FROM tasks WHERE id = $index',
            at: base.add(Duration(minutes: index)),
          ),
      ];

      final upToNow = analyzeQueryWorkload(
        entries: entries,
        schemaTables: const <String>{'tasks'},
        now: base.add(const Duration(minutes: 100)),
        maxEntries: 500,
      );
      expect(upToNow.analyzedCount, 101);
      expect(upToNow.windowEnd, base.add(const Duration(minutes: 100)));
      expect(upToNow.warnings, contains(contains('after now')));

      final zeroCap = analyzeQueryWorkload(
        entries: entries,
        schemaTables: const <String>{'tasks'},
        maxEntries: 0,
      );
      expect(zeroCap.analyzedCount, 0);
      expect(zeroCap.mostFrequent, isEmpty);
      expect(zeroCap.windowStart, isNull);
    });
  });

  group('elapsed trend', () {
    test('buckets runs chronologically and averages elapsed time', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final analysis = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry(
            'SELECT * FROM tasks WHERE id = 0',
            at: base,
            elapsed: const Duration(milliseconds: 10),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base.add(const Duration(minutes: 10)),
            elapsed: const Duration(milliseconds: 20),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 2',
            at: base.add(const Duration(minutes: 20)),
            elapsed: const Duration(milliseconds: 30),
          ),
          _entry(
            'SELECT * FROM tasks WHERE id = 3',
            at: base.add(const Duration(minutes: 30)),
            elapsed: const Duration(milliseconds: 40),
          ),
        ],
        schemaTables: const <String>{'tasks'},
        maxBuckets: 2,
      );

      expect(analysis.elapsedTrend, hasLength(2));
      expect(analysis.elapsedTrend.first.start, base);
      expect(analysis.elapsedTrend.first.count, 2);
      expect(
        analysis.elapsedTrend.first.averageElapsed,
        const Duration(milliseconds: 15),
      );
      expect(
        analysis.elapsedTrend.last.start,
        base.add(const Duration(minutes: 15)),
      );
      expect(analysis.elapsedTrend.last.count, 2);
      expect(
        analysis.elapsedTrend.last.averageElapsed,
        const Duration(milliseconds: 35),
      );
      expect(
        analysis.elapsedTrend.fold<int>(0, (sum, bucket) => sum + bucket.count),
        4,
      );
      expect(
        analysis.elapsedTrend.first.start.isBefore(
          analysis.elapsedTrend.last.start,
        ),
        isTrue,
      );
    });

    test('respects maxBuckets and handles a single run', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final many = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          for (var index = 0; index < 4; index++)
            _entry(
              'SELECT * FROM tasks WHERE id = $index',
              at: base.add(Duration(minutes: index * 10)),
              elapsed: Duration(milliseconds: 10 + (index * 10)),
            ),
        ],
        schemaTables: const <String>{'tasks'},
        maxBuckets: 12,
      );
      expect(many.elapsedTrend, hasLength(4));
      expect(
        many.elapsedTrend.map((bucket) => bucket.averageElapsed).toList(),
        const <Duration>[
          Duration(milliseconds: 10),
          Duration(milliseconds: 20),
          Duration(milliseconds: 30),
          Duration(milliseconds: 40),
        ],
      );

      final single = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry(
            'SELECT * FROM tasks WHERE id = 1',
            at: base,
            elapsed: const Duration(milliseconds: 12),
          ),
        ],
        schemaTables: const <String>{'tasks'},
      );
      expect(single.elapsedTrend, hasLength(1));
      expect(single.elapsedTrend.single.count, 1);
      expect(
        single.elapsedTrend.single.averageElapsed,
        const Duration(milliseconds: 12),
      );

      final clamped = analyzeQueryWorkload(
        entries: <QueryHistoryEntry>[
          _entry('SELECT * FROM tasks WHERE id = 1', at: base),
          _entry(
            'SELECT * FROM tasks WHERE id = 2',
            at: base.add(const Duration(minutes: 1)),
            elapsed: const Duration(milliseconds: 20),
          ),
        ],
        schemaTables: const <String>{'tasks'},
        maxBuckets: 0,
      );
      expect(clamped.elapsedTrend, hasLength(1));
      expect(clamped.elapsedTrend.single.count, 2);
    });
  });

  group('robustness', () {
    test('does not throw on malformed SQL', () {
      final base = DateTime.utc(2026, 1, 1, 12);
      final sqls = <String>[
        "SELECT * FROM tasks WHERE name = 'unterminated",
        'SELECT * FROM',
        ')))(((',
        '/* unclosed comment',
        ';;;',
        '',
        'SELECT * FROM "tasks WHERE id = 1',
        '\u0000weird',
      ];

      late QueryWorkloadAnalysis analysis;
      expect(() {
        analysis = analyzeQueryWorkload(
          entries: <QueryHistoryEntry>[
            for (var index = 0; index < sqls.length; index++)
              _entry(sqls[index], at: base.add(Duration(minutes: index))),
          ],
          schemaTables: const <String>{'tasks'},
        );
      }, returnsNormally);

      expect(analysis.analyzedCount, sqls.length);
      expect(analysis.mostFrequent, isNotEmpty);
      expect(analysis.warnings, contains(contains('with empty SQL')));
      for (final sql in sqls) {
        expect(() => normalizeWorkloadSql(sql), returnsNormally);
      }
    });
  });
}

QueryHistoryEntry _entry(
  String sql, {
  required DateTime at,
  Duration elapsed = const Duration(milliseconds: 10),
  QueryHistoryOutcome outcome = QueryHistoryOutcome.completed,
}) {
  return QueryHistoryEntry(
    sql: sql,
    parameterJson: '',
    ranAt: at,
    outcome: outcome,
    elapsed: elapsed,
    rowsLoaded: null,
    rowsAffected: null,
    errorMessage: outcome == QueryHistoryOutcome.failed ? 'boom' : null,
  );
}

WorkloadIndexHint _hint(
  QueryWorkloadAnalysis analysis,
  String table,
  String column,
) {
  return analysis.indexHints.firstWhere(
    (hint) => hint.table == table && hint.columns.contains(column),
  );
}

int _hintOccurrences(
  QueryWorkloadAnalysis analysis,
  String table,
  String column,
) {
  final matching = analysis.indexHints.where(
    (hint) => hint.table == table && hint.columns.contains(column),
  );
  return matching.isEmpty ? 0 : matching.first.occurrences;
}
