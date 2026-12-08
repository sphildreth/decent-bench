import 'dart:async';

import '../../import_modules/infrastructure/import_module_option_defaults.dart';
import '../domain/batch_import_models.dart';
import '../domain/import_models.dart';
import '../infrastructure/import_execution_service.dart';
import '../infrastructure/import_preview_service.dart';
import 'import_manager.dart';

/// Default executor: inspects each source and runs it through the streaming
/// generic import pipeline into the already-open database.
class GenericBatchImportExecutor implements BatchImportExecutor {
  GenericBatchImportExecutor({
    ImportPreviewService? previewService,
    ImportExecutionService? executionService,
  }) : _previewService = previewService ?? ImportPreviewService(),
       _executionService = executionService ?? ImportExecutionService();

  final ImportPreviewService _previewService;
  final ImportExecutionService _executionService;

  @override
  bool supports(ImportFormatDefinition format) {
    return format.implementationKind == ImportImplementationKind.genericWizard;
  }

  @override
  Stream<BatchImportFileProgress> run(BatchImportFileRequest request) async* {
    final options = defaultGenericImportOptionsForModule(request.format.key);
    final inspection = await _previewService.inspect(
      sourcePath: request.sourcePath,
      format: request.format,
      options: options,
    );
    if (inspection.tables.isEmpty) {
      throw StateError(
        'No importable tables were detected in ${request.sourcePath}.',
      );
    }
    final importRequest = GenericImportRequest(
      jobId: request.jobId,
      sourcePath: request.sourcePath,
      targetPath: request.targetPath,
      importIntoExistingTarget: true,
      replaceExistingTarget: false,
      formatKey: request.format.key,
      options: options,
      tables: inspection.tables,
    );
    var tables = const <String>[];
    await for (final update in _executionService.execute(
      request: importRequest,
    )) {
      switch (update.kind) {
        case GenericImportUpdateKind.progress:
          final progress = update.progress;
          yield BatchImportFileProgress(
            itemId: request.itemId,
            rowsCopied: progress?.totalRowsCopied ?? 0,
            tables: tables,
            message: progress?.message,
          );
        case GenericImportUpdateKind.completed:
          final summary = update.summary;
          tables = summary?.importedTables ?? const <String>[];
          yield BatchImportFileProgress(
            itemId: request.itemId,
            rowsCopied: summary?.totalRowsCopied ?? 0,
            tables: tables,
            message: summary?.statusMessage,
          );
        case GenericImportUpdateKind.cancelled:
          throw const _BatchImportCancelled();
        case GenericImportUpdateKind.failed:
          throw StateError(update.message ?? 'The import failed.');
      }
    }
  }

  @override
  Future<void> cancel(String jobId) => _executionService.cancel(jobId);
}

class _BatchImportCancelled implements Exception {
  const _BatchImportCancelled();
}

/// Sequential batch import orchestration (ADR-0069).
class BatchImportController {
  BatchImportController({
    required this._executor,
    required List<String> sourcePaths,
    required this._targetPath,
    ImportDetectionServiceLike? detectionService,
  }) : _detector = detectionService ?? FormatKeyDetectionService(),
       _items = <BatchImportItem>[
         for (var index = 0; index < sourcePaths.length; index++)
           BatchImportItem(
             id: 'batch-item-$index',
             sourcePath: sourcePaths[index],
             status: BatchImportItemStatus.pending,
           ),
       ];

  final BatchImportExecutor _executor;
  final String _targetPath;
  final ImportDetectionServiceLike _detector;
  List<BatchImportItem> _items;
  bool _cancelRequested = false;
  bool _running = false;
  String? _activeJobId;
  int _nextJobCounter = 0;

  List<BatchImportItem> get items => List<BatchImportItem>.unmodifiable(_items);
  bool get isRunning => _running;
  bool get isCancelRequested => _cancelRequested;
  BatchImportSummary get summary => BatchImportSummary(items: items);

  /// Runs the batch and reports each item transition through [onChanged].
  ///
  /// One item failing never aborts the remaining items.
  Future<BatchImportSummary> run({
    void Function(BatchImportItem item)? onChanged,
  }) async {
    if (_running) {
      return summary;
    }
    _running = true;
    _cancelRequested = false;
    try {
      for (var index = 0; index < _items.length; index++) {
        final item = _items[index];
        if (_cancelRequested) {
          _updateItem(
            item.id,
            (current) => current.copyWith(
              status: BatchImportItemStatus.cancelled,
              message: 'Cancelled before the import started.',
            ),
            onChanged,
          );
          continue;
        }
        await _runItem(item.id, onChanged);
      }
    } finally {
      _running = false;
      _activeJobId = null;
    }
    return summary;
  }

  /// Requests cancellation of the active item and the remaining queue.
  Future<void> cancel() async {
    if (!_running) {
      return;
    }
    _cancelRequested = true;
    final jobId = _activeJobId;
    if (jobId != null) {
      await _executor.cancel(jobId);
    }
  }

