import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:decentdb/decentdb.dart' hide SchemaSnapshot;
import 'package:path/path.dart' as p;

import '../../workspace/domain/schema_models.dart';
import '../domain/import_models.dart';
import '../domain/sandbox_models.dart';
import '../infrastructure/import_execution_service.dart';

/// Runs an import against a temporary DecentDB file and reads the result back.
///
/// The user's database is never opened for writing (ADR-0071).
class ImportSandboxService {
  ImportSandboxService({
    ImportSandboxExecutor? executor,
    this.timeout = const Duration(minutes: 2),
  }) : _executor = executor ?? StreamingSandboxExecutor();

  final ImportSandboxExecutor _executor;
  final Duration timeout;
  String? _activeJobId;

  /// Imports [request] into a temp database and compares the result with the
  /// current schema.
  Future<ImportSandboxPreview> preview({
    required GenericImportRequest request,
    required SchemaSnapshot currentSchema,
  }) async {
    final stopwatch = Stopwatch()..start();
    final tempDir = await Directory.systemTemp.createTemp(
      'decent-bench-import-sandbox-',
    );
    final sandboxPath = p.join(tempDir.path, 'sandbox.ddb');
    try {
      final sandboxRequest = GenericImportRequest(
        jobId: '${request.jobId}-sandbox',
        sourcePath: request.sourcePath,
        targetPath: sandboxPath,
        importIntoExistingTarget: false,
        replaceExistingTarget: true,
        formatKey: request.formatKey,
        options: request.options,
        tables: request.tables,
      );
      _activeJobId = sandboxRequest.jobId;
      GenericImportSummary summary;
      try {
        summary = await _executor.run(sandboxRequest, timeout: timeout);
      } finally {
        _activeJobId = null;
      }
      if (summary.rolledBack) {
        return ImportSandboxPreview(
          sandboxPath: sandboxPath,
          tables: const <SandboxTableSnapshot>[],
          conflicts: const <ImportSandboxConflict>[],
          warnings: summary.warnings,
          rolledBack: true,
          elapsed: stopwatch.elapsed,
        );
      }
      final tables = await _executor.readTables(sandboxPath);
      final existingByName = <String, SchemaObjectSummary>{
        for (final table in currentSchema.tables) table.name: table,
      };
      final conflicts = <ImportSandboxConflict>[
        for (final table in tables)
          if (existingByName.containsKey(table.name))
            ImportSandboxConflict(
              tableName: table.name,
              existingColumns: existingByName[table.name]!.columns
                  .map((column) => column.name)
                  .toList(growable: false),
              plannedColumns: table.columns
                  .map((column) => column.name)
                  .toList(growable: false),
            ),
      ];
      return ImportSandboxPreview(
        sandboxPath: sandboxPath,
        tables: tables,
        conflicts: conflicts,
        warnings: <String>[
          ...summary.warnings,
          ..._planningWarnings(tables, conflicts),
        ],
        rolledBack: false,
        elapsed: stopwatch.elapsed,
      );
    } finally {
      _activeJobId = null;
      await _deleteSandbox(tempDir);
    }
  }

  /// Cancels an in-flight sandbox import.
  Future<void> cancel() async {
    final jobId = _activeJobId;
    if (jobId != null) {
      await _executor.cancel(jobId);
    }
  }

  Future<void> _deleteSandbox(Directory tempDir) async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {
      // Best-effort cleanup; temp directories are also reclaimed by the OS.
    }
  }

  List<String> _planningWarnings(
    List<SandboxTableSnapshot> tables,
    List<ImportSandboxConflict> conflicts,
  ) {
    final warnings = <String>[];
    for (final conflict in conflicts) {
      warnings.add(
        'Table `${conflict.tableName}` already exists in the open database; '
        'importing will fail unless the target is replaced or the table is '
        'renamed.',
      );
    }
    for (final table in tables) {
      if (table.rowCount == 0) {
        warnings.add('Table `${table.name}` did not receive any rows.');
      }
    }
    return warnings;
  }
}

/// Default executor: streams the import through the normal worker pipeline and
/// reads the sandbox schema in a short-lived isolate.
class StreamingSandboxExecutor implements ImportSandboxExecutor {
  StreamingSandboxExecutor({ImportExecutionService? executionService})
    : _executionService = executionService ?? ImportExecutionService();

  final ImportExecutionService _executionService;

  @override
  Future<GenericImportSummary> run(
    GenericImportRequest request, {
    required Duration timeout,
  }) async {
    final completer = Completer<GenericImportSummary>();
    Timer? timer;
    late StreamSubscription<GenericImportUpdate> subscription;
    subscription = _executionService
        .execute(request: request)
        .listen(
          (update) {
            switch (update.kind) {
              case GenericImportUpdateKind.progress:
                break;
              case GenericImportUpdateKind.completed:
                final summary = update.summary;
                if (summary != null && !completer.isCompleted) {
                  completer.complete(summary);
                }
              case GenericImportUpdateKind.cancelled:
                if (!completer.isCompleted) {
                  completer.completeError(
                    StateError(
                      update.summary?.statusMessage ?? 'Import cancelled.',
                    ),
                  );
                }
              case GenericImportUpdateKind.failed:
                if (!completer.isCompleted) {
                  completer.completeError(
                    StateError(update.message ?? 'The sandbox import failed.'),
                  );
                }
            }
          },
          onError: (Object error, StackTrace stack) {
            if (!completer.isCompleted) {
              completer.completeError(error, stack);
            }
          },
        );
    timer = Timer(timeout, () async {
      if (completer.isCompleted) {
        return;
      }
      await cancel(request.jobId);
      completer.completeError(
        TimeoutException(
          'The dry run did not finish within ${timeout.inMinutes} minutes.',
        ),
      );
    });
    try {
      return await completer.future;
    } finally {
      timer.cancel();
      await subscription.cancel();
    }
  }

  @override
  Future<void> cancel(String jobId) => _executionService.cancel(jobId);

  @override
  Future<List<SandboxTableSnapshot>> readTables(String sandboxPath) async {
    final libraryPath = await _executionService.resolveLibraryPath();
    final raw = await Isolate.run(
      () => _readSandboxTables(sandboxPath, libraryPath),
    );
    return raw
        .map((table) => SandboxTableSnapshot.fromMap(table))
        .toList(growable: false);
  }

  static List<Map<String, Object?>> _readSandboxTables(
    String sandboxPath,
    String libraryPath,
  ) {
    final database = Database.open(sandboxPath, libraryPath: libraryPath);
    try {
      final snapshot = database.schema.getSchemaSnapshot();
      final tables = <Map<String, Object?>>[];
      for (final table in snapshot.tables) {
        final quoted = '"${table.name.replaceAll('"', '""')}"';
        var rowCount = 0;
        final statement = database.prepare(
          'SELECT COUNT(*) AS "__sandbox_count" FROM $quoted',
        );
        try {
          final page = statement.nextPage(1);
          if (page.rows.isNotEmpty) {
            final value = page.rows.first.values.first;
            if (value is num) {
              rowCount = value.toInt();
            }
          }
        } finally {
          statement.dispose();
        }
        tables.add(<String, Object?>{
          'name': table.name,
          'row_count': rowCount,
          'columns': <Map<String, Object?>>[
            for (final column in table.columns)
              <String, Object?>{
                'name': column.name,
                'type': column.type,
                'not_null': !column.nullable,
              },
          ],
        });
      }
      tables.sort(
        (a, b) => (a['name'] as String).compareTo(b['name'] as String),
      );
      return tables;
    } finally {
      database.close();
    }
  }
}
