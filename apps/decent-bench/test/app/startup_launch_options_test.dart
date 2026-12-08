import 'package:decent_bench/app/startup_launch_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('returns a help decision for --help', () {
    final decision = parseStartupCliDecision(<String>['--help']);

    expect(decision.behavior, StartupCliBehavior.printHelp);
    expect(decision.shouldExit, isTrue);
    expect(decision.output, contains('Usage:'));
    expect(decision.output, contains('dbench /path/to/workspace.ddb'));
    expect(decision.output, contains('--import <path>'));
    expect(decision.output, contains('--in <path>'));
    expect(decision.output, contains('--out <path.ddb>'));
    expect(decision.output, contains('--plan <path.json>'));
    expect(decision.output, contains('--silent'));
    expect(decision.output, contains('dbench quality --database'));
    expect(decision.output, contains('--version'));
  });

  test('returns a version decision for --version', () {
    final decision = parseStartupCliDecision(<String>['--version']);

    expect(decision.behavior, StartupCliBehavior.printVersion);
    expect(decision.shouldExit, isTrue);
    expect(decision.output, contains('Decent Bench'));
  });

  test('parses --import filename form', () {
    final options = parseStartupLaunchOptions(<String>[
      '--import',
      '/tmp/source.xlsx',
    ]);

    expect(options.openDatabasePath, isNull);
    expect(options.importSourcePath, '/tmp/source.xlsx');
    expect(options.startupNotice, isNull);
  });

  test('parses a positional .ddb path for direct open', () {
    final options = parseStartupLaunchOptions(<String>['/tmp/workspace.ddb']);

    expect(options.openDatabasePath, '/tmp/workspace.ddb');
    expect(options.importSourcePath, isNull);
    expect(options.startupNotice, isNull);
  });

  test('parses --import=filename form', () {
    final options = parseStartupLaunchOptions(<String>[
      '--import=/tmp/source.sqlite',
    ]);

    expect(options.openDatabasePath, isNull);
    expect(options.importSourcePath, '/tmp/source.sqlite');
    expect(options.startupNotice, isNull);
  });

  test('reports a notice when --import is missing a filename', () {
    final options = parseStartupLaunchOptions(<String>['--import']);

    expect(options.openDatabasePath, isNull);
    expect(options.importSourcePath, isNull);
    expect(options.startupNotice, '`--import` expects a filename.');
  });

  test('returns a headless import decision for --in/--out', () {
    final decision = parseStartupCliDecision(<String>[
      '--in',
      '/tmp/source.sqlite',
      '--out',
      '/tmp/output.ddb',
    ]);

    expect(decision.behavior, StartupCliBehavior.runHeadlessImport);
    expect(decision.shouldExit, isTrue);
    expect(decision.headlessImportOptions?.sourcePath, '/tmp/source.sqlite');
    expect(decision.headlessImportOptions?.targetPath, '/tmp/output.ddb');
    expect(decision.headlessImportOptions?.planPath, isNull);
    expect(decision.headlessImportOptions?.silent, isFalse);
  });

  test('parses inline headless import options', () {
    final decision = parseStartupCliDecision(<String>[
      '--in=/tmp/source.xlsx',
      '--out=/tmp/output.ddb',
      '--plan=/tmp/import-plan.json',
      '--silent',
    ]);

    expect(decision.behavior, StartupCliBehavior.runHeadlessImport);
    expect(decision.headlessImportOptions?.sourcePath, '/tmp/source.xlsx');
    expect(decision.headlessImportOptions?.targetPath, '/tmp/output.ddb');
    expect(decision.headlessImportOptions?.planPath, '/tmp/import-plan.json');
    expect(decision.headlessImportOptions?.silent, isTrue);
  });

  test('returns a headless quality decision for quality subcommand', () {
    final decision = parseStartupCliDecision(<String>[
      'quality',
      '--database',
      '/tmp/workspace.ddb',
      '--profile',
      '/tmp/profile.toml',
      '--out',
      '/tmp/quality.json',
      '--format',
      'json',
      '--target-table',
      'tasks',
      '--mode',
      'sampled',
      '--sample-row-limit',
      '100',
      '--include-sample-values',
      '--include-violation-details',
      '--silent',
    ]);

    expect(decision.behavior, StartupCliBehavior.runHeadlessQuality);
    expect(decision.headlessQualityOptions?.databasePath, '/tmp/workspace.ddb');
    expect(decision.headlessQualityOptions?.profilePath, '/tmp/profile.toml');
    expect(decision.headlessQualityOptions?.outputPath, '/tmp/quality.json');
    expect(decision.headlessQualityOptions?.format, 'json');
    expect(decision.headlessQualityOptions?.targetTable, 'tasks');
    expect(decision.headlessQualityOptions?.mode, 'sampled');
    expect(decision.headlessQualityOptions?.sampleRowLimit, 100);
    expect(decision.headlessQualityOptions?.includeSampleValues, isTrue);
    expect(decision.headlessQualityOptions?.includeViolationDetails, isTrue);
    expect(decision.headlessQualityOptions?.silent, isTrue);
  });

  test('returns quality-specific help', () {
    final decision = parseStartupCliDecision(<String>['quality', '--help']);

    expect(decision.behavior, StartupCliBehavior.printHelp);
    expect(decision.output, contains('dbench quality'));
    expect(decision.output, contains('--include-violation-details'));
  });

  test('rejects invalid quality format', () {
    final decision = parseStartupCliDecision(<String>[
      'quality',
      '--database=/tmp/workspace.ddb',
      '--profile=/tmp/profile.toml',
      '--out=/tmp/quality.txt',
      '--format=txt',
    ]);

    expect(decision.behavior, StartupCliBehavior.printError);
    expect(decision.output, contains('`--format` must be one of'));
  });

  test('rejects --in without --out', () {
    final decision = parseStartupCliDecision(<String>[
      '--in',
      '/tmp/source.sqlite',
    ]);

    expect(decision.behavior, StartupCliBehavior.printError);
    expect(decision.output, contains('`--in` requires `--out`.'));
  });

  test('rejects --plan without headless import mode', () {
    final decision = parseStartupCliDecision(<String>[
      '--plan',
      '/tmp/import-plan.json',
    ]);

    expect(decision.behavior, StartupCliBehavior.printError);
    expect(
      decision.output,
      contains('`--plan` is only valid with `--in` and `--out`.'),
    );
  });

  test('rejects --silent without headless import mode', () {
    final decision = parseStartupCliDecision(<String>['--silent']);

    expect(decision.behavior, StartupCliBehavior.printError);
    expect(
      decision.output,
      contains('`--silent` is only valid with `--in` and `--out`.'),
    );
  });

  test('rejects combining --import with headless import flags', () {
    final decision = parseStartupCliDecision(<String>[
      '--import',
      '/tmp/source.xlsx',
      '--in',
      '/tmp/source.sqlite',
      '--out',
      '/tmp/output.ddb',
    ]);

    expect(decision.behavior, StartupCliBehavior.printError);
    expect(
      decision.output,
      contains('`--import` cannot be combined with headless import flags.'),
    );
  });

  test('rejects combining a positional .ddb path with headless flags', () {
    final decision = parseStartupCliDecision(<String>[
      '/tmp/workspace.ddb',
      '--in',
      '/tmp/source.sqlite',
      '--out',
      '/tmp/output.ddb',
    ]);

    expect(decision.behavior, StartupCliBehavior.printError);
    expect(
      decision.output,
      contains(
        'A positional .ddb path cannot be combined with `--import` or headless import flags.',
      ),
    );
  });

  test('dispatches a positional .ddb path to direct open', () async {
    String? openedPath;
    String? importedPath;
    String? noticeTitle;
    String? noticeMessage;

    await applyStartupLaunchOptions(
      const StartupLaunchOptions(openDatabasePath: '/tmp/workspace.ddb'),
      showNotice: (title, message) async {
        noticeTitle = title;
        noticeMessage = message;
      },
      openDatabase: (path) async {
        openedPath = path;
      },
      startImport: (path) async {
        importedPath = path;
      },
    );

    expect(openedPath, '/tmp/workspace.ddb');
    expect(importedPath, isNull);
    expect(noticeTitle, isNull);
    expect(noticeMessage, isNull);
  });

  test('dispatches --import paths to the import flow', () async {
    String? openedPath;
    String? importedPath;

    await applyStartupLaunchOptions(
      const StartupLaunchOptions(importSourcePath: '/tmp/source.xlsx'),
      showNotice: (ignoredTitle, ignoredMessage) async {},
      openDatabase: (path) async {
        openedPath = path;
      },
      startImport: (path) async {
        importedPath = path;
      },
    );

    expect(openedPath, isNull);
    expect(importedPath, '/tmp/source.xlsx');
  });

  test('dispatches startup notices before open/import actions', () async {
    String? openedPath;
    String? importedPath;
    String? noticeTitle;
    String? noticeMessage;

    await applyStartupLaunchOptions(
      const StartupLaunchOptions(
        openDatabasePath: '/tmp/workspace.ddb',
        importSourcePath: '/tmp/source.xlsx',
        startupNotice: '`--import` expects a filename.',
      ),
      showNotice: (title, message) async {
        noticeTitle = title;
        noticeMessage = message;
      },
      openDatabase: (path) async {
        openedPath = path;
      },
      startImport: (path) async {
        importedPath = path;
      },
    );

    expect(noticeTitle, 'Command-line import');
    expect(noticeMessage, '`--import` expects a filename.');
    expect(openedPath, isNull);
    expect(importedPath, isNull);
  });

  test('documents headless import output behavior in help text', () {
    final message = buildStartupHelpText();

    expect(
      message,
      contains(
        'Headless import writes progress to stderr and a final JSON summary to stdout.',
      ),
    );
    expect(message, contains('`--plan` applies import options, table targets'));
    expect(message, contains('dbench query --database'));
  });

  group('query subcommand', () {
    test('parses a full query invocation', () {
      final decision = parseStartupCliDecision(<String>[
        'query',
        '--database',
        '/tmp/workspace.ddb',
        '--sql',
        'SELECT * FROM tasks WHERE id = \$1',
        '--param',
        '42',
        '--param',
        '"done"',
        '--format',
        'ndjson',
        '--out',
        '/tmp/tasks.ndjson',
        '--delimiter',
        ';',
        '--no-headers',
        '--pretty',
        '--no-json-metadata',
        '--limit',
        '25',
        '--silent',
      ]);

      expect(decision.behavior, StartupCliBehavior.runHeadlessQuery);
      final options = decision.headlessQueryOptions!;
      expect(options.databasePath, '/tmp/workspace.ddb');
      expect(options.sql, contains('SELECT * FROM tasks'));
      expect(options.params, <Object?>[42, 'done']);
      expect(options.format, 'ndjson');
      expect(options.outputPath, '/tmp/tasks.ndjson');
      expect(options.delimiter, ';');
      expect(options.includeHeaders, isFalse);
      expect(options.pretty, isTrue);
      expect(options.includeJsonMetadata, isFalse);
      expect(options.limit, 25);
      expect(options.silent, isTrue);
    });

    test('accepts --in as a database alias and inline flag values', () {
      final decision = parseStartupCliDecision(<String>[
        'query',
        '--in=/tmp/workspace.ddb',
        '--sql=SELECT 1',
        '--format=json',
      ]);
      expect(decision.behavior, StartupCliBehavior.runHeadlessQuery);
      expect(decision.headlessQueryOptions?.databasePath, '/tmp/workspace.ddb');
      expect(decision.headlessQueryOptions?.sql, 'SELECT 1');
      expect(decision.headlessQueryOptions?.format, 'json');
    });

    test('requires a database and exactly one SQL source', () {
      final missingDatabase = parseStartupCliDecision(<String>[
        'query',
        '--sql',
        'SELECT 1',
      ]);
      expect(missingDatabase.behavior, StartupCliBehavior.printError);
      expect(missingDatabase.exitCode, 2);
      expect(missingDatabase.output, contains('requires `--database'));

      final missingSql = parseStartupCliDecision(<String>[
        'query',
        '--database',
        '/tmp/workspace.ddb',
      ]);
      expect(missingSql.behavior, StartupCliBehavior.printError);
      expect(missingSql.output, contains('exactly one of `--sql'));

      final both = parseStartupCliDecision(<String>[
        'query',
        '--database',
        '/tmp/workspace.ddb',
        '--sql',
        'SELECT 1',
        '--sql-file',
        '/tmp/query.sql',
      ]);
      expect(both.behavior, StartupCliBehavior.printError);
    });

    test('rejects invalid formats, limits, and params', () {
      final badFormat = parseStartupCliDecision(<String>[
        'query',
        '--database',
        '/tmp/workspace.ddb',
        '--sql',
        'SELECT 1',
        '--format',
        'yaml',
      ]);
      expect(badFormat.behavior, StartupCliBehavior.printError);
      expect(badFormat.output, contains('must be csv, json, ndjson, or excel'));

      final excelStdout = parseStartupCliDecision(<String>[
        'query',
        '--database',
        '/tmp/workspace.ddb',
        '--sql',
        'SELECT 1',
        '--format',
        'excel',
      ]);
      expect(excelStdout.behavior, StartupCliBehavior.printError);
      expect(excelStdout.output, contains('requires a file destination'));

      final badLimit = parseStartupCliDecision(<String>[
        'query',
        '--database',
        '/tmp/workspace.ddb',
        '--sql',
        'SELECT 1',
        '--limit',
        '-1',
      ]);
      expect(badLimit.behavior, StartupCliBehavior.printError);
      expect(badLimit.output, contains('non-negative integer'));

      final badParam = parseStartupCliDecision(<String>[
        'query',
        '--database',
        '/tmp/workspace.ddb',
        '--sql',
        'SELECT 1',
        '--param',
        '{not json}',
      ]);
      expect(badParam.behavior, StartupCliBehavior.printError);
      expect(badParam.output, contains('expects JSON'));
    });

    test('returns query-specific help', () {
      final decision = parseStartupCliDecision(<String>['query', '--help']);
      expect(decision.behavior, StartupCliBehavior.printHelp);
      expect(decision.output, contains('dbench query'));
      expect(decision.output, contains('--params-file'));
    });

    test('parses the contract runner command', () {
      final decision = parseStartupCliDecision(<String>[
        'contract',
        '--database',
        '/tmp/workspace.ddb',
        '--suite',
        '/tmp/suite.json',
        '--json',
      ]);
      expect(decision.behavior, StartupCliBehavior.runHeadlessContract);
      expect(
        decision.headlessContractOptions!.databasePath,
        '/tmp/workspace.ddb',
      );
      expect(decision.headlessContractOptions!.suitePath, '/tmp/suite.json');
      expect(decision.headlessContractOptions!.emitJson, isTrue);
    });

    test('returns contract-specific help', () {
      final decision = parseStartupCliDecision(<String>['contract', '--help']);
      expect(decision.behavior, StartupCliBehavior.printHelp);
      expect(decision.output, contains('dbench contract'));
      expect(decision.output, contains('--suite'));
    });
  });
}
