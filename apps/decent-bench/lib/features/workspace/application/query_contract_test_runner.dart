import '../domain/query_contract_tests.dart';
import '../domain/query_result_models.dart';

/// Executes one contract test query and returns its result page.
typedef QueryContractQueryRunner = Future<QueryResultPage> Function(
  String sql,
  List<Object?> params,
);

/// Reports the test about to run. [index] is zero-based and [total] is the
/// number of tests in the suite.
typedef QueryContractProgressCallback = void Function(
  int index,
  int total,
  String testName,
);

/// Runs [QueryContractTestSuite]s sequentially through a query callback.
///
/// A failing test never stops the suite: assertion failures are reported in
/// the result and query errors are converted into failed results, so every
/// test in the suite produces exactly one [QueryContractTestResult].
class QueryContractTestRunner {
  factory QueryContractTestRunner({
    required QueryContractQueryRunner runQuery,
    QueryContractProgressCallback? onProgress,
  }) {
    return QueryContractTestRunner._(runQuery, onProgress);
  }

  QueryContractTestRunner._(this._runQuery, this._onProgress);

  final QueryContractQueryRunner _runQuery;
  final QueryContractProgressCallback? _onProgress;

  Future<QueryContractSuiteResult> runSuite(
    QueryContractTestSuite suite,
  ) async {
    final suiteStopwatch = Stopwatch()..start();
    final results = <QueryContractTestResult>[];
    final total = suite.tests.length;

    for (var index = 0; index < total; index++) {
      final test = suite.tests[index];
      _onProgress?.call(index, total, test.name);
      final testStopwatch = Stopwatch()..start();
      try {
        final page = await _runQuery(
          test.sql,
          List<Object?>.unmodifiable(test.params),
        );
        testStopwatch.stop();
        results.add(
          evaluateQueryContractTest(
            test: test,
            page: page,
            elapsed: testStopwatch.elapsed,
          ),
        );
      } catch (error) {
        testStopwatch.stop();
        results.add(
          QueryContractTestResult.failure(
            testId: test.id,
            testName: test.name,
            failure: 'Query execution failed: ${_describeError(error)}',
            elapsedMs: testStopwatch.elapsedMilliseconds,
          ),
        );
      }
    }

    suiteStopwatch.stop();
    return QueryContractSuiteResult(
      results: results,
      durationMs: suiteStopwatch.elapsedMilliseconds,
    );
  }
}

String _describeError(Object error) {
  final message = error.toString();
  if (message.startsWith('Bad state: ')) {
    return message.substring('Bad state: '.length);
  }
  if (message.startsWith('Exception: ')) {
    return message.substring('Exception: '.length);
  }
  return message;
}
