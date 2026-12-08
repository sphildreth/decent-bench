import 'dart:convert';
import 'dart:io';

import '../features/workspace/infrastructure/decentdb_bridge.dart';
import 'startup_launch_options.dart';

typedef HeadlessQueryLineWriter = void Function(String line);

/// Machine-readable summary emitted after a headless query/export.
class HeadlessQueryCliReport {
  const HeadlessQueryCliReport({
    required this.databasePath,
    required this.format,
    required this.outputPath,
    required this.rowCount,
    required this.elapsed,
    this.limit,
    this.truncated = false,
  });

  final String databasePath;
  final String format;
  final String outputPath;
  final int rowCount;
  final Duration elapsed;
  final int? limit;
  final bool truncated;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'status': truncated ? 'limit_reached' : 'completed',
      'database_path': databasePath,
      'format': format,
      'output_path': outputPath,
      'row_count': rowCount,
      'limit': limit,
      'truncated': truncated,
      'elapsed_ms': elapsed.inMilliseconds,
    };
  }
}

/// Runs `dbench query` (ADR-0072).
///
/// File destinations reuse the export gateways the GUI uses; `--out -` streams
/// paged rows to stdout without materializing the result set.
Future<int> runHeadlessQueryCli(
  HeadlessQueryCliOptions options, {
  HeadlessQueryLineWriter? stdoutWriter,
  HeadlessQueryLineWriter? stderrWriter,
  WorkspaceDatabaseGateway? gateway,
}) async {
  final HeadlessQueryLineWriter writeStdout =
      stdoutWriter ?? (line) => stdout.writeln(line);
  final HeadlessQueryLineWriter writeStderr =
      stderrWriter ?? (line) => stderr.writeln(line);
  final stopwatch = Stopwatch()..start();

  final databaseFile = File(options.databasePath);
  if (!await databaseFile.exists()) {
    writeStderr('Database not found: ${options.databasePath}');
    return 1;
  }
  String sql;
  try {
    sql = await _resolveSql(options);
  } on FormatException catch (error) {
    writeStderr(error.message);
    return 2;
  }
  final params = await _resolveParams(options, writeStderr);
  if (params == null) {
    return 2;
  }
  final effectiveSql = options.limit == null
      ? sql
      : _wrapInLimit(sql, options.limit!);

  final queryGateway = gateway ?? DecentDbBridge();
  final disposeGateway = gateway == null;
  try {
    await queryGateway.initialize();
    await queryGateway.openDatabase(options.databasePath);
    if (options.outputPath == '-') {
      final streamed = await _streamToStdout(
        gateway: queryGateway,
        sql: effectiveSql,
        params: params,
        options: options,
        writeStdout: writeStdout,
      );
      final report = HeadlessQueryCliReport(
        databasePath: options.databasePath,
        format: options.format,
        outputPath: '-',
        rowCount: streamed.rowCount,
        elapsed: stopwatch.elapsed,
        limit: options.limit,
        truncated: streamed.truncated,
      );
      if (!options.silent) {
        writeStderr(jsonEncode(report.toJson()));
      }
      return 0;
    }

    final int rowCount;
    switch (options.format) {
      case 'csv':
        final result = await queryGateway.exportCsv(
          sql: effectiveSql,
          params: params,
          pageSize: 200,
          path: options.outputPath,
          delimiter: options.delimiter,
          includeHeaders: options.includeHeaders,
          timeout: const Duration(minutes: 10),
        );
        rowCount = result.rowCount;
      case 'json':
      case 'ndjson':
        final result = await queryGateway.exportJson(
          sql: effectiveSql,
          params: params,
          pageSize: 200,
          path: options.outputPath,
          format: options.format,
          pretty: options.pretty,
          includeMetadata: options.includeJsonMetadata,
          timeout: const Duration(minutes: 10),
        );
        rowCount = result.rowCount;
      case 'excel':
        final result = await queryGateway.exportExcel(
          sql: effectiveSql,
          params: params,
          pageSize: 200,
          path: options.outputPath,
          includeHeaders: options.includeHeaders,
          timeout: const Duration(minutes: 10),
        );
        rowCount = result.rowCount;
      default:
        writeStderr('Unsupported format: ${options.format}');
        return 2;
    }
    final report = HeadlessQueryCliReport(
      databasePath: options.databasePath,
      format: options.format,
      outputPath: options.outputPath,
      rowCount: rowCount,
      elapsed: stopwatch.elapsed,
      limit: options.limit,
    );
    writeStdout(jsonEncode(report.toJson()));
    return 0;
  } catch (error) {
    writeStderr(_describeError(error));
    return 1;
  } finally {
    if (disposeGateway) {
      await queryGateway.dispose();
    }
  }
}

