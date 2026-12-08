import 'dart:io';

import 'package:path/path.dart' as p;

import 'import_models.dart';

/// Lifecycle of one file inside a batch import job (ADR-0069).
enum BatchImportItemStatus {
  pending,
  running,
  succeeded,
  failed,
  cancelled,
  needsWizard,
}

/// One source file in a batch import job.
class BatchImportItem {
  const BatchImportItem({
    required this.id,
    required this.sourcePath,
    required this.status,
    this.formatKey,
    this.formatLabel,
    this.message,
    this.rowsCopied = 0,
    this.tables = const <String>[],
  });

  final String id;
  final String sourcePath;
  final BatchImportItemStatus status;
  final ImportFormatKey? formatKey;
  final String? formatLabel;
  final String? message;
  final int rowsCopied;
  final List<String> tables;

  String get fileName => p.basename(sourcePath);

  bool get isTerminal =>
      status == BatchImportItemStatus.succeeded ||
      status == BatchImportItemStatus.failed ||
      status == BatchImportItemStatus.cancelled ||
      status == BatchImportItemStatus.needsWizard;

  BatchImportItem copyWith({
    BatchImportItemStatus? status,
    ImportFormatKey? formatKey,
    String? formatLabel,
    Object? message = _unset,
    int? rowsCopied,
    List<String>? tables,
  }) {
    return BatchImportItem(
      id: id,
      sourcePath: sourcePath,
      status: status ?? this.status,
      formatKey: formatKey ?? this.formatKey,
      formatLabel: formatLabel ?? this.formatLabel,
      message: message == _unset ? this.message : message as String?,
      rowsCopied: rowsCopied ?? this.rowsCopied,
      tables: tables ?? this.tables,
    );
  }
}

/// Aggregate result of a finished batch.
class BatchImportSummary {
  const BatchImportSummary({required this.items});

  final List<BatchImportItem> items;

  int get succeeded => _count(BatchImportItemStatus.succeeded);
  int get failed => _count(BatchImportItemStatus.failed);
  int get cancelled => _count(BatchImportItemStatus.cancelled);
  int get needsWizard => _count(BatchImportItemStatus.needsWizard);
  int get total => items.length;
  int get totalRows => items.fold<int>(0, (sum, item) => sum + item.rowsCopied);

  int _count(BatchImportItemStatus status) =>
      items.where((item) => item.status == status).length;
}

/// Prepared execution unit for one file.
class BatchImportFileRequest {
  const BatchImportFileRequest({
    required this.itemId,
    required this.jobId,
    required this.sourcePath,
    required this.targetPath,
    required this.format,
  });

  final String itemId;
  final String jobId;
  final String sourcePath;
  final String targetPath;
  final ImportFormatDefinition format;
}

/// One progress event emitted while a file imports.
class BatchImportFileProgress {
  const BatchImportFileProgress({
    required this.itemId,
    required this.rowsCopied,
    this.tables = const <String>[],
    this.message,
  });

  final String itemId;
  final int rowsCopied;
  final List<String> tables;
  final String? message;
}

/// Boundary that lets the batch controller stay testable without native I/O.
abstract class BatchImportExecutor {
  /// Whether [format] can be imported automatically without a wizard.
  bool supports(ImportFormatDefinition format);

  /// Runs one file into an existing DecentDB database.
  Stream<BatchImportFileProgress> run(BatchImportFileRequest request);

  /// Cooperatively cancels the running file.
  Future<void> cancel(String jobId);
}

/// Expands dropped paths into an ordered, de-duplicated file list.
///
/// Directories are walked recursively (sorted for deterministic ordering) and
/// entries that are not regular files are ignored. Missing paths are kept so
/// the batch can report them as failures instead of silently dropping them.
Future<List<String>> expandBatchImportPaths(Iterable<String> rawPaths) async {
  final seen = <String>{};
  final result = <String>[];
  for (final rawPath in rawPaths) {
    final path = p.normalize(rawPath.trim());
    if (path.isEmpty || !seen.add(path)) {
      continue;
    }
    final entity = FileSystemEntity.typeSync(path);
    if (entity == FileSystemEntityType.directory) {
      final entries = await Directory(path).list(recursive: true).toList();
      entries.sort((a, b) => a.path.compareTo(b.path));
      for (final entry in entries) {
        if (entry is File && seen.add(p.normalize(entry.path))) {
          result.add(p.normalize(entry.path));
        }
      }
      continue;
    }
    result.add(path);
  }
  return result;
}

const Object _unset = Object();
