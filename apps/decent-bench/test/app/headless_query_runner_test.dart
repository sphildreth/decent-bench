import 'dart:convert';
import 'dart:io';

import 'package:decent_bench/app/headless_query_runner.dart';
import 'package:decent_bench/app/startup_launch_options.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../support/fakes.dart';

void main() {
  late Directory tempDir;
  late String databasePath;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('headless-query-test-');
    databasePath = p.join(tempDir.path, 'workspace.ddb');
    await File(databasePath).writeAsString('');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('streams CSV rows to stdout', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final gateway = FakeWorkspaceGateway();

    final exitCode = await runHeadlessQueryCli(
      HeadlessQueryCliOptions(
        databasePath: databasePath,
        sql: 'SELECT * FROM projects',
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
      gateway: gateway,
    );

    expect(exitCode, 0);
    expect(stdoutLines.first, 'id,name');
    expect(stdoutLines.length, 3);
    expect(stdoutLines.join('\n'), contains('Phase 3'));
    expect(stdoutLines.join('\n'), contains('Keep testing'));
    expect(stderrLines.single, contains('"row_count":2'));
    expect(gateway.lastRunQuerySql, 'SELECT * FROM projects');
  });

  test('streams NDJSON rows to stdout', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final exitCode = await runHeadlessQueryCli(
      HeadlessQueryCliOptions(
        databasePath: databasePath,
        sql: 'SELECT * FROM projects',
        format: 'ndjson',
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
      gateway: FakeWorkspaceGateway(),
    );

    expect(exitCode, 0);
    expect(stdoutLines, hasLength(2));
    final first = jsonDecode(stdoutLines.first) as Map<String, Object?>;
    expect(first['id'], 10);
    expect(first['name'], 'Phase 3');
  });

  test('honors --limit and reports truncation', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final exitCode = await runHeadlessQueryCli(
      HeadlessQueryCliOptions(
        databasePath: databasePath,
        sql: 'SELECT * FROM projects',
        limit: 1,
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
      gateway: FakeWorkspaceGateway(),
    );

    expect(exitCode, 0);
    expect(stdoutLines, hasLength(2));
    expect(stderrLines.single, contains('"truncated":true'));
    expect(stderrLines.single, contains('"row_count":1'));
  });

  test('reads parameters from a JSON file', () async {
    final stdoutLines = <String>[];
    final gateway = FakeWorkspaceGateway();
    final paramsPath = p.join(tempDir.path, 'params.json');
    await File(paramsPath).writeAsString('[42, "done"]');

    final exitCode = await runHeadlessQueryCli(
      HeadlessQueryCliOptions(
        databasePath: databasePath,
        sql: 'SELECT * FROM projects WHERE id = \$1',
        paramsFilePath: paramsPath,
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: (_) {},
      gateway: gateway,
    );

    expect(exitCode, 0);
    expect(gateway.lastRunQueryParams, <Object?>[42, 'done']);
  });

  test('fails with exit code 2 for an invalid params file', () async {
    final stderrLines = <String>[];
    final paramsPath = p.join(tempDir.path, 'params.json');
    await File(paramsPath).writeAsString('{"not":"an array"}');

    final exitCode = await runHeadlessQueryCli(
      HeadlessQueryCliOptions(
        databasePath: databasePath,
        sql: 'SELECT 1',
        paramsFilePath: paramsPath,
      ),
      stdoutWriter: (_) {},
      stderrWriter: stderrLines.add,
      gateway: FakeWorkspaceGateway(),
    );

    expect(exitCode, 2);
    expect(stderrLines.single, contains('must contain a JSON array'));
  });

  test('writes a file export through the shared export gateway', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final gateway = FakeWorkspaceGateway();
    final outputPath = p.join(tempDir.path, 'projects.csv');

    final exitCode = await runHeadlessQueryCli(
      HeadlessQueryCliOptions(
        databasePath: databasePath,
        sql: 'SELECT * FROM projects',
        outputPath: outputPath,
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
      gateway: gateway,
    );

    expect(exitCode, 0);
    expect(gateway.lastExportPath, outputPath);
    final report = jsonDecode(stdoutLines.single) as Map<String, Object?>;
    expect(report['row_count'], 2);
    expect(report['output_path'], outputPath);
    expect(report['status'], 'completed');
  });

  test('returns exit code 1 when the database is missing', () async {
    final stderrLines = <String>[];
    final exitCode = await runHeadlessQueryCli(
      HeadlessQueryCliOptions(
        databasePath: p.join(tempDir.path, 'missing.ddb'),
        sql: 'SELECT 1',
      ),
      stdoutWriter: (_) {},
      stderrWriter: stderrLines.add,
      gateway: FakeWorkspaceGateway(),
    );
    expect(exitCode, 1);
    expect(stderrLines.single, contains('Database not found'));
  });

  test('returns exit code 2 when the SQL file is missing', () async {
    final stderrLines = <String>[];
    final exitCode = await runHeadlessQueryCli(
      HeadlessQueryCliOptions(
        databasePath: databasePath,
        sql: '',
        sqlFilePath: p.join(tempDir.path, 'missing.sql'),
      ),
      stdoutWriter: (_) {},
      stderrWriter: stderrLines.add,
      gateway: FakeWorkspaceGateway(),
    );
    expect(exitCode, 2);
    expect(stderrLines.single, contains('SQL file not found'));
  });
}
