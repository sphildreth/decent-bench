import 'dart:convert';

import 'native_type_models.dart';
import 'query_result_models.dart';

/// Current version of the on-disk query contract test suite document.
///
/// Bump this when the JSON schema changes in a way that is not backward
/// compatible; [QueryContractTestSuite.fromJson] rejects any other version.
const int kQueryContractTestSuiteVersion = 1;

const Set<String> _suiteKeys = <String>{'version', 'tests'};
const Set<String> _testKeys = <String>{
  'id',
  'name',
  'sql',
  'params',
  'assertions',
};
const Set<String> _assertionKeys = <String>{
  'columns',
  'column_match',
  'column_types',
  'min_rows',
  'max_rows',
  'samples',
  'max_elapsed_ms',
};
const Set<String> _sampleKeys = <String>{
  'row',
  'column',
  'expected_value',
  'tolerance',
};

/// How the expected column list is compared with the actual result columns.
enum QueryContractColumnMatch {
  /// The result must have exactly the expected columns in the expected order.
  exact,

  /// Every expected column must be present, in any order. Extra columns are
  /// allowed.
  contains;

  static QueryContractColumnMatch? fromWireName(String value) {
    return switch (value.trim().toLowerCase()) {
      'exact' => QueryContractColumnMatch.exact,
      'contains' => QueryContractColumnMatch.contains,
      _ => null,
    };
  }

  String get wireName => name;
}

/// One expected cell value in a contract test result.
///
/// [row] is a zero-based index into the rows of the evaluated result page.
class QueryContractSampleValue {
  const QueryContractSampleValue({
    required this.row,
    required this.column,
    required this.expectedValue,
    this.tolerance,
  });

  final int row;
  final String column;
  final Object? expectedValue;

  /// Absolute numeric tolerance used when [expectedValue] is a number.
  final double? tolerance;

  factory QueryContractSampleValue.fromJson(
    Map<String, Object?> map, {
    String path = 'sample',
  }) {
    _rejectUnknownKeys(map, _sampleKeys, path);
    final row = _requireInt(map['row'], '$path.row');
    final column = _requireNonEmptyString(map['column'], '$path.column');
    if (!map.containsKey('expected_value')) {
      throw FormatException(
        '$path is missing `expected_value`. Use an explicit null to expect '
        'a NULL cell.',
      );
    }
    final toleranceRaw = map['tolerance'];
    double? tolerance;
    if (toleranceRaw != null) {
      if (toleranceRaw is! num) {
        throw FormatException('$path.tolerance must be a number.');
      }
      tolerance = toleranceRaw.toDouble();
    }
    final sample = QueryContractSampleValue(
      row: row,
      column: column,
      expectedValue: map['expected_value'],
      tolerance: tolerance,
    );
    final errors = sample.validationErrors(path: path);
    if (errors.isNotEmpty) {
      throw FormatException(errors.join('\n'));
    }
    return sample;
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'row': row,
      'column': column,
      'expected_value': expectedValue,
      if (tolerance != null) 'tolerance': tolerance,
    };
  }

  List<String> validationErrors({String path = 'sample'}) {
    final errors = <String>[];
    if (row < 0) {
      errors.add('$path.row must be >= 0.');
    }
    if (column.trim().isEmpty) {
      errors.add('$path.column must not be empty.');
    }
    if (tolerance != null) {
      if (tolerance!.isNaN || tolerance!.isInfinite || tolerance! < 0) {
        errors.add('$path.tolerance must be a finite number >= 0.');
      }
      if (expectedValue is! num) {
        errors.add('$path.tolerance requires a numeric expected_value.');
      }
    }
    return errors;
  }
}

/// Assertions evaluated against a single query result page.
///
/// Every assertion is optional. A test with no assertions still verifies that
/// the query executes and returns a complete result page.
class QueryContractAssertions {
  const QueryContractAssertions({
    this.expectedColumns = const <String>[],
    this.columnMatch = QueryContractColumnMatch.exact,
    this.expectedColumnTypes = const <String, String>{},
    this.minRows,
    this.maxRows,
    this.sampleValues = const <QueryContractSampleValue>[],
    this.maxElapsedMs,
  });

  /// Expected column names. When empty, column names are not checked.
  final List<String> expectedColumns;

