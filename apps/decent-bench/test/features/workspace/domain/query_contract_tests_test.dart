import 'dart:convert';

import 'package:decent_bench/features/workspace/domain/query_contract_tests.dart';
import 'package:decent_bench/features/workspace/domain/query_result_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('QueryContractTestSuite JSON', () {
    test('round trips a versioned suite', () {
      final suite = QueryContractTestSuite(
        version: QueryContractTestSuite.currentVersion,
        tests: <QueryContractTest>[
          QueryContractTest(
            id: 'projects-by-name',
            name: 'Projects by name',
            sql: 'SELECT id, name FROM projects WHERE name = \$1',
            params: const <Object?>['Phase 3'],
            assertions: const QueryContractAssertions(
              expectedColumns: <String>['id', 'name'],
              columnMatch: QueryContractColumnMatch.contains,
              expectedColumnTypes: <String, String>{
                'id': 'INT64',
                'name': 'TEXT',
              },
              minRows: 1,
              maxRows: 2,
              sampleValues: <QueryContractSampleValue>[
                QueryContractSampleValue(
                  row: 0,
                  column: 'id',
                  expectedValue: 10,
                ),
                QueryContractSampleValue(
                  row: 0,
                  column: 'name',
                  expectedValue: 'Phase 3',
                ),
              ],
              maxElapsedMs: 500,
            ),
          ),
        ],
      );

      final encoded = suite.toJsonString();
      final decoded = QueryContractTestSuite.fromJsonString(encoded);

      expect(decoded.version, QueryContractTestSuite.currentVersion);
      expect(decoded.tests, hasLength(1));
      final test = decoded.tests.single;
      expect(test.id, 'projects-by-name');
      expect(test.name, 'Projects by name');
      expect(test.sql, 'SELECT id, name FROM projects WHERE name = \$1');
      expect(test.params, const <Object?>['Phase 3']);
      expect(test.assertions.expectedColumns, const <String>['id', 'name']);
      expect(test.assertions.columnMatch, QueryContractColumnMatch.contains);
      expect(test.assertions.expectedColumnTypes, const <String, String>{
        'id': 'INT64',
        'name': 'TEXT',
      });
      expect(test.assertions.minRows, 1);
      expect(test.assertions.maxRows, 2);
      expect(test.assertions.sampleValues, hasLength(2));
      expect(test.assertions.sampleValues.first.row, 0);
      expect(test.assertions.sampleValues.first.column, 'id');
      expect(test.assertions.sampleValues.first.expectedValue, 10);
      expect(test.assertions.sampleValues.first.tolerance, isNull);
      expect(test.assertions.maxElapsedMs, 500);

      final json = jsonDecode(encoded) as Map<String, Object?>;
      expect(json['version'], QueryContractTestSuite.currentVersion);
    });

    test('decodes defaults when optional assertion fields are omitted', () {
      final suite = QueryContractTestSuite.fromJsonString(
        '{"version":1,"tests":[{"id":"smoke","sql":"SELECT 1"}]}',
      );

      final test = suite.tests.single;
      expect(test.name, 'smoke');
      expect(test.params, isEmpty);
      expect(test.assertions.isEmpty, isTrue);
      expect(test.assertions.columnMatch, QueryContractColumnMatch.exact);
      expect(test.assertions.minRows, isNull);
      expect(test.assertions.maxRows, isNull);
      expect(test.assertions.maxElapsedMs, isNull);
    });

    test('round trips an explicit null sample value', () {
      final suite = QueryContractTestSuite(
        version: QueryContractTestSuite.currentVersion,
        tests: <QueryContractTest>[
          QueryContractTest(
            id: 'nullable',
            name: 'Nullable sample',
            sql: 'SELECT NULL AS value',
            assertions: const QueryContractAssertions(
              sampleValues: <QueryContractSampleValue>[
                QueryContractSampleValue(
                  row: 0,
                  column: 'value',
                  expectedValue: null,
                ),
              ],
            ),
          ),
        ],
      );

      final decoded = QueryContractTestSuite.fromJsonString(
        suite.toJsonString(),
      );
      expect(
        decoded.tests.single.assertions.sampleValues.single.expectedValue,
        isNull,
      );
    });

    test('rejects an unsupported suite version', () {
      expect(
        () => QueryContractTestSuite.fromJsonString('{"version":2,"tests":[]}'),
        _throwsFormatMessage(contains('Unsupported query contract suite')),
      );
    });

    test('rejects a missing version', () {
      expect(
        () => QueryContractTestSuite.fromJsonString('{"tests":[]}'),
        _throwsFormatMessage(contains('missing `version`')),
      );
    });

    test('rejects invalid JSON and non-object documents', () {
      expect(
        () => QueryContractTestSuite.fromJsonString('{'),
        _throwsFormatMessage(contains('not valid JSON')),
      );
      expect(
        () => QueryContractTestSuite.fromJsonString('[]'),
        _throwsFormatMessage(contains('must be a JSON object')),
      );
    });

    test('rejects malformed tests fields', () {
      expect(
        () => QueryContractTestSuite.fromJsonString('{"version":1,"tests":{}}'),
        _throwsFormatMessage(contains('`tests` must be a JSON array')),
      );
      expect(
        () => QueryContractTestSuite.fromJsonString('{"version":1,"tests":[]}'),
        _throwsFormatMessage(contains('at least one test')),
      );
      expect(
        () => QueryContractTestSuite.fromJsonString(
          '{"version":1,"tests":["nope"]}',
        ),
        _throwsFormatMessage(contains('tests[0] must be a JSON object')),
      );
    });

    test('rejects duplicate test ids', () {
      expect(
        () => QueryContractTestSuite.fromJsonString(
          '{"version":1,"tests":['
          '{"id":"same","sql":"SELECT 1"},'
          '{"id":"same","sql":"SELECT 2"}'
          ']}',
        ),
        _throwsFormatMessage(contains('duplicates "same"')),
      );
    });

    test('rejects unknown assertion keys', () {
      expect(
        () => QueryContractTestSuite.fromJsonString(
          '{"version":1,"tests":[{"id":"t","sql":"SELECT 1",'
          '"assertions":{"min_row":1}}]}',
        ),
        _throwsFormatMessage(contains('unknown key `min_row`')),
      );
    });

    test('rejects an invalid column match mode', () {
      expect(
        () => QueryContractTestSuite.fromJsonString(
          '{"version":1,"tests":[{"id":"t","sql":"SELECT 1",'
          '"assertions":{"column_match":"fuzzy"}}]}',
        ),
        _throwsFormatMessage(contains('must be "exact" or "contains"')),
      );
    });

    test('rejects contradictory row bounds', () {
      expect(
        () => QueryContractTestSuite.fromJsonString(
          '{"version":1,"tests":[{"id":"t","sql":"SELECT 1",'
          '"assertions":{"min_rows":2,"max_rows":1}}]}',
        ),
        _throwsFormatMessage(contains('min_rows must be <= max_rows')),
      );
    });

    test('rejects malformed sample values', () {
      expect(
        () => QueryContractTestSuite.fromJsonString(
          '{"version":1,"tests":[{"id":"t","sql":"SELECT 1",'
          '"assertions":{"samples":[{"row":0,"column":"value"}]}}]}',
        ),
        _throwsFormatMessage(contains('missing `expected_value`')),
      );
      expect(
        () => QueryContractTestSuite.fromJsonString(
          '{"version":1,"tests":[{"id":"t","sql":"SELECT 1",'
          '"assertions":{"samples":[{"row":0,"column":"value",'
          '"expected_value":1,"tolerance":-1}]}}]}',
        ),
        _throwsFormatMessage(contains('tolerance must be a finite number')),
      );
      expect(
        () => QueryContractTestSuite.fromJsonString(
          '{"version":1,"tests":[{"id":"t","sql":"SELECT 1",'
          '"assertions":{"samples":[{"row":0,"column":"value",'
          '"expected_value":"text","tolerance":1}]}}]}',
        ),
        _throwsFormatMessage(contains('requires a numeric expected_value')),
      );
    });

    test('programmatic validation reports every problem', () {
      final suite = QueryContractTestSuite(
        version: 99,
        tests: const <QueryContractTest>[
          QueryContractTest(
            id: '',
            name: '',
            sql: '',
            assertions: QueryContractAssertions(
              expectedColumns: <String>['id', 'id'],
              minRows: 5,
              maxRows: 1,
            ),
          ),
        ],
      );

      final errors = suite.validate();
      expect(errors, contains(contains('Unsupported query contract suite')));
      expect(errors, contains(contains('id must not be empty')));
      expect(errors, contains(contains('name must not be empty')));
      expect(errors, contains(contains('sql must not be empty')));
      expect(errors, contains(contains('duplicates "id"')));
      expect(errors, contains(contains('min_rows must be <= max_rows')));
    });
  });

  group('evaluateQueryContractTest', () {
    test('passes when every assertion matches', () {
      final result = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumns: <String>['id', 'name', 'score'],
            expectedColumnTypes: <String, String>{
              'id': 'INTEGER',
              'name': 'TEXT',
              'score': 'REAL',
            },
            minRows: 2,
            maxRows: 2,
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(row: 0, column: 'id', expectedValue: 10),
              QueryContractSampleValue(
                row: 1,
                column: 'name',
                expectedValue: 'Keep testing',
              ),
              QueryContractSampleValue(
                row: 0,
                column: 'score',
                expectedValue: 1.0,
                tolerance: 0.1,
              ),
            ],
            maxElapsedMs: 25,
          ),
        ),
        page: _projectsPage(),
        elapsed: const Duration(milliseconds: 12),
      );

      expect(result.passed, isTrue);
      expect(result.failures, isEmpty);
      expect(result.rows, 2);
      expect(result.elapsedMs, 12);
      expect(result.toJson(), containsPair('status', 'passed'));
      expect(result.toJson(), containsPair('rows', 2));
      expect(result.toJson(), containsPair('elapsed_ms', 12));
    });

    test('fails exact column mismatches and reports actual columns', () {
      final result = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumns: <String>['id', 'name'],
          ),
        ),
        page: _page(columns: const <String>['id', 'title']),
        elapsed: Duration.zero,
      );

      expect(result.passed, isFalse);
      expect(result.failures.single, contains('Expected column 2'));
      expect(result.failures.single, contains('"title"'));
    });

    test('supports contains column matching in any order', () {
      final passResult = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumns: <String>['name', 'id'],
            columnMatch: QueryContractColumnMatch.contains,
          ),
        ),
        page: _projectsPage(),
        elapsed: Duration.zero,
      );
      expect(passResult.passed, isTrue);

      final failResult = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumns: <String>['name', 'missing'],
            columnMatch: QueryContractColumnMatch.contains,
          ),
        ),
        page: _projectsPage(),
        elapsed: Duration.zero,
      );
      expect(failResult.passed, isFalse);
      expect(failResult.failures.single, contains('"missing"'));
    });

    test('enforces min and max row bounds', () {
      final tooFew = evaluateQueryContractTest(
        test: _test(assertions: const QueryContractAssertions(minRows: 3)),
        page: _projectsPage(),
        elapsed: Duration.zero,
      );
      expect(tooFew.passed, isFalse);
      expect(tooFew.failures.single, contains('at least 3 row(s)'));

      final tooMany = evaluateQueryContractTest(
        test: _test(assertions: const QueryContractAssertions(maxRows: 1)),
        page: _projectsPage(),
        elapsed: Duration.zero,
      );
      expect(tooMany.passed, isFalse);
      expect(tooMany.failures.single, contains('at most 1 row(s)'));
    });

    test('normalizes numeric tolerance and type aliases', () {
      final withinTolerance = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumnTypes: <String, String>{'score': 'DOUBLE'},
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(
                row: 0,
                column: 'score',
                expectedValue: 1.0,
                tolerance: 0.1,
              ),
            ],
          ),
        ),
        page: _projectsPage(),
        elapsed: Duration.zero,
      );
      expect(withinTolerance.passed, isTrue);

      final outsideTolerance = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(
                row: 0,
                column: 'score',
                expectedValue: 1.0,
                tolerance: 0.01,
              ),
            ],
          ),
        ),
        page: _projectsPage(),
        elapsed: Duration.zero,
      );
      expect(outsideTolerance.passed, isFalse);
      expect(outsideTolerance.failures.single, contains('tolerance 0.01'));
    });

    test('handles null values in sample assertions', () {
      final page = _page(
        columns: const <String>['id', 'note'],
        rows: const <Map<String, Object?>>[
          <String, Object?>{'id': 1, 'note': null},
          <String, Object?>{'id': 2, 'note': 'present'},
        ],
      );

      final equalsNull = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(
                row: 0,
                column: 'note',
                expectedValue: null,
              ),
            ],
          ),
        ),
        page: page,
        elapsed: Duration.zero,
      );
      expect(equalsNull.passed, isTrue);

      final unexpectedNull = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(
                row: 1,
                column: 'note',
                expectedValue: null,
              ),
            ],
          ),
        ),
        page: page,
        elapsed: Duration.zero,
      );
      expect(unexpectedNull.passed, isFalse);
      expect(unexpectedNull.failures.single, contains('but got "present"'));
    });

    test('reports missing columns, missing row values, and row overruns', () {
      final page = _page(
        columns: const <String>['id', 'name'],
        rows: const <Map<String, Object?>>[
          <String, Object?>{'id': 1},
        ],
      );

      final missingColumn = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(
                row: 0,
                column: 'missing',
                expectedValue: 1,
              ),
            ],
          ),
        ),
        page: page,
        elapsed: Duration.zero,
      );
      expect(missingColumn.failures.single, contains('column is missing'));

      final missingValue = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(
                row: 0,
                column: 'name',
                expectedValue: 'x',
              ),
            ],
          ),
        ),
        page: page,
        elapsed: Duration.zero,
      );
      expect(missingValue.failures.single, contains('does not contain'));

      final rowOverrun = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(row: 5, column: 'id', expectedValue: 1),
            ],
          ),
        ),
        page: page,
        elapsed: Duration.zero,
      );
      expect(rowOverrun.failures.single, contains('out of range'));
    });

    test('prefers supplied column types over inferred value types', () {
      final page = _page(
        columns: const <String>['id'],
        rows: const <Map<String, Object?>>[
          <String, Object?>{'id': '10'},
        ],
      );

      final declaredNumeric = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumnTypes: <String, String>{'id': 'INT64'},
          ),
        ),
        page: page,
        elapsed: Duration.zero,
        columnTypes: const <String, String>{'id': 'INT64'},
      );
      expect(declaredNumeric.passed, isTrue);

      final declaredText = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumnTypes: <String, String>{'id': 'TEXT'},
          ),
        ),
        page: page,
        elapsed: Duration.zero,
        columnTypes: const <String, String>{'id': 'INT64'},
      );
      expect(declaredText.passed, isFalse);
      expect(declaredText.failures.single, contains('"INT64"'));
    });

    test('fails an incomplete result page', () {
      final result = evaluateQueryContractTest(
        test: _test(),
        page: _page(done: false),
        elapsed: Duration.zero,
      );

      expect(result.passed, isFalse);
      expect(result.failures.single, contains('incomplete'));
    });

    test('enforces the max elapsed budget', () {
      final withinBudget = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(maxElapsedMs: 10),
        ),
        page: _projectsPage(),
        elapsed: const Duration(milliseconds: 10),
      );
      expect(withinBudget.passed, isTrue);

      final overBudget = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(maxElapsedMs: 10),
        ),
        page: _projectsPage(),
        elapsed: const Duration(milliseconds: 11),
      );
      expect(overBudget.passed, isFalse);
      expect(overBudget.failures.single, contains('within 10 ms'));
    });

    test('never throws for malformed or mismatched assertions', () {
      final result = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumns: <String>['id', 'id'],
            minRows: 99,
            maxRows: 0,
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(
                row: -1,
                column: '',
                expectedValue: <String, Object?>{'nested': 1},
                tolerance: 1,
              ),
            ],
          ),
        ),
        page: _projectsPage(),
        elapsed: const Duration(milliseconds: -1),
      );

      expect(result.passed, isFalse);
      expect(result.failures, isNotEmpty);
    });

    test('meets the large-page evaluation performance baseline', () {
      final rows = List<Map<String, Object?>>.generate(10000, (index) {
        return <String, Object?>{
          'id': index,
          'name': 'name $index',
          'score': index / 7,
        };
      });
      final page = QueryResultPage(
        cursorId: null,
        columns: const <String>['id', 'name', 'score'],
        rows: rows,
        done: true,
        rowsAffected: null,
        elapsed: const Duration(milliseconds: 250),
      );

      final stopwatch = Stopwatch()..start();
      final result = evaluateQueryContractTest(
        test: _test(
          assertions: const QueryContractAssertions(
            expectedColumns: <String>['id', 'name', 'score'],
            expectedColumnTypes: <String, String>{
              'id': 'INTEGER',
              'name': 'TEXT',
              'score': 'REAL',
            },
            minRows: 10000,
            maxRows: 10000,
            sampleValues: <QueryContractSampleValue>[
              QueryContractSampleValue(
                row: 9999,
                column: 'id',
                expectedValue: 9999,
              ),
            ],
            maxElapsedMs: 60000,
          ),
        ),
        page: page,
        elapsed: const Duration(milliseconds: 250),
      );
      stopwatch.stop();

      expect(result.passed, isTrue);
      expect(result.rows, 10000);
      expect(stopwatch.elapsedMilliseconds, lessThan(2000));
    });
  });
}

