import 'dart:convert';
import 'dart:io';

import '../features/workspace/application/query_contract_test_runner.dart';
import '../features/workspace/domain/query_contract_tests.dart';
import '../features/workspace/domain/query_result_models.dart';
import '../features/workspace/infrastructure/decentdb_bridge.dart';
import 'app_metadata.dart';

typedef HeadlessContractLineWriter = void Function(String line);

/// Options for `dbench contract` (ADR-0072 follow-up, BEN-73).
class HeadlessContractCliOptions {
  const HeadlessContractCliOptions({
    required this.databasePath,
    required this.suitePath,
    this.emitJson = false,
  });

  final String databasePath;
  final String suitePath;

  /// Emit one machine-readable JSON document (the suite result) on stdout.
  final bool emitJson;
}

/// Result of parsing `dbench contract` arguments.
class HeadlessContractCliParseResult {
  const HeadlessContractCliParseResult._({
    this.options,
    this.helpText,
    this.errorMessage,
  });

  const HeadlessContractCliParseResult.help(String helpText)
    : this._(helpText: helpText);

  const HeadlessContractCliParseResult.run(HeadlessContractCliOptions options)
    : this._(options: options);

  const HeadlessContractCliParseResult.error(String errorMessage)
    : this._(errorMessage: errorMessage);

  final HeadlessContractCliOptions? options;
  final String? helpText;
  final String? errorMessage;
}

/// Parses `dbench contract --database <db> --suite <file> [--json]`.
///
/// Both `--flag value` and `--flag=value` are accepted. Parsing is pure and
/// does not touch the filesystem.
HeadlessContractCliParseResult parseHeadlessContractCliArguments(
  List<String> rawArgs,
) {
  // Expand `--flag=value` so the parser only has to handle one shape. Only
  // the first `=` after a long flag is split.
  final args = <String>[];
  for (final rawArg in rawArgs) {
    final argument = rawArg.trim();
    if (argument.startsWith('--')) {
      final equalsIndex = argument.indexOf('=');
      if (equalsIndex > 2) {
        args.add(argument.substring(0, equalsIndex));
        args.add(argument.substring(equalsIndex + 1));
        continue;
      }
    }
    args.add(argument);
  }

  String? databasePath;
  String? suitePath;
  var emitJson = false;
  String? errorMessage;

  for (var index = 0; index < args.length; index++) {
    final argument = args[index];
    if (argument.isEmpty) {
      continue;
    }
    if (argument == '--help' || argument == '-h') {
      return HeadlessContractCliParseResult.help(
        buildHeadlessContractHelpText(),
      );
    }

    String? readValue(String flagName) {
      final nextIndex = index + 1;
      if (nextIndex >= args.length) {
        errorMessage ??= '`$flagName` expects a value.';
        return null;
      }
      final value = args[nextIndex].trim();
      if (value.isEmpty || value.startsWith('--')) {
        errorMessage ??= '`$flagName` expects a value.';
        return null;
      }
      index = nextIndex;
      return value;
    }

    switch (argument) {
      case '--database':
        if (databasePath != null) {
          errorMessage ??= '`--database` can only be specified once.';
          continue;
        }
        databasePath = readValue(argument);
      case '--suite':
        if (suitePath != null) {
          errorMessage ??= '`--suite` can only be specified once.';
          continue;
        }
        suitePath = readValue(argument);
      case '--json':
        emitJson = true;
      default:
        errorMessage ??= 'Unknown contract option: $argument.';
    }
  }

  if (errorMessage != null) {
    return HeadlessContractCliParseResult.error(errorMessage!);
  }
  if (databasePath == null || databasePath.trim().isEmpty) {
    return const HeadlessContractCliParseResult.error(
      '`dbench contract` requires `--database <path.ddb>`.',
    );
  }
  if (suitePath == null || suitePath.trim().isEmpty) {
    return const HeadlessContractCliParseResult.error(
      '`dbench contract` requires `--suite <path.json>`.',
    );
  }
  return HeadlessContractCliParseResult.run(
    HeadlessContractCliOptions(
      databasePath: databasePath,
      suitePath: suitePath,
      emitJson: emitJson,
    ),
  );
}