  /// Whether [expectedColumns] must match exactly or merely be contained.
  final QueryContractColumnMatch columnMatch;

  /// Expected type name by column. The engine type is compared when the caller
  /// supplies type metadata to [evaluateQueryContractTest]; otherwise the type
  /// is inferred from the first non-null cell value.
  final Map<String, String> expectedColumnTypes;

  final int? minRows;
  final int? maxRows;
  final List<QueryContractSampleValue> sampleValues;
  final int? maxElapsedMs;

  bool get isEmpty {
    return expectedColumns.isEmpty &&
        expectedColumnTypes.isEmpty &&
        minRows == null &&
        maxRows == null &&
        sampleValues.isEmpty &&
        maxElapsedMs == null;
  }

  factory QueryContractAssertions.fromJson(
    Map<String, Object?> map, {
    String path = 'assertions',
  }) {
    _rejectUnknownKeys(map, _assertionKeys, path);

    final expectedColumns = <String>[];
    final columnsRaw = map['columns'];
    if (columnsRaw != null) {
      if (columnsRaw is! List) {
        throw FormatException('$path.columns must be a JSON array.');
      }
      for (var index = 0; index < columnsRaw.length; index++) {
        expectedColumns.add(
          _requireNonEmptyString(columnsRaw[index], '$path.columns[$index]'),
        );
      }
    }

    var columnMatch = QueryContractColumnMatch.exact;
    final columnMatchRaw = map['column_match'];
    if (columnMatchRaw != null) {
      if (columnMatchRaw is! String) {
        throw FormatException('$path.column_match must be a string.');
      }
      final parsed = QueryContractColumnMatch.fromWireName(columnMatchRaw);
      if (parsed == null) {
        throw FormatException(
          '$path.column_match must be "exact" or "contains", got '
          '`$columnMatchRaw`.',
        );
      }
      columnMatch = parsed;
    }

    final expectedColumnTypes = <String, String>{};
    final typesRaw = map['column_types'];
    if (typesRaw != null) {
      if (typesRaw is! Map) {
        throw FormatException('$path.column_types must be a JSON object.');
      }
      for (final entry in typesRaw.entries) {
        final key = entry.key;
        if (key is! String) {
          throw FormatException('$path.column_types keys must be strings.');
        }
        final column = _requireNonEmptyString(key, '$path.column_types key');
        expectedColumnTypes[column] = _requireNonEmptyString(
          entry.value,
          '$path.column_types["$column"]',
        );
      }
    }

    final sampleValues = <QueryContractSampleValue>[];
    final samplesRaw = map['samples'];
    if (samplesRaw != null) {
      if (samplesRaw is! List) {
        throw FormatException('$path.samples must be a JSON array.');
      }
      for (var index = 0; index < samplesRaw.length; index++) {
        final item = samplesRaw[index];
        if (item is! Map) {
          throw FormatException('$path.samples[$index] must be a JSON object.');
        }
        sampleValues.add(
          QueryContractSampleValue.fromJson(
            _stringKeyedMap(item, '$path.samples[$index]'),
            path: '$path.samples[$index]',
          ),
        );
      }
    }

    final assertions = QueryContractAssertions(
      expectedColumns: expectedColumns,
      columnMatch: columnMatch,
      expectedColumnTypes: expectedColumnTypes,
      minRows: map.containsKey('min_rows')
          ? _requireInt(map['min_rows'], '$path.min_rows')
          : null,
      maxRows: map.containsKey('max_rows')
          ? _requireInt(map['max_rows'], '$path.max_rows')
          : null,
      sampleValues: sampleValues,
      maxElapsedMs: map.containsKey('max_elapsed_ms')
          ? _requireInt(map['max_elapsed_ms'], '$path.max_elapsed_ms')
          : null,
    );
    final errors = assertions.validationErrors(path: path);
    if (errors.isNotEmpty) {
      throw FormatException(errors.join('\n'));
    }
    return assertions;
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      if (expectedColumns.isNotEmpty) 'columns': expectedColumns,
      'column_match': columnMatch.wireName,
      if (expectedColumnTypes.isNotEmpty) 'column_types': expectedColumnTypes,
      if (minRows != null) 'min_rows': minRows,
      if (maxRows != null) 'max_rows': maxRows,
      if (sampleValues.isNotEmpty)
        'samples': <Map<String, Object?>>[
          for (final sample in sampleValues) sample.toJson(),
        ],
      if (maxElapsedMs != null) 'max_elapsed_ms': maxElapsedMs,
    };
  }

  List<String> validationErrors({String path = 'assertions'}) {
    final errors = <String>[];
    final seenColumns = <String>{};
    for (var index = 0; index < expectedColumns.length; index++) {
      final column = expectedColumns[index];
      if (column.trim().isEmpty) {
        errors.add('$path.columns[$index] must not be empty.');
        continue;
      }
      if (!seenColumns.add(column)) {
        errors.add('$path.columns[$index] duplicates "$column".');
      }
    }

    if (minRows != null && minRows! < 0) {
      errors.add('$path.min_rows must be >= 0.');
    }
    if (maxRows != null && maxRows! < 0) {
      errors.add('$path.max_rows must be >= 0.');
    }
    if (minRows != null && maxRows != null && minRows! > maxRows!) {
      errors.add('$path.min_rows must be <= max_rows.');
    }

    for (final entry in expectedColumnTypes.entries) {
      if (entry.key.trim().isEmpty) {
        errors.add('$path.column_types must not contain an empty column name.');
      }
      if (entry.value.trim().isEmpty) {
        errors.add('$path.column_types["${entry.key}"] must not be empty.');
      }
      if (expectedColumns.isNotEmpty && !expectedColumns.contains(entry.key)) {
        errors.add(
          '$path.column_types["${entry.key}"] is not one of the expected '
          'columns.',
        );
      }
    }

    for (var index = 0; index < sampleValues.length; index++) {
      errors.addAll(
        sampleValues[index].validationErrors(path: '$path.samples[$index]'),
      );
    }

    if (maxElapsedMs != null && maxElapsedMs! < 0) {
      errors.add('$path.max_elapsed_ms must be >= 0.');
    }
    return errors;
  }
}