Matcher _throwsFormatMessage(Matcher messageMatcher) {
  return throwsA(
    isA<FormatException>().having(
      (error) => error.message,
      'message',
      messageMatcher,
    ),
  );
}

QueryContractTest _test({
  QueryContractAssertions assertions = const QueryContractAssertions(),
}) {
  return QueryContractTest(
    id: 'test-1',
    name: 'Test one',
    sql: 'SELECT id, name, score FROM projects',
    assertions: assertions,
  );
}

QueryResultPage _projectsPage() {
  return _page(
    columns: const <String>['id', 'name', 'score'],
    rows: const <Map<String, Object?>>[
      <String, Object?>{'id': 10, 'name': 'Phase 3', 'score': 1.05},
      <String, Object?>{'id': 11, 'name': 'Keep testing', 'score': 2.0},
    ],
  );
}

QueryResultPage _page({
  List<String> columns = const <String>['id', 'name'],
  List<Map<String, Object?>> rows = const <Map<String, Object?>>[
    <String, Object?>{'id': 10, 'name': 'Phase 3'},
  ],
  bool done = true,
}) {
  return QueryResultPage(
    cursorId: null,
    columns: columns,
    rows: rows,
    done: done,
    rowsAffected: null,
    elapsed: const Duration(milliseconds: 5),
  );
}