  Future<void> _runItem(
    String itemId,
    void Function(BatchImportItem item)? onChanged,
  ) async {
    final item = _items.firstWhere((entry) => entry.id == itemId);
    final detection = await _detector.detect(item.sourcePath);
    if (detection == null) {
      _updateItem(
        itemId,
        (current) => current.copyWith(
          status: BatchImportItemStatus.failed,
          message: 'The file does not exist or is not readable.',
        ),
        onChanged,
      );
      return;
    }
    if (detection.isDirectOpen) {
      _updateItem(
        itemId,
        (current) => current.copyWith(
          status: BatchImportItemStatus.failed,
          formatKey: detection.key,
          formatLabel: detection.label,
          message: 'DecentDB files are opened directly, not imported.',
        ),
        onChanged,
      );
      return;
    }
    if (!_executor.supports(detection)) {
      _updateItem(
        itemId,
        (current) => current.copyWith(
          status: BatchImportItemStatus.needsWizard,
          formatKey: detection.key,
          formatLabel: detection.label,
          message:
              'This format needs the import wizard. Use the wizard for this '
              'file after the batch finishes.',
        ),
        onChanged,
      );
      return;
    }

    _updateItem(
      itemId,
      (current) => current.copyWith(
        status: BatchImportItemStatus.running,
        formatKey: detection.key,
        formatLabel: detection.label,
        message: null,
      ),
      onChanged,
    );

    final jobId =
        'batch-${DateTime.now().microsecondsSinceEpoch}-$_nextJobCounter';
    _nextJobCounter++;
    _activeJobId = jobId;
    try {
      var rowsCopied = 0;
      var tables = const <String>[];
      await for (final progress in _executor.run(
        BatchImportFileRequest(
          itemId: itemId,
          jobId: jobId,
          sourcePath: item.sourcePath,
          targetPath: _targetPath,
          format: detection,
        ),
      )) {
        rowsCopied = progress.rowsCopied;
        if (progress.tables.isNotEmpty) {
          tables = progress.tables;
        }
        _updateItem(
          itemId,
          (current) => current.copyWith(rowsCopied: rowsCopied, tables: tables),
          onChanged,
        );
        if (_cancelRequested) {
          // The executor rolls back on cancel; mark the item cancelled when
          // the stream terminates instead of pretending it succeeded.
          await _executor.cancel(jobId);
        }
      }
      if (_cancelRequested) {
        _updateItem(
          itemId,
          (current) => current.copyWith(
            status: BatchImportItemStatus.cancelled,
            rowsCopied: rowsCopied,
            tables: tables,
            message: 'Import cancelled.',
          ),
          onChanged,
        );
      } else {
        _updateItem(
          itemId,
          (current) => current.copyWith(
            status: BatchImportItemStatus.succeeded,
            rowsCopied: rowsCopied,
            tables: tables,
            message: null,
          ),
          onChanged,
        );
      }
    } on _BatchImportCancelled {
      _updateItem(
        itemId,
        (current) => current.copyWith(
          status: BatchImportItemStatus.cancelled,
          message: 'Import cancelled.',
        ),
        onChanged,
      );
    } catch (error) {
      _updateItem(
        itemId,
        (current) => current.copyWith(
          status: BatchImportItemStatus.failed,
          message: _describeFailure(error),
        ),
        onChanged,
      );
    } finally {
      _activeJobId = null;
    }
  }

  void _updateItem(
    String itemId,
    BatchImportItem Function(BatchImportItem current) update,
    void Function(BatchImportItem item)? onChanged,
  ) {
    final index = _items.indexWhere((item) => item.id == itemId);
    if (index < 0) {
      return;
    }
    final next = List<BatchImportItem>.of(_items);
    next[index] = update(_items[index]);
    _items = next;
    onChanged?.call(next[index]);
  }

  String _describeFailure(Object error) {
    final message = error.toString();
    if (message.startsWith('Exception: ')) {
      return message.substring('Exception: '.length);
    }
    if (message.startsWith('Bad state: ')) {
      return message.substring('Bad state: '.length);
    }
    return message;
  }
}

/// Minimal detection boundary so tests can classify sources without disk I/O.
abstract class ImportDetectionServiceLike {
  Future<ImportFormatDefinition?> detect(String sourcePath);
}

/// Uses the real detection service while exposing only what the batch needs.
class FormatKeyDetectionService implements ImportDetectionServiceLike {
  FormatKeyDetectionService({ImportManager? importManager})
    : _importManager = importManager ?? ImportManager();

  final ImportManager _importManager;

  @override
  Future<ImportFormatDefinition?> detect(String sourcePath) async {
    try {
      final detection = await _importManager.detectSource(sourcePath);
      return detection.format;
    } catch (_) {
      return null;
    }
  }
}