/// One SQL query plus the assertions that define its expected result shape.
class QueryContractTest {
  const QueryContractTest({
    required this.id,
    required this.name,
    required this.sql,
    this.params = const <Object?>[],
    this.assertions = const QueryContractAssertions(),
  });

  /// Stable, unique identifier used in result documents.
  final String id;
  final String name;
  final String sql;
  final List<Object?> params;
  final QueryContractAssertions assertions;

  factory QueryContractTest.fromJson(
    Map<String, Object?> map, {
    String path = 'test',
  }) {
    _rejectUnknownKeys(map, _testKeys, path);
    final id = _requireNonEmptyString(map['id'], '$path.id');
    final name = map['name'] == null
        ? id
        : _requireNonEmptyString(map['name'], '$path.name');
    final sql = _requireNonEmptyString(map['sql'], '$path.sql');

    final params = <Object?>[];
    final paramsRaw = map['params'];
    if (paramsRaw != null) {
      if (paramsRaw is! List) {
        throw FormatException('$path.params must be a JSON array.');
      }
      params.addAll(paramsRaw.cast<Object?>());
    }

    final assertionsRaw = map['assertions'];
    QueryContractAssertions assertions;
    if (assertionsRaw == null) {
      assertions = const QueryContractAssertions();
    } else if (assertionsRaw is Map) {
      assertions = QueryContractAssertions.fromJson(
        _stringKeyedMap(assertionsRaw, '$path.assertions'),
        path: '$path.assertions',
      );
    } else {
      throw FormatException('$path.assertions must be a JSON object.');
    }

    final test = QueryContractTest(
      id: id,
      name: name,
      sql: sql,
      params: params,
      assertions: assertions,
    );
    final errors = test.validationErrors(path: path);
    if (errors.isNotEmpty) {
      throw FormatException(errors.join('\n'));
    }
    return test;
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'sql': sql,
      if (params.isNotEmpty) 'params': params,
      if (!assertions.isEmpty) 'assertions': assertions.toJson(),
    };
  }

  List<String> validationErrors({String path = 'test'}) {
    final errors = <String>[];
    if (id.trim().isEmpty) {
      errors.add('$path.id must not be empty.');
    }
    if (name.trim().isEmpty) {
      errors.add('$path.name must not be empty.');
    }
    if (sql.trim().isEmpty) {
      errors.add('$path.sql must not be empty.');
    }
    errors.addAll(assertions.validationErrors(path: '$path.assertions'));
    return errors;
  }
}

