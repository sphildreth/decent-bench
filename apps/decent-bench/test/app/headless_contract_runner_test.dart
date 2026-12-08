import 'dart:convert';
import 'dart:io';

import 'package:decent_bench/app/headless_contract_runner.dart';
import 'package:decent_bench/features/workspace/domain/query_contract_tests.dart';
import 'package:decent_bench/features/workspace/domain/query_phase_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/fakes.dart';

void main() {
  group('parseHeadlessContractCliArguments', () {
    test('requires --database and --suite', () {
      final missingDatabase = parseHeadlessContractCliArguments(
        const <String>[],
      );
      expect(missingDatabase.options, isNull);
      expect(missingDatabase.errorMessage, contains('requires `--database'));

      final missingSuite = parseHeadlessContractCliArguments(const <String>[
        '--database',
        '/tmp/workspace.ddb',
      ]);
      expect(missingSuite.options, isNull);
      expect(missingSuite.errorMessage, contains('requires `--suite'));
    });

    test('parses both spaced and inline flag values', () {
      final spaced = parseHeadlessContractCliArguments(const <String>[
        '--database',
        '/tmp/workspace.ddb',
        '--suite',
        '/tmp/suite.json',
      ]);
      expect(spaced.errorMessage, isNull);
      expect(spaced.options!.databasePath, '/tmp/workspace.ddb');
      expect(spaced.options!.suitePath, '/tmp/suite.json');
      expect(spaced.options!.emitJson, isFalse);

      final inline = parseHeadlessContractCliArguments(const <String>[
        '--database=/tmp/workspace.ddb',
        '--suite=/tmp/suite.json',
        '--json',
      ]);
      expect(inline.errorMessage, isNull);
      expect(inline.options!.databasePath, '/tmp/workspace.ddb');
      expect(inline.options!.suitePath, '/tmp/suite.json');
      expect(inline.options!.emitJson, isTrue);
    });

    test('returns help text for --help and -h', () {
      for (final flag in const <String>['--help', '-h']) {
        final parsed = parseHeadlessContractCliArguments(<String>[flag]);
        expect(parsed.helpText, contains('dbench contract'));
        expect(parsed.helpText, contains('--database'));
        expect(parsed.options, isNull);
        expect(parsed.errorMessage, isNull);
      }
    });

    test('rejects duplicate, unknown, and valueless flags', () {
      final duplicate = parseHeadlessContractCliArguments(const <String>[
        '--database',
        '/tmp/a.ddb',
        '--database',
        '/tmp/b.ddb',
        '--suite',
        '/tmp/suite.json',
      ]);
      expect(duplicate.errorMessage, contains('can only be specified once'));

      final unknown = parseHeadlessContractCliArguments(const <String>[
        '--database',
        '/tmp/workspace.ddb',
        '--suite',
        '/tmp/suite.json',
        '--bogus',
      ]);
      expect(unknown.errorMessage, contains('Unknown contract option'));

      final valueless = parseHeadlessContractCliArguments(const <String>[
        '--database',
      ]);
      expect(valueless.errorMessage, contains('expects a value'));

      final flagAsValue = parseHeadlessContractCliArguments(const <String>[
        '--database',
        '--suite',
        '/tmp/suite.json',
      ]);
      expect(flagAsValue.errorMessage, contains('expects a value'));
    });
  });

  group('runHeadlessContractCli', () {
    late Directory tempDir;
    late String databasePath;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('headless-contract-');
      databasePath = p.join(tempDir.path, 'workspace.ddb');
      await File(databasePath).writeAsString('');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('emits one passing JSON document and exits 0', () async {
      final suitePath = await _writeSuite(tempDir, _projectsSuite());
      final stdoutLines = <String>[];
      final stderrLines = <String>[];

      final exitCode = await runHeadlessContractCli(
        HeadlessContractCliOptions(
          databasePath: databasePath,
          suitePath: suitePath,
          emitJson: true,
        ),
        stdoutWriter: stdoutLines.add,
        stderrWriter: stderrLines.add,
        gateway: FakeWorkspaceGateway(),
      );

      expect(exitCode, 0);
      expect(stderrLines, isEmpty);
      expect(stdoutLines, hasLength(1));
      final document = jsonDecode(stdoutLines.single) as Map<String, Object?>;
      expect(document['status'], 'passed');
      expect(document['passed'], isTrue);
      expect(document['total'], 1);
      expect(document['passed_count'], 1);
      expect(document['failed_count'], 0);
      final results = document['results']! as List<Object?>;
      final result = results.single as Map<String, Object?>;
      expect(result['test_id'], 'projects');
      expect(result['status'], 'passed');
      expect(result['rows'], 2);
      expect(result['failures'], isEmpty);
    });

    test('collects every page before evaluating row assertions', () async {
      final suitePath = await _writeSuite(tempDir, _projectsSuite());

      final result = await _runJson(
        databasePath: databasePath,
        suitePath: suitePath,
        gateway: FakeWorkspaceGateway(),
      );

      expect(result.exitCode, 0);
      final results = result.document!['results']! as List<Object?>;
      expect((results.single as Map<String, Object?>)['rows'], 2);
    });

    test('exits 1 when an assertion fails and reports the failure', () async {
      final suite = QueryContractTestSuite(
        version: QueryContractTestSuite.currentVersion,
        tests: <QueryContractTest>[
          QueryContractTest(
            id: 'wrong-name',
            name: 'Wrong name',
            sql: 'SELECT id, name FROM projects',
            assertions: const QueryContractAssertions(
              sampleValues: <QueryContractSampleValue>[
                QueryContractSampleValue(
                  row: 1,
                  column: 'name',
                  expectedValue: 'Not the real name',
                ),
              ],
            ),
          ),
        ],
      );
      final suitePath = await _writeSuite(tempDir, suite);

      final result = await _runJson(
        databasePath: databasePath,
        suitePath: suitePath,
        gateway: FakeWorkspaceGateway(),
      );

      expect(result.exitCode, 1);
      expect(result.document!['passed'], isFalse);
      final results = result.document!['results']! as List<Object?>;
      final testResult = results.single as Map<String, Object?>;
      expect(testResult['status'], 'failed');
      final failures = testResult['failures']! as List<Object?>;
      expect(failures.single, contains('Not the real name'));
      expect(failures.single, contains('Keep testing'));
    });

    test('turns a query error into a failed result and exits 1', () async {
      final suite = QueryContractTestSuite(
        version: QueryContractTestSuite.currentVersion,
        tests: <QueryContractTest>[
          QueryContractTest(
            id: 'broken',
            name: 'Broken query',
            sql: 'SELECT BROKEN',
          ),
        ],
      );
      final suitePath = await _writeSuite(tempDir, suite);

      final result = await _runJson(
        databasePath: databasePath,
        suitePath: suitePath,
        gateway: FakeWorkspaceGateway(),
      );

      expect(result.exitCode, 1);
      final results = result.document!['results']! as List<Object?>;
      final testResult = results.single as Map<String, Object?>;
      final failures = testResult['failures']! as List<Object?>;
      expect(failures.single, contains('Query execution failed'));
      expect(failures.single, contains('syntax error near BROKEN'));
    });

    test('prints a human-readable report without --json', () async {
      final suitePath = await _writeSuite(tempDir, _projectsSuite());
      final stdoutLines = <String>[];
      final stderrLines = <String>[];

      final exitCode = await runHeadlessContractCli(
        HeadlessContractCliOptions(
          databasePath: databasePath,
          suitePath: suitePath,
        ),
        stdoutWriter: stdoutLines.add,
        stderrWriter: stderrLines.add,
        gateway: FakeWorkspaceGateway(),
      );

      expect(exitCode, 0);
      expect(stderrLines, isEmpty);
      expect(stdoutLines.first, 'Running 1/1: Projects');
      final report = stdoutLines.join('\n');
      expect(report, contains('PASS projects: Projects'));
      expect(report, contains('1/1 contract test(s) passed'));
    });

    test('exits 2 for an invalid suite document', () async {
      final suitePath = p.join(tempDir.path, 'invalid.json');
      await File(suitePath).writeAsString('{"version":2,"tests":[]}');
      final stdoutLines = <String>[];
      final stderrLines = <String>[];

      final exitCode = await runHeadlessContractCli(
        HeadlessContractCliOptions(
          databasePath: databasePath,
          suitePath: suitePath,
          emitJson: true,
        ),
        stdoutWriter: stdoutLines.add,
        stderrWriter: stderrLines.add,
        gateway: FakeWorkspaceGateway(),
      );

      expect(exitCode, 2);
      expect(stdoutLines, isEmpty);
      expect(stderrLines.single, contains('Invalid contract suite'));
      expect(
        stderrLines.single,
        contains('Unsupported query contract suite version'),
      );
    });

    test('exits 2 when the suite file is missing', () async {
      final stdoutLines = <String>[];
      final stderrLines = <String>[];

      final exitCode = await runHeadlessContractCli(
        HeadlessContractCliOptions(
          databasePath: databasePath,
          suitePath: p.join(tempDir.path, 'missing.json'),
        ),
        stdoutWriter: stdoutLines.add,
        stderrWriter: stderrLines.add,
        gateway: FakeWorkspaceGateway(),
      );

      expect(exitCode, 2);
      expect(stderrLines.single, contains('Contract suite not found'));
    });

    test('exits 1 when the database is missing', () async {
      final suitePath = await _writeSuite(tempDir, _projectsSuite());
      final stderrLines = <String>[];

      final exitCode = await runHeadlessContractCli(
        HeadlessContractCliOptions(
          databasePath: p.join(tempDir.path, 'missing.ddb'),
          suitePath: suitePath,
        ),
        stdoutWriter: (_) {},
        stderrWriter: stderrLines.add,
        gateway: FakeWorkspaceGateway(),
      );

      expect(exitCode, 1);
      expect(stderrLines.single, contains('Database not found'));
    });

    test('exits 1 when the database cannot be opened', () async {
      final suitePath = await _writeSuite(tempDir, _projectsSuite());
      final stderrLines = <String>[];
      final gateway = FakeWorkspaceGateway()
        ..openDatabaseError = const BridgeFailure('cannot open workspace');

      final exitCode = await runHeadlessContractCli(
        HeadlessContractCliOptions(
          databasePath: databasePath,
          suitePath: suitePath,
        ),
        stdoutWriter: (_) {},
        stderrWriter: stderrLines.add,
        gateway: gateway,
      );

      expect(exitCode, 1);
      expect(stderrLines.single, contains('cannot open workspace'));
    });
  });
}