/// Runs `dbench contract`.
///
/// Exit codes: `0` when every test passes, `1` when any test fails (including
/// query/runtime failures), and `2` for usage or suite parsing errors.
Future<int> runHeadlessContractCli(
  HeadlessContractCliOptions options, {
  HeadlessContractLineWriter? stdoutWriter,
  HeadlessContractLineWriter? stderrWriter,
  WorkspaceDatabaseGateway? gateway,
}) async {
  final HeadlessContractLineWriter writeStdout =
      stdoutWriter ?? (line) => stdout.writeln(line);
  final HeadlessContractLineWriter writeStderr =
      stderrWriter ?? (line) => stderr.writeln(line);
  final suitePath = options.suitePath.trim();
  final databasePath = options.databasePath.trim();

  QueryContractTestSuite suite;
  try {
    final suiteFile = File(suitePath);
    if (!await suiteFile.exists()) {
      writeStderr('Contract suite not found: $suitePath');
      return 2;
    }
    suite = QueryContractTestSuite.fromJsonString(
      await suiteFile.readAsString(),
    );
  } on FormatException catch (error) {
    writeStderr('Invalid contract suite: ${error.message}');
    return 2;
  } on FileSystemException catch (error) {
    writeStderr('Could not read contract suite: ${error.message}');
    return 2;
  }

  if (!await File(databasePath).exists()) {
    writeStderr('Database not found: $databasePath');
    return 1;
  }

  final queryGateway = gateway ?? DecentDbBridge();
  final disposeGateway = gateway == null;
  try {
    await queryGateway.initialize();
    await queryGateway.openDatabase(databasePath);

    final runner = QueryContractTestRunner(
      runQuery: (sql, params) => _runContractQuery(queryGateway, sql, params),
      onProgress: options.emitJson
          ? null
          : (index, total, testName) {
              writeStdout('Running ${index + 1}/$total: $testName');
            },
    );
    final result = await runner.runSuite(suite);

    if (options.emitJson) {
      writeStdout(jsonEncode(result.toJson()));
    } else {
      _writeHumanReport(result, writeStdout);
    }
    return result.passed ? 0 : 1;
  } catch (error) {
    writeStderr(_describeError(error));
    return 1;
  } finally {
    if (disposeGateway) {
      await queryGateway.dispose();
    }
  }
}

const int _contractPageSize = 1000;
const int _contractMaxRows = 100000;
const Duration _contractQueryTimeout = Duration(minutes: 10);

/// Executes [sql] and materializes every page so row-count and sample-value
/// assertions see the complete result. The query is bounded by
/// [_contractMaxRows]; contract suites are expected to target bounded queries.
Future<QueryResultPage> _runContractQuery(
  WorkspaceDatabaseGateway gateway,
  String sql,
  List<Object?> params,
) async {
  var page = await gateway.runQuery(
    sql: sql,
    params: params,
    pageSize: _contractPageSize,
    timeout: _contractQueryTimeout,
  );
  final pages = <QueryResultPage>[page];
  var rowCount = page.rows.length;

  while (!page.done) {
    final cursorId = page.cursorId;
    if (cursorId == null) {
      break;
    }
    if (rowCount >= _contractMaxRows) {
      try {
        await gateway.cancelQuery(cursorId);
      } catch (_) {
        // Cursor release is best-effort.
      }
      throw StateError(
        'Contract query returned more than $_contractMaxRows rows. '
        'Narrow the query so the contract can be evaluated in memory.',
      );
    }
    page = await gateway.fetchNextPage(
      cursorId: cursorId,
      pageSize: _contractPageSize,
      timeout: _contractQueryTimeout,
    );
    pages.add(page);
    rowCount += page.rows.length;
  }

  if (rowCount > _contractMaxRows) {
    throw StateError(
      'Contract query returned more than $_contractMaxRows rows. '
      'Narrow the query so the contract can be evaluated in memory.',
    );
  }
  return _mergePages(pages);
}

QueryResultPage _mergePages(List<QueryResultPage> pages) {
  final first = pages.first;
  var columns = first.columns;
  final rows = <Map<String, Object?>>[];
  var elapsed = Duration.zero;
  for (final page in pages) {
    if (columns.isEmpty && page.columns.isNotEmpty) {
      columns = page.columns;
    }
    rows.addAll(page.rows);
    elapsed += page.elapsed;
  }
  return QueryResultPage(
    cursorId: null,
    columns: columns,
    rows: rows,
    done: true,
    rowsAffected: first.rowsAffected,
    elapsed: elapsed,
  );
}

void _writeHumanReport(
  QueryContractSuiteResult result,
  HeadlessContractLineWriter writeStdout,
) {
  for (final testResult in result.results) {
    final status = testResult.passed ? 'PASS' : 'FAIL';
    writeStdout(
      '$status ${testResult.testId}: ${testResult.testName} '
      '(${testResult.rows} row(s), ${testResult.elapsedMs} ms)',
    );
    for (final failure in testResult.failures) {
      writeStdout('  - $failure');
    }
  }
  writeStdout(
    '${result.passedCount}/${result.results.length} contract test(s) '
    'passed in ${result.durationMs} ms.',
  );
}

String buildHeadlessContractHelpText() {
  return '$kDecentBenchDisplayName $kDecentBenchVersion\n'
      '\n'
      'Usage:\n'
      '  dbench contract --database <workspace.ddb> --suite <contract-suite.json> [--json]\n'
      '\n'
      'Required flags:\n'
      '  --database <path.ddb>   Database to run the contract suite against.\n'
      '  --suite <path.json>     Query contract test suite document.\n'
      '\n'
      'Options:\n'
      '  --json                  Emit one machine-readable suite-result JSON document on stdout.\n'
      '  -h, --help              Show this help text and exit.\n'
      '\n'
      'Exit codes:\n'
      '  0 all contract tests passed\n'
      '  1 one or more contract tests failed, or a query/database error occurred\n'
      '  2 usage error or invalid contract suite\n';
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