/// A versioned collection of [QueryContractTest]s.
class QueryContractTestSuite {
  QueryContractTestSuite({
    this.version = currentVersion,
    required List<QueryContractTest> tests,
  }) : tests = List<QueryContractTest>.unmodifiable(tests);

  static const int currentVersion = kQueryContractTestSuiteVersion;

  final int version;
  final List<QueryContractTest> tests;

  factory QueryContractTestSuite.fromJsonString(String source) {
    final decoded = _decodeJson(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'Query contract suite must be a JSON object.',
      );
    }
    return QueryContractTestSuite.fromJson(decoded);
  }

  factory QueryContractTestSuite.fromJson(Map<String, Object?> map) {
    _rejectUnknownKeys(map, _suiteKeys, 'Query contract suite');
    final versionRaw = map['version'];
    if (versionRaw == null) {
      throw const FormatException('Query contract suite is missing `version`.');
    }
    final version = _requireInt(versionRaw, '`version`');
    if (version != kQueryContractTestSuiteVersion) {
      throw FormatException(
        'Unsupported query contract suite version: $version '
        '(supported: $kQueryContractTestSuiteVersion).',
      );
    }

    final testsRaw = map['tests'];
    if (testsRaw == null) {
      throw const FormatException('Query contract suite is missing `tests`.');
    }
    if (testsRaw is! List) {
      throw const FormatException('`tests` must be a JSON array.');
    }

    final tests = <QueryContractTest>[];
    for (var index = 0; index < testsRaw.length; index++) {
      final item = testsRaw[index];
      if (item is! Map) {
        throw FormatException('tests[$index] must be a JSON object.');
      }
      tests.add(
        QueryContractTest.fromJson(
          _stringKeyedMap(item, 'tests[$index]'),
          path: 'tests[$index]',
        ),
      );
    }

    final suite = QueryContractTestSuite(version: version, tests: tests);
    final errors = suite.validate();
    if (errors.isNotEmpty) {
      throw FormatException(errors.join('\n'));
    }
    return suite;
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'version': version,
      'tests': <Map<String, Object?>>[for (final test in tests) test.toJson()],
    };
  }

  String toJsonString({bool pretty = false}) {
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(toJson())
        : jsonEncode(toJson());
  }

  /// Returns every validation problem in this suite, or an empty list when it
  /// is well formed. [fromJson] converts a non-empty result into a
  /// [FormatException].
  List<String> validate() {
    final errors = <String>[];
    if (version != kQueryContractTestSuiteVersion) {
      errors.add(
        'Unsupported query contract suite version: $version '
        '(supported: $kQueryContractTestSuiteVersion).',
      );
    }
    if (tests.isEmpty) {
      errors.add('`tests` must contain at least one test.');
    }
    final seenIds = <String>{};
    for (var index = 0; index < tests.length; index++) {
      final test = tests[index];
      final path = 'tests[$index]';
      if (test.id.trim().isEmpty) {
        errors.add('$path.id must not be empty.');
      } else if (!seenIds.add(test.id)) {
        errors.add('$path.id duplicates "${test.id}".');
      }
      errors.addAll(test.validationErrors(path: path));
    }
    return errors;
  }
}

/// Outcome of one [QueryContractTest], including the machine-readable record
/// emitted by `dbench contract --json`.
class QueryContractTestResult {
  QueryContractTestResult({
    required this.testId,
    required this.testName,
    required this.passed,
    required List<String> failures,
    required this.rows,
    required this.elapsedMs,
  }) : failures = List<String>.unmodifiable(failures);

  factory QueryContractTestResult.failure({
    required String testId,
    required String testName,
    required String failure,
    int rows = 0,
    int elapsedMs = 0,
  }) {
    return QueryContractTestResult(
      testId: testId,
      testName: testName,
      passed: false,
      failures: <String>[failure],
      rows: rows,
      elapsedMs: elapsedMs,
    );
  }

  final String testId;
  final String testName;
  final bool passed;
  final List<String> failures;
  final int rows;
  final int elapsedMs;

  Map<String, Object?> get machineReadable {
    return <String, Object?>{
      'test_id': testId,
      'test_name': testName,
      'status': passed ? 'passed' : 'failed',
      'passed': passed,
      'failures': failures,
      'rows': rows,
      'elapsed_ms': elapsedMs,
    };
  }

