import 'dart:convert';
import 'dart:io';

import 'package:decent_bench/app/headless_import_runner.dart';
import 'package:decent_bench/app/startup_launch_options.dart';
import 'package:decent_bench/features/workspace/infrastructure/decentdb_native_release_asset.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory tempDir;

  setUpAll(() async {
    // Only attempt a network download when explicitly requested via env var.
    // In offline or local developer environments the native library is expected
    // to be pre-installed (e.g. via the CI workflow or the tool/stage_decentdb_native.dart
    // script). Set DECENT_BENCH_DOWNLOAD_NATIVE=1 to enable the download.
    final downloadNative =
        Platform.environment['DECENT_BENCH_DOWNLOAD_NATIVE'] == '1';
    if (downloadNative) {
      await DecentDbNativeReleaseAsset.ensureAvailableForCurrentProject(
        startPath: Directory.current.path,
      );
    }
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp(
      'decent-bench-headless-import-test-',
    );
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('imports a CSV fixture headlessly and emits a JSON summary', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final targetPath = p.join(tempDir.path, 'customers_basic.ddb');
    final sourcePath = p.normalize(
      p.join(
        Directory.current.path,
        '..',
        '..',
        'test-data',
        'text_separated_values',
        'customers_basic.csv',
      ),
    );

    final exitCode = await runHeadlessImportCli(
      HeadlessImportCliOptions(
        sourcePath: sourcePath,
        targetPath: targetPath,
        silent: true,
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
    );

    expect(exitCode, 0);
    expect(stderrLines, isEmpty);
    expect(stdoutLines, isNotEmpty);

    final report = jsonDecode(stdoutLines.last) as Map<String, Object?>;
    final databaseTables = (report['database_tables'] as List<dynamic>)
        .cast<Map<String, Object?>>();

    expect(report['format_key'], 'csv');
    expect(report['target_path'], targetPath);
    expect(report['imported_tables'], isNotEmpty);
    expect(databaseTables, hasLength(1));
    expect(databaseTables.single['row_count'], greaterThan(0));
    expect(File(targetPath).existsSync(), isTrue);
  });

  test(
    'imports a SQLite fixture headlessly and emits a JSON summary',
    () async {
      final stdoutLines = <String>[];
      final stderrLines = <String>[];
      final targetPath = p.join(tempDir.path, 'sample_app.ddb');
      final sourcePath = p.normalize(
        p.join(
          Directory.current.path,
          '..',
          '..',
          'test-data',
          'sql_related',
          'sample_app.sqlite',
        ),
      );

      final exitCode = await runHeadlessImportCli(
        HeadlessImportCliOptions(
          sourcePath: sourcePath,
          targetPath: targetPath,
          silent: true,
        ),
        stdoutWriter: stdoutLines.add,
        stderrWriter: stderrLines.add,
      );

      expect(exitCode, 0);
      expect(stderrLines, isEmpty);
      expect(stdoutLines, isNotEmpty);

      final report = jsonDecode(stdoutLines.last) as Map<String, Object?>;
      final databaseTables = (report['database_tables'] as List<dynamic>)
          .cast<Map<String, Object?>>();

      expect(report['format_key'], 'sqlite');
      expect(report['imported_tables'], isNotEmpty);
      expect(databaseTables, isNotEmpty);
      expect(File(targetPath).existsSync(), isTrue);
    },
  );

  test(
    'imports an Excel fixture headlessly and emits a JSON summary',
    () async {
      final stdoutLines = <String>[];
      final stderrLines = <String>[];
      final targetPath = p.join(tempDir.path, 'basic_contacts.ddb');
      final sourcePath = p.normalize(
        p.join(
          Directory.current.path,
          '..',
          '..',
          'test-data',
          'excel',
          'basic_contacts.xlsx',
        ),
      );

      final exitCode = await runHeadlessImportCli(
        HeadlessImportCliOptions(
          sourcePath: sourcePath,
          targetPath: targetPath,
          silent: true,
        ),
        stdoutWriter: stdoutLines.add,
        stderrWriter: stderrLines.add,
      );

      expect(exitCode, 0);
      expect(stderrLines, isEmpty);
      expect(stdoutLines, isNotEmpty);

      final report = jsonDecode(stdoutLines.last) as Map<String, Object?>;
      final warnings = (report['warnings'] as List<dynamic>).cast<String>();

      expect(report['format_key'], 'xlsx');
      expect(report['imported_tables'], isNotEmpty);
      expect(warnings.join('\n'), contains('temporary `.xlsx` rewrite'));
      expect(File(targetPath).existsSync(), isTrue);
    },
  );

  test('loads a profile document for headless plan execution', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final targetPath = p.join(tempDir.path, 'customers_basic.ddb');
    final sourcePath = p.normalize(
      p.join(
        Directory.current.path,
        '..',
        '..',
        'test-data',
        'text_separated_values',
        'customers_basic.csv',
      ),
    );
    final profilePath = p.join(tempDir.path, 'import-profile.json');
    await File(profilePath).writeAsString(
      jsonEncode(<String, Object?>{
        'config_version': 1,
        'import': <String, Object?>{
          'name': 'Customers CSV',
          'source_format': 'csv',
          'header_row': true,
          'native_type_mappings': <String, Object?>{'email': 'TEXT'},
        },
        'exports': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'csv-default',
            'name': 'CSV Default',
            'format': 'csv',
            'include_headers': true,
          },
        ],
      }),
    );

    final exitCode = await runHeadlessImportCli(
      HeadlessImportCliOptions(
        sourcePath: sourcePath,
        targetPath: targetPath,
        planPath: profilePath,
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
    );

    expect(exitCode, 0);
    expect(stdoutLines, isNotEmpty);
    expect(
      stderrLines.join('\n'),
      contains('Using import profile: Customers CSV'),
    );
    final report = jsonDecode(stdoutLines.last) as Map<String, Object?>;
    expect(report['format_key'], 'csv');
  });

  test('applies plan table targets and native type mappings', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final targetPath = p.join(tempDir.path, 'customers_mapped.ddb');
    final sourcePath = p.normalize(
      p.join(
        Directory.current.path,
        '..',
        '..',
        'test-data',
        'text_separated_values',
        'customers_basic.csv',
      ),
    );
    final profilePath = p.join(tempDir.path, 'import-plan-mapped.json');
    await File(profilePath).writeAsString(
      jsonEncode(<String, Object?>{
        'config_version': 1,
        'import': <String, Object?>{
          'name': 'Mapped customers',
          'source_format': 'csv',
          'header_row': true,
          'delimiter': ',',
          'native_type_mappings': <String, Object?>{'lifetime_value': 'TEXT'},
          'table_targets': <String, Object?>{'customers_basic': 'customers'},
        },
      }),
    );

    final exitCode = await runHeadlessImportCli(
      HeadlessImportCliOptions(
        sourcePath: sourcePath,
        targetPath: targetPath,
        planPath: profilePath,
        silent: true,
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
    );

    expect(exitCode, 0);
    final report = jsonDecode(stdoutLines.last) as Map<String, Object?>;
    final tables = (report['database_tables'] as List<dynamic>)
        .cast<Map<String, Object?>>();
    expect(tables.single['name'], 'customers');
    final columns = (tables.single['columns'] as List<dynamic>)
        .cast<Map<String, Object?>>();
    final lifetimeValue = columns.firstWhere(
      (column) => column['name'] == 'lifetime_value',
    );
    expect(lifetimeValue['type'], 'TEXT');
  });

  test('accepts a portable import recipe as a plan', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final targetPath = p.join(tempDir.path, 'recipe_target.ddb');
    final sourcePath = p.normalize(
      p.join(
        Directory.current.path,
        '..',
        '..',
        'test-data',
        'text_separated_values',
        'customers_basic.csv',
      ),
    );
    final recipePath = p.join(tempDir.path, 'shared-recipe.json');
    await File(recipePath).writeAsString(
      jsonEncode(<String, Object?>{
        'document_version': 1,
        'recipe': <String, Object?>{
          'recipe_version': 1,
          'kind': 'import',
          'id': 'recipe-1',
          'name': 'Shared recipe',
          'created_at': '2026-12-08T00:00:00.000Z',
          'updated_at': '2026-12-08T00:00:00.000Z',
          'replay_mode': 'generic',
          'source': <String, Object?>{'path': sourcePath, 'format_key': 'csv'},
          'target': <String, Object?>{
            'path': targetPath,
            'import_into_existing': false,
            'replace_existing': true,
          },
          'options': <String, Object?>{'headerRow': true, 'delimiter': ','},
          'tables': <Map<String, Object?>>[
            <String, Object?>{
              'source_id': 'primary_table',
              'source_name': 'customers_basic.csv',
              'target_name': 'customers',
              'selected': true,
              'row_count': 2,
              'columns': <Map<String, Object?>>[
                <String, Object?>{
                  'sourceName': 'lifetime_value',
                  'targetName': 'lifetime_value',
                  'inferredTargetType': 'TEXT',
                  'targetType': 'TEXT',
                  'containsNulls': false,
                },
              ],
              'transform_plan': <String, Object?>{},
            },
          ],
          'run_quality_after_import': false,
        },
      }),
    );

    final exitCode = await runHeadlessImportCli(
      HeadlessImportCliOptions(
        sourcePath: sourcePath,
        targetPath: targetPath,
        planPath: recipePath,
        silent: true,
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
    );

    expect(exitCode, 0);
    final report = jsonDecode(stdoutLines.last) as Map<String, Object?>;
    final tables = (report['database_tables'] as List<dynamic>)
        .cast<Map<String, Object?>>();
    expect(tables.single['name'], 'customers');
    final columns = (tables.single['columns'] as List<dynamic>)
        .cast<Map<String, Object?>>();
    expect(
      columns.firstWhere(
        (column) => column['name'] == 'lifetime_value',
      )['type'],
      'TEXT',
    );
  });

  test('rejects invalid profile documents', () async {
    final stdoutLines = <String>[];
    final stderrLines = <String>[];
    final targetPath = p.join(tempDir.path, 'customers_basic.ddb');
    final sourcePath = p.normalize(
      p.join(
        Directory.current.path,
        '..',
        '..',
        'test-data',
        'text_separated_values',
        'customers_basic.csv',
      ),
    );
    final profilePath = p.join(tempDir.path, 'bad-profile.json');
    await File(profilePath)
        .writeAsString(jsonEncode(<String, Object?>{'config_version': 99}));

    final exitCode = await runHeadlessImportCli(
      HeadlessImportCliOptions(
        sourcePath: sourcePath,
        targetPath: targetPath,
        planPath: profilePath,
      ),
      stdoutWriter: stdoutLines.add,
      stderrWriter: stderrLines.add,
    );

    expect(exitCode, 2);
    expect(stdoutLines, isEmpty);
    expect(stderrLines.join('\n'), contains('Invalid import/export profile'));
  });
}
