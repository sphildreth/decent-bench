import 'package:decent_bench/features/workspace/application/query_contract_test_runner.dart';
import 'package:decent_bench/features/workspace/domain/query_contract_tests.dart';
import 'package:decent_bench/features/workspace/domain/query_result_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('runs tests sequentially in suite order', () async {
    final calls = <String>[];
    final runner = QueryContractTestRunner(
      runQuery: (sql, params) async {
        calls.add(sql);
        return _page();
      },
    );

    final result = await runner.runSuite(
      _suite(<QueryContractTest>[
        _test('first', sql: 'SELECT 1'),
        _test('second', sql: 'SELECT 2'),
        _test('third', sql: 'SELECT 3'),
      ]),
    );

    expect(calls, <String>['SELECT 1', 'SELECT 2', 'SELECT 3']);
    expect(result.results.map((testResult) => testResult.testId), <String>[
      'first',
      'second',
      'third',
    ]);
    expect(result.passed, isTrue);
    expect(result.passedCount, 3);
    expect(result.failedCount, 0);
    expect(result.durationMs, greaterThanOrEqualTo(0));
  });

  test('reports every result and continues after assertion failures', () async {
    final runner = QueryContractTestRunner(
      runQuery: (sql, params) async {
        if (sql == 'SELECT bad') {
          return _page(
            rows: const <Map<String, Object?>>[
              <String, Object?>{'id': 99},
            ],
          );
        }
        return _page();
      },
    );

    final result = await runner.runSuite(
      _suite(<QueryContractTest>[
        _test('passing', sql: 'SELECT good'),
        _test(
          'failing',
          sql: 'SELECT bad',
          assertions: const QueryContractAssertions(
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(row: 0, column: 'id', expectedValue: 10),
            ],
          ),
        ),
        _test('passing-after-failure', sql: 'SELECT good-again'),
      ]),
    );

    expect(result.results, hasLength(3));
    expect(result.results[0].passed, isTrue);
    expect(result.results[1].passed, isFalse);
    expect(result.results[1].failures.single, contains('expected 10'));
    expect(result.results[2].passed, isTrue);
    expect(result.passed, isFalse);
    expect(result.passedCount, 2);
    expect(result.failedCount, 1);
  });

  test(
    'turns a query execution error into a failed result and continues',
    () async {
      final calls = <String>[];
      final runner = QueryContractTestRunner(
        runQuery: (sql, params) async {
          calls.add(sql);
          if (sql == 'SELECT boom') {
            throw StateError('worker exploded');
          }
          return _page();
        },
      );

      final result = await runner.runSuite(
        _suite(<QueryContractTest>[
          _test('error', sql: 'SELECT boom'),
          _test('after-error', sql: 'SELECT ok'),
        ]),
      );

      expect(calls, <String>['SELECT boom', 'SELECT ok']);
      expect(result.results, hasLength(2));
      final failed = result.results.first;
      expect(failed.passed, isFalse);
      expect(failed.rows, 0);
      expect(failed.failures.single, contains('Query execution failed'));
      expect(failed.failures.single, contains('worker exploded'));
      expect(failed.elapsedMs, greaterThanOrEqualTo(0));
      expect(result.results.last.passed, isTrue);
      expect(result.passed, isFalse);
    },
  );

  test(
    'reports progress with zero-based indexes and the suite total',
    () async {
      final progress = <String>[];
      final runner = QueryContractTestRunner(
        runQuery: (sql, params) async => _page(),
        onProgress: (index, total, testName) {
          progress.add('$index/$total/$testName');
        },
      );

      await runner.runSuite(
        _suite(<QueryContractTest>[
          _test('one', name: 'First test'),
          _test('two', name: 'Second test'),
        ]),
      );

      expect(progress, <String>['0/2/First test', '1/2/Second test']);
    },
  );

  test('forwards query parameters unchanged', () async {
    List<Object?>? receivedParams;
    final runner = QueryContractTestRunner(
      runQuery: (sql, params) async {
        receivedParams = params;
        return _page();
      },
    );

    await runner.runSuite(
      _suite(<QueryContractTest>[
        _test('params', params: const <Object?>[42, 'done', null]),
      ]),
    );

    expect(receivedParams, const <Object?>[42, 'done', null]);
  });
}

QueryContractTestSuite _suite(List<QueryContractTest> tests) {
  return QueryContractTestSuite(
    version: QueryContractTestSuite.currentVersion,
    tests: tests,
  );
}

QueryContractTest _test(
  String id, {
  String? name,
  String? sql,
  List<Object?> params = const <Object?>[],
  QueryContractAssertions assertions = const QueryContractAssertions(),
}) {
  return QueryContractTest(
    id: id,
    name: name ?? 'Test $id',
    sql: sql ?? 'SELECT $id',
    params: params,
    assertions: assertions,
  );
}

QueryResultPage _page({
  List<String> columns = const <String>['id'],
  List<Map<String, Object?>> rows = const <Map<String, Object?>>[
    <String, Object?>{'id': 10},
  ],
}) {
  return QueryResultPage(
    cursorId: null,
    columns: columns,
    rows: rows,
    done: true,
    rowsAffected: null,
    elapsed: const Duration(milliseconds: 3),
  );
}