  Map<String, Object?> toJson() => machineReadable;
}

/// Outcome of a whole suite run.
class QueryContractSuiteResult {
  QueryContractSuiteResult({
    required List<QueryContractTestResult> results,
    required this.durationMs,
  }) : results = List<QueryContractTestResult>.unmodifiable(results);

  final List<QueryContractTestResult> results;
  final int durationMs;

  bool get passed => results.every((result) => result.passed);

  int get passedCount => results.where((result) => result.passed).length;

  int get failedCount => results.length - passedCount;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'schema_version': 1,
      'status': passed ? 'passed' : 'failed',
      'passed': passed,
      'duration_ms': durationMs,
      'total': results.length,
      'passed_count': passedCount,
      'failed_count': failedCount,
      'results': <Map<String, Object?>>[
        for (final result in results) result.toJson(),
      ],
    };
  }

  String toJsonString({bool pretty = false}) {
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(toJson())
        : jsonEncode(toJson());
  }
}

/// Evaluates [test] against [page] without throwing on assertion mismatches.
///
/// Every failed assertion is appended to [QueryContractTestResult.failures].
/// [elapsed] is the measured wall-clock execution time for the query.
///
/// Type assertions use [columnTypes] when supplied (for example from a query
/// contract or schema metadata). When it is omitted the evaluator infers the
/// type from the first non-null cell in the column, which is a best-effort
/// check; pass type metadata for exact engine-type assertions.
QueryContractTestResult evaluateQueryContractTest({
  required QueryContractTest test,
  required QueryResultPage page,
  required Duration elapsed,
  Map<String, String>? columnTypes,
}) {
  final failures = <String>[];
  final assertions = test.assertions;
  try {
    if (!page.done) {
      failures.add(
        'Query result is incomplete (`done` is false); contract assertions '
        'require a complete result page.',
      );
    }
    _checkColumns(assertions, page, failures);
    _checkTypes(assertions, page, columnTypes, failures);
    _checkRows(assertions, page, failures);
    _checkSampleValues(assertions, page, failures);
    _checkElapsed(assertions, elapsed, failures);
  } catch (error) {
    failures.add('Contract assertion evaluation failed: $error');
  }
  return QueryContractTestResult(
    testId: test.id,
    testName: test.name,
    passed: failures.isEmpty,
    failures: failures,
    rows: page.rows.length,
    elapsedMs: elapsed.inMilliseconds,
  );
}

void _checkColumns(
  QueryContractAssertions assertions,
  QueryResultPage page,
  List<String> failures,
) {
  final expected = assertions.expectedColumns;
  if (expected.isEmpty) {
    return;
  }
  final actual = page.columns;
  if (assertions.columnMatch == QueryContractColumnMatch.exact) {
    if (actual.length != expected.length) {
      failures.add(
        'Expected ${expected.length} column(s) [${expected.join(', ')}] but '
        'got ${actual.length} [${actual.join(', ')}].',
      );
      return;
    }
    for (var index = 0; index < expected.length; index++) {
      if (actual[index] != expected[index]) {
        failures.add(
          'Expected column ${index + 1} to be "${expected[index]}" but got '
          '"${actual[index]}".',
        );
      }
    }
    return;
  }
  for (final column in expected) {
    if (!actual.contains(column)) {
      failures.add(
        'Expected result to contain column "$column"; actual columns: '
        '[${actual.join(', ')}].',
      );
    }
  }
}

void _checkTypes(
  QueryContractAssertions assertions,
  QueryResultPage page,
  Map<String, String>? columnTypes,
  List<String> failures,
) {
  for (final entry in assertions.expectedColumnTypes.entries) {
    final column = entry.key;
    if (!page.columns.contains(column)) {
      failures.add(
        'Cannot check the type of column "$column": the column is missing '
        'from the result.',
      );
      continue;
    }
    final actualType = _columnTypeName(column, page, columnTypes);
    if (actualType == null) {
      failures.add(
        'Cannot determine the type of column "$column": the result has no '
        'rows and no type metadata was provided.',
      );
      continue;
    }
    if (!_typeNamesMatch(entry.value, actualType)) {
      failures.add(
        'Expected column "$column" to have type "${entry.value}" but got '
        '"$actualType".',
      );
    }
  }
}