Future<String> _writeSuite(
  Directory directory,
  QueryContractTestSuite suite,
) async {
  final file = File(p.join(directory.path, 'suite.json'));
  await file.writeAsString(suite.toJsonString(pretty: true));
  return file.path;
}

Future<_JsonRun> _runJson({
  required String databasePath,
  required String suitePath,
  required FakeWorkspaceGateway gateway,
}) async {
  final stdoutLines = <String>[];
  final stderrLines = <String>[];
  final exitCode = await runHeadlessContractCli(
    HeadlessContractCliOptions(
      databasePath: databasePath,
      suitePath: suitePath,
      emitJson: true,
    ),
    stdoutWriter: stdoutLines.add,
    stderrWriter: stderrLines.add,
    gateway: gateway,
  );
  Map<String, Object?>? document;
  if (stdoutLines.isNotEmpty) {
    document = jsonDecode(stdoutLines.single) as Map<String, Object?>;
  }
  return _JsonRun(exitCode: exitCode, document: document);
}

class _JsonRun {
  const _JsonRun({required this.exitCode, required this.document});

  final int exitCode;
  final Map<String, Object?>? document;
}

QueryContractTestSuite _projectsSuite() {
  return QueryContractTestSuite(
    version: QueryContractTestSuite.currentVersion,
    tests: <QueryContractTest>[
      QueryContractTest(
        id: 'projects',
        name: 'Projects',
        sql: 'SELECT id, name FROM projects',
        assertions: const QueryContractAssertions(
          expectedColumns: <String>['id', 'name'],
          expectedColumnTypes: <String, String>{
            'id': 'INTEGER',
            'name': 'TEXT',
          },
          minRows: 2,
          maxRows: 2,
          sampleValues: <QueryContractSampleValue>[
            QueryContractSampleValue(
              row: 0,
              column: 'name',
              expectedValue: 'Phase 3',
            ),
            QueryContractSampleValue(
              row: 1,
              column: 'name',
              expectedValue: 'Keep testing',
            ),
          ],
        ),
      ),
    ],
  );
}