Future<String> _resolveSql(HeadlessQueryCliOptions options) async {
  final sqlFile = options.sqlFilePath;
  if (sqlFile != null && sqlFile.trim().isNotEmpty) {
    final file = File(sqlFile);
    if (!await file.exists()) {
      throw FormatException('SQL file not found: $sqlFile');
    }
    final text = await file.readAsString();
    if (text.trim().isEmpty) {
      throw FormatException('SQL file is empty: $sqlFile');
    }
    return text;
  }
  if (options.sql.trim().isEmpty) {
    throw const FormatException('SQL text is empty.');
  }
  return options.sql;
}

Future<List<Object?>?> _resolveParams(
  HeadlessQueryCliOptions options,
  HeadlessQueryLineWriter writeStderr,
) async {
  final paramsFile = options.paramsFilePath;
  if (paramsFile == null || paramsFile.trim().isEmpty) {
    return options.params;
  }
  final file = File(paramsFile);
  if (!await file.exists()) {
    writeStderr('Parameters file not found: $paramsFile');
    return null;
  }
  try {
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! List) {
      writeStderr('Parameters file must contain a JSON array.');
      return null;
    }
    return decoded;
  } on FormatException catch (error) {
    writeStderr('Invalid parameters JSON: ${error.message}');
    return null;
  }
}

String _wrapInLimit(String sql, int limit) {
  final stripped = sql.trim().replaceAll(RegExp(r';+\s*$'), '');
  return 'SELECT * FROM ($stripped) LIMIT $limit';
}

class _StreamedRows {
  const _StreamedRows({required this.rowCount, required this.truncated});

  final int rowCount;
  final bool truncated;
}

Future<_StreamedRows> _streamToStdout({
  required WorkspaceDatabaseGateway gateway,
  required String sql,
  required List<Object?> params,
  required HeadlessQueryCliOptions options,
  required HeadlessQueryLineWriter writeStdout,
}) async {
  var rowCount = 0;
  var truncated = false;
  var wroteHeader = false;
  var firstJsonRow = true;
  final isJsonArray = options.format == 'json';
  if (isJsonArray) {
    writeStdout('[');
  }
  var page = await gateway.runQuery(
    sql: sql,
    params: params,
    pageSize: 200,
    timeout: const Duration(minutes: 10),
  );
  var columns = page.columns;
  try {
    while (true) {
      if (!wroteHeader && columns.isNotEmpty) {
        wroteHeader = true;
        if (options.format == 'csv' && options.includeHeaders) {
          writeStdout(
            columns
                .map((column) => _escapeCsv(column, options.delimiter))
                .join(options.delimiter),
          );
        }
      }
      for (final row in page.rows) {
        if (options.limit != null && rowCount >= options.limit!) {
          truncated = true;
          break;
        }
        switch (options.format) {
          case 'csv':
            writeStdout(
              columns
                  .map(
                    (column) =>
                        _escapeCsv(_cellText(row[column]), options.delimiter),
                  )
                  .join(options.delimiter),
            );
          case 'ndjson':
            writeStdout(jsonEncode(_jsonRow(row, columns)));
          case 'json':
            final encoded = jsonEncode(_jsonRow(row, columns));
            final prefix = firstJsonRow ? '  ' : ',  ';
            writeStdout('$prefix$encoded');
            firstJsonRow = false;
        }
        rowCount++;
      }
      if (truncated || page.done) {
        break;
      }
      final cursorId = page.cursorId;
      if (cursorId == null) {
        break;
      }
      page = await gateway.fetchNextPage(
        cursorId: cursorId,
        pageSize: 200,
        timeout: const Duration(minutes: 10),
      );
      columns = page.columns.isEmpty ? columns : page.columns;
    }
  } finally {
    final cursorId = page.cursorId;
    if (cursorId != null) {
      try {
        await gateway.cancelQuery(cursorId);
      } catch (_) {
        // Cursor release is best-effort.
      }
    }
  }
  if (isJsonArray) {
    writeStdout(']');
  }
  return _StreamedRows(rowCount: rowCount, truncated: truncated);
}

Map<String, Object?> _jsonRow(Map<String, Object?> row, List<String> columns) {
  return <String, Object?>{
    for (final column in columns) column: _jsonSafe(row[column]),
  };
}

Object? _jsonSafe(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return value;
  }
  if (value is DateTime) {
    return value.toIso8601String();
  }
  if (value is List<int>) {
    return base64Encode(value);
  }
  if (value is List) {
    return value.map(_jsonSafe).toList(growable: false);
  }
  if (value is Map) {
    return <String, Object?>{
      for (final entry in value.entries)
        entry.key.toString(): _jsonSafe(entry.value),
    };
  }
  return value.toString();
}

String _cellText(Object? value) {
  if (value == null) {
    return '';
  }
  if (value is DateTime) {
    return value.toIso8601String();
  }
  if (value is List<int>) {
    return base64Encode(value);
  }
  return value.toString();
}

String _escapeCsv(String value, String delimiter) {
  final needsQuotes =
      value.contains(delimiter) ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r');
  if (!needsQuotes) {
    return value;
  }
  return '"${value.replaceAll('"', '""')}"';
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