void _checkRows(
  QueryContractAssertions assertions,
  QueryResultPage page,
  List<String> failures,
) {
  final minRows = assertions.minRows;
  if (minRows != null && page.rows.length < minRows) {
    failures.add(
      'Expected at least $minRows row(s) but got ${page.rows.length}.',
    );
  }
  final maxRows = assertions.maxRows;
  if (maxRows != null && page.rows.length > maxRows) {
    failures.add(
      'Expected at most $maxRows row(s) but got ${page.rows.length}.',
    );
  }
}

void _checkSampleValues(
  QueryContractAssertions assertions,
  QueryResultPage page,
  List<String> failures,
) {
  for (var index = 0; index < assertions.sampleValues.length; index++) {
    final sample = assertions.sampleValues[index];
    final label =
        'Sample ${index + 1} (row ${sample.row}, column "${sample.column}")';
    if (!page.columns.contains(sample.column)) {
      failures.add(
        '$label: column is missing from the result; actual columns: '
        '[${page.columns.join(', ')}].',
      );
      continue;
    }
    if (sample.row < 0 || sample.row >= page.rows.length) {
      failures.add(
        '$label: row index is out of range for ${page.rows.length} row(s).',
      );
      continue;
    }
    final row = page.rows[sample.row];
    if (!row.containsKey(sample.column)) {
      failures.add('$label: row does not contain a value for the column.');
      continue;
    }
    final actualValue = row[sample.column];
    if (!_valuesEqual(sample.expectedValue, actualValue, sample.tolerance)) {
      final toleranceText = sample.tolerance == null
          ? ''
          : ' (tolerance ${sample.tolerance})';
      failures.add(
        '$label: expected ${_describeValue(sample.expectedValue)}'
        '$toleranceText but got ${_describeValue(actualValue)}.',
      );
    }
  }
}

void _checkElapsed(
  QueryContractAssertions assertions,
  Duration elapsed,
  List<String> failures,
) {
  final maxElapsedMs = assertions.maxElapsedMs;
  if (maxElapsedMs == null) {
    return;
  }
  if (elapsed.inMicroseconds >
      maxElapsedMs * Duration.microsecondsPerMillisecond) {
    final elapsedMs =
        elapsed.inMicroseconds / Duration.microsecondsPerMillisecond;
    failures.add(
      'Expected query to finish within $maxElapsedMs ms but took '
      '${elapsedMs.toStringAsFixed(3)} ms.',
    );
  }
}

bool _valuesEqual(Object? expected, Object? actual, double? tolerance) {
  if (expected == null || actual == null) {
    return expected == actual;
  }
  if (expected is num && actual is num) {
    if (tolerance != null) {
      return (expected - actual).abs() <= tolerance;
    }
    return expected == actual;
  }
  if (expected is String && actual is DateTime) {
    final parsed = DateTime.tryParse(expected);
    if (parsed != null) {
      return parsed.isAtSameMomentAs(actual);
    }
    return expected == actual.toIso8601String();
  }
  if (expected is DateTime && actual is String) {
    final parsed = DateTime.tryParse(actual);
    if (parsed != null) {
      return expected.isAtSameMomentAs(parsed);
    }
    return expected.toIso8601String() == actual;
  }
  if (expected is List && actual is List) {
    if (expected.length != actual.length) {
      return false;
    }
    for (var index = 0; index < expected.length; index++) {
      if (!_valuesEqual(expected[index], actual[index], tolerance)) {
        return false;
      }
    }
    return true;
  }
  if (expected is Map && actual is Map) {
    if (expected.length != actual.length) {
      return false;
    }
    for (final entry in expected.entries) {
      if (!actual.containsKey(entry.key)) {
        return false;
      }
      if (!_valuesEqual(entry.value, actual[entry.key], tolerance)) {
        return false;
      }
    }
    return true;
  }
  return expected == actual;
}

String? _columnTypeName(
  String column,
  QueryResultPage page,
  Map<String, String>? columnTypes,
) {
  final provided = columnTypes?[column];
  if (provided != null && provided.trim().isNotEmpty) {
    return provided;
  }
  for (final row in page.rows) {
    final value = row[column];
    if (value != null) {
      return _typeNameForValue(value);
    }
  }
  if (page.rows.isEmpty) {
    return null;
  }
  return 'NULL';
}

String _typeNameForValue(Object value) {
  if (value is bool) {
    return 'BOOLEAN';
  }
  if (value is int) {
    return 'INTEGER';
  }
  if (value is double) {
    return 'REAL';
  }
  if (value is num) {
    return 'NUMERIC';
  }
  if (value is String) {
    return 'TEXT';
  }
  if (value is DateTime) {
    return 'DATETIME';
  }
  if (value is List<int>) {
    return 'BLOB';
  }
  if (value is Duration) {
    return 'DURATION';
  }
  if (value is NativeEnumCellValue) {
    return 'ENUM';
  }
  if (value is NativeIntervalCellValue) {
    return 'INTERVAL';
  }
  return value.runtimeType.toString();
}

bool _typeNamesMatch(String expected, String actual) {
  final expectedCanonical = _canonicalTypeName(expected);
  if (expectedCanonical == 'ANY' || expectedCanonical == 'UNKNOWN') {
    return true;
  }
  return expectedCanonical == _canonicalTypeName(actual);
}

String _canonicalTypeName(String raw) {
  final base = baseTypeName(raw);
  if (base.isEmpty) {
    return 'UNKNOWN';
  }
  return switch (base) {
    'INT' ||
    'INTEGER' ||
    'INT2' ||
    'INT4' ||
    'INT8' ||
    'INT16' ||
    'INT32' ||
    'INT64' ||
    'BIGINT' ||
    'SMALLINT' ||
    'TINYINT' ||
    'SERIAL' ||
    'BIGSERIAL' => 'INTEGER',
    'REAL' ||
    'DOUBLE' ||
    'FLOAT' ||
    'FLOAT4' ||
    'FLOAT8' ||
    'FLOAT64' => 'REAL',
    'DECIMAL' || 'NUMERIC' => 'DECIMAL',
    'TEXT' ||
    'VARCHAR' ||
    'CHAR' ||
    'CHARACTER' ||
    'STRING' ||
    'CLOB' => 'TEXT',
    'BOOL' || 'BOOLEAN' => 'BOOLEAN',
    'BLOB' || 'BYTES' || 'BINARY' || 'VARBINARY' => 'BLOB',
    'DATETIME' || 'TIMESTAMP' || 'TIMESTAMPTZ' => 'DATETIME',
    'DATE' => 'DATE',
    'TIME' || 'TIMETZ' => 'TIME',
    'INTERVAL' => 'INTERVAL',
    'ENUM' => 'ENUM',
    'UUID' => 'UUID',
    'JSON' || 'JSONB' => 'JSON',
    'DURATION' => 'DURATION',
    'NULL' => 'NULL',
    _ => base,
  };
}

String _describeValue(Object? value) {
  if (value == null) {
    return 'NULL';
  }
  if (value is String) {
    return '"$value"';
  }
  if (value is DateTime) {
    return value.toIso8601String();
  }
  if (value is List<int>) {
    return '<${value.length} bytes>';
  }
  return '$value';
}

Object? _decodeJson(String source) {
  try {
    return jsonDecode(source);
  } on FormatException catch (error) {
    throw FormatException(
      'Query contract suite is not valid JSON: ${error.message}',
    );
  }
}

void _rejectUnknownKeys(
  Map<String, Object?> map,
  Set<String> allowed,
  String path,
) {
  for (final key in map.keys) {
    if (!allowed.contains(key)) {
      throw FormatException('$path has unknown key `$key`.');
    }
  }
}

Map<String, Object?> _stringKeyedMap(Map<dynamic, dynamic> map, String path) {
  final result = <String, Object?>{};
  for (final entry in map.entries) {
    final key = entry.key;
    if (key is! String) {
      throw FormatException('$path must use string keys.');
    }
    result[key] = entry.value;
  }
  return result;
}

String _requireNonEmptyString(Object? value, String path) {
  if (value is! String) {
    throw FormatException('$path must be a string.');
  }
  if (value.trim().isEmpty) {
    throw FormatException('$path must not be empty.');
  }
  return value;
}

int _requireInt(Object? value, String path) {
  if (value is! int) {
    throw FormatException('$path must be an integer.');
  }
  return value;
}
