import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:decentdb/decentdb.dart';

import '../../workspace/infrastructure/native_library_resolver.dart';
import '../domain/import_transform_application.dart';
import '../domain/import_models.dart';
import 'delimited_import_support.dart';
import 'fixed_width_import_support.dart';
import 'har_import_support.dart';
import 'html_import_support.dart';
import 'import_format_registry.dart';
import 'log_import_support.dart';
import 'markdown_table_import_support.dart';
import 'ods_import_support.dart';
import 'spreadsheetml_import_support.dart';
import 'structured_import_support.dart';
import 'type_inference_service.dart';
import 'typed_batch_classification.dart';

class ImportExecutionService {
  ImportExecutionService({
    NativeLibraryResolver? resolver,
    ImportFormatRegistry? registry,
    TypeInferenceService? typeInferenceService,
  }) : _resolver = resolver ?? NativeLibraryResolver(),
       _registry = registry ?? ImportFormatRegistry.instance,
       _typeInferenceService =
           typeInferenceService ?? const TypeInferenceService();

  final NativeLibraryResolver _resolver;
  final ImportFormatRegistry _registry;
  final TypeInferenceService _typeInferenceService;
  final Map<String, _GenericImportOperation> _operations =
      <String, _GenericImportOperation>{};

  Future<String> resolveLibraryPath() {
    return _resolver.resolve();
  }

  Stream<GenericImportUpdate> execute({required GenericImportRequest request}) {
    final existing = _operations[request.jobId];
    if (existing != null) {
      return existing.stream;
    }
    final controller = StreamController<GenericImportUpdate>();
    final operation = _GenericImportOperation(controller: controller);
    _operations[request.jobId] = operation;
    unawaited(_spawnImportWorker(request, operation));
    return controller.stream;
  }

  Future<void> cancel(String jobId) async {
    final operation = _operations[jobId];
    operation?.commandPort?.send('cancel');
  }

  Future<void> _spawnImportWorker(
    GenericImportRequest request,
    _GenericImportOperation operation,
  ) async {
    final libraryPath = await resolveLibraryPath();
    final receivePort = ReceivePort();
    final isolate = await Isolate.spawn<List<Object?>>(
      genericImportWorkerMain,
      <Object?>[receivePort.sendPort, libraryPath, request.toMap()],
    );
    operation.isolate = isolate;
    operation.receivePort = receivePort;
    receivePort.listen((message) async {
      if (message is SendPort) {
        operation.commandPort = message;
        return;
      }
      if (message is! Map<Object?, Object?>) {
        return;
      }
      final update = GenericImportUpdate.fromMap(
        message.map((key, value) => MapEntry(key as String, value)),
      );
      operation.controller.add(update);
      if (update.kind == GenericImportUpdateKind.completed ||
          update.kind == GenericImportUpdateKind.failed ||
          update.kind == GenericImportUpdateKind.cancelled) {
        await operation.dispose();
        _operations.remove(request.jobId);
      }
    });
  }

  MaterializedImportSource materializeRequest(GenericImportRequest request) {
    final format = _registry.forKey(request.formatKey);
    switch (request.formatKey) {
      case ImportFormatKey.csv:
      case ImportFormatKey.tsv:
      case ImportFormatKey.genericDelimited:
        return materializeDelimitedSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.fixedWidth:
        return materializeFixedWidthSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.json:
      case ImportFormatKey.ndjson:
      case ImportFormatKey.xml:
        return materializeStructuredSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.spreadsheetMl:
        return materializeSpreadsheetMlSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.ods:
        return materializeOdsSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.htmlTable:
        return materializeHtmlTableSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.markdownTable:
        return materializeMarkdownTableSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.jsonLogStream:
        return materializeJsonLogStreamSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.delimitedLog:
        return materializeDelimitedLogSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      case ImportFormatKey.har:
        return materializeHarSourceSync(
          sourcePath: request.sourcePath,
          format: format,
          options: request.options,
          typeInferenceService: _typeInferenceService,
        );
      default:
        throw StateError(
          'Format ${request.formatKey.name} does not use the generic execution service.',
        );
    }
  }
}

class _GenericImportOperation {
  _GenericImportOperation({required this.controller});

  final StreamController<GenericImportUpdate> controller;
  Isolate? isolate;
  ReceivePort? receivePort;
  SendPort? commandPort;

  Stream<GenericImportUpdate> get stream => controller.stream;

  Future<void> dispose() async {
    receivePort?.close();
    isolate?.kill(priority: Isolate.immediate);
    await controller.close();
  }
}

@pragma('vm:entry-point')
Future<void> genericImportWorkerMain(List<Object?> bootstrap) async {
  final mainPort = bootstrap[0]! as SendPort;
  final libraryPath = bootstrap[1]! as String;
  final request = GenericImportRequest.fromMap(
    (bootstrap[2]! as Map<Object?, Object?>).map(
      (key, value) => MapEntry(key as String, value),
    ),
  );

  final commandPort = ReceivePort();
  mainPort.send(commandPort.sendPort);

  var cancelled = false;
  late final StreamSubscription<Object?> commandSubscription;
  commandSubscription = commandPort.listen((message) {
    if (message == 'cancel') {
      cancelled = true;
    }
  });

  try {
    final summary = await _runGenericImport(
      request: request,
      libraryPath: libraryPath,
      sendUpdate: (update) => mainPort.send(update.toMap()),
      isCancelled: () => cancelled,
    );
    mainPort.send(
      GenericImportUpdate(
        kind: cancelled
            ? GenericImportUpdateKind.cancelled
            : GenericImportUpdateKind.completed,
        jobId: request.jobId,
        summary: summary,
      ).toMap(),
    );
  } on _GenericImportCancelled catch (error) {
    mainPort.send(
      GenericImportUpdate(
        kind: GenericImportUpdateKind.cancelled,
        jobId: request.jobId,
        summary: error.summary,
        message: error.summary.statusMessage,
      ).toMap(),
    );
  } catch (error) {
    mainPort.send(
      GenericImportUpdate(
        kind: GenericImportUpdateKind.failed,
        jobId: request.jobId,
        message: error.toString(),
      ).toMap(),
    );
  } finally {
    await commandSubscription.cancel();
    commandPort.close();
  }
}

Future<GenericImportSummary> _runGenericImport({
  required GenericImportRequest request,
  required String libraryPath,
  required void Function(GenericImportUpdate update) sendUpdate,
  required bool Function() isCancelled,
}) async {
  final executionService = ImportExecutionService();
  final materialized = executionService.materializeRequest(request);
  final selectedDrafts = request.selectedTables;
  if (selectedDrafts.isEmpty) {
    throw StateError('Select at least one table to import.');
  }
  if (!hasDistinctNames(selectedDrafts.map((table) => table.targetName))) {
    throw StateError('Target table names must be distinct.');
  }

  final targetFile = File(request.targetPath);
  if (request.importIntoExistingTarget) {
    if (!targetFile.existsSync()) {
      throw StateError(
        'Target DecentDB file does not exist: ${request.targetPath}',
      );
    }
  } else {
    targetFile.parent.createSync(recursive: true);
    if (targetFile.existsSync()) {
      if (!request.replaceExistingTarget) {
        throw StateError(
          'Refusing to replace an existing DecentDB file without confirmation: ${request.targetPath}',
        );
      }
      targetFile.deleteSync();
      final walFile = File('${request.targetPath}-wal');
      if (walFile.existsSync()) {
        walFile.deleteSync();
      }
      final shmFile = File('${request.targetPath}-shm');
      if (shmFile.existsSync()) {
        shmFile.deleteSync();
      }
    }
  }

  final warnings = <String>[...materialized.warnings];
  final materializedBySourceId = <String, MaterializedImportTableData>{
    for (final table in materialized.tables) table.sourceId: table,
  };
  final resolvedTables = <_ResolvedImportTable>[];
  for (final draft in selectedDrafts) {
    final source = materializedBySourceId[draft.sourceId];
    if (source == null) {
      throw StateError(
        'Source table `${draft.sourceName}` is no longer available for import.',
      );
    }
    if (!hasDistinctNames(draft.columns.map((column) => column.targetName))) {
      throw StateError(
        'Column names in `${draft.targetName}` must be distinct.',
      );
    }
    final transformed = applyImportTransformPlan(source: source, draft: draft);
    warnings.addAll(transformed.warnings);
    resolvedTables.add(
      _ResolvedImportTable(
        sourceId: draft.sourceId,
        sourceName: draft.sourceName,
        targetName: draft.targetName,
        rows: transformed.rows,
        columns: transformed.columns,
        sourceColumnTargetMap: <String, String>{
          for (final column in draft.columns)
            column.sourceName: column.targetName,
        },
        primaryKeyTargetColumn: _resolveTargetColumnName(
          draft.columns,
          source.primaryKeySourceColumn,
        ),
        pendingParentRelation: source.parentRelation == null
            ? null
            : _PendingResolvedForeignKey(
                parentSourceId: source.parentRelation!.parentSourceId,
                childTargetColumn: _resolveTargetColumnName(
                  draft.columns,
                  source.parentRelation!.childSourceColumn,
                )!,
                parentSourceColumn: source.parentRelation!.parentSourceColumn,
              ),
      ),
    );
  }
  final resolvedBySourceId = <String, _ResolvedImportTable>{
    for (final table in resolvedTables) table.sourceId: table,
  };
  final finalizedTables = <_ResolvedImportTable>[
    for (final table in resolvedTables)
      _finalizeResolvedImportTable(
        table,
        resolvedBySourceId: resolvedBySourceId,
        warnings: warnings,
      ),
  ];
  final orderedTables = _orderResolvedImportTables(finalizedTables);

  final database = Database.open(request.targetPath, libraryPath: libraryPath);
  var transactionOpen = false;
  final rowsCopiedByTable = <String, int>{};
  final updatedByTable = <String, int>{};
  final skippedByTable = <String, int>{};
  final typeInferenceService = const TypeInferenceService();

  try {
    final existingTables = database.schema.listTables().toSet();
    final colliding = orderedTables
        .map((table) => table.targetName)
        .where(existingTables.contains)
        .toList(growable: false);
    final writeMode = request.writeMode;
    if (writeMode == GenericImportWriteMode.create && colliding.isNotEmpty) {
      throw StateError(
        'Target already contains table(s): ${colliding.join(", ")}. Rename them or choose another DecentDB file.',
      );
    }
    if (writeMode == GenericImportWriteMode.upsert &&
        request.upsertKeyColumns.isEmpty) {
      throw StateError(
        'Upsert requires explicit key columns. Set the key columns before importing.',
      );
    }
    for (final key in request.upsertKeyColumns) {
      for (final table in orderedTables) {
        if (!table.columns.any((column) => column.targetName == key)) {
          throw StateError(
            'Upsert key column `$key` is missing from `${table.targetName}`.',
          );
        }
      }
    }

    database.begin();
    transactionOpen = true;

    if (writeMode == GenericImportWriteMode.replace) {
      for (final table in orderedTables.reversed) {
        if (existingTables.contains(table.targetName)) {
          _throwIfCancelled(isCancelled);
          database.execute('DROP TABLE ${_quoteIdentifier(table.targetName)}');
        }
      }
    }

    for (var index = 0; index < orderedTables.length; index++) {
      final table = orderedTables[index];
      _throwIfCancelled(isCancelled);
      final exists = existingTables.contains(table.targetName);
      if (!exists || writeMode == GenericImportWriteMode.replace) {
        database.execute(_buildCreateTableSql(table));
      }
      sendUpdate(
        GenericImportUpdate(
          kind: GenericImportUpdateKind.progress,
          jobId: request.jobId,
          progress: GenericImportProgress(
            jobId: request.jobId,
            currentTable: table.targetName,
            completedTables: index,
            totalTables: orderedTables.length,
            currentTableRowsCopied: 0,
            currentTableRowCount: table.rows.length,
            totalRowsCopied: rowsCopiedByTable.values.fold<int>(
              0,
              (sum, value) => sum + value,
            ),
            message: exists && writeMode != GenericImportWriteMode.replace
                ? 'Using existing table ${table.targetName}.'
                : 'Created table ${table.targetName}.',
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
    }

    for (var index = 0; index < orderedTables.length; index++) {
      final table = orderedTables[index];
      final copyResult = await _copyTableData(
        database: database,
        table: table,
        request: request,
        completedTables: index,
        totalTables: orderedTables.length,
        priorRowsCopied: rowsCopiedByTable.values.fold<int>(
          0,
          (sum, value) => sum + value,
        ),
        sendUpdate: sendUpdate,
        isCancelled: isCancelled,
        typeInferenceService: typeInferenceService,
      );
      rowsCopiedByTable[table.targetName] = copyResult.processed;
      if (copyResult.updated > 0) {
        updatedByTable[table.targetName] = copyResult.updated;
      }
      if (copyResult.skipped > 0) {
        skippedByTable[table.targetName] = copyResult.skipped;
      }
      warnings.addAll(
        table.columns
            .where((column) => column.targetType != column.inferredTargetType)
            .map(
              (column) =>
                  '${table.targetName}.${column.targetName} overrides ${column.inferredTargetType} as ${column.targetType}.',
            ),
      );
    }

    for (final table in orderedTables) {
      if (table.foreignKey == null) {
        continue;
      }
      _throwIfCancelled(isCancelled);
      database.execute(_buildCreateIndexSql(table));
    }

    database.commit();
    transactionOpen = false;
    database.checkpoint();
    return GenericImportSummary(
      jobId: request.jobId,
      sourcePath: request.sourcePath,
      targetPath: request.targetPath,
      formatLabel: materialized.format.label,
      importedTables: orderedTables
          .map((table) => table.targetName)
          .toList(growable: false),
      rowsCopiedByTable: rowsCopiedByTable,
      updatedByTable: updatedByTable,
      skippedByTable: skippedByTable,
      warnings: warnings,
      statusMessage:
          'Imported ${rowsCopiedByTable.values.fold<int>(0, (sum, value) => sum + value)} rows '
          '(${updatedByTable.values.fold<int>(0, (sum, value) => sum + value)} updated, '
          '${skippedByTable.values.fold<int>(0, (sum, value) => sum + value)} skipped) '
          'from ${orderedTables.length} table${orderedTables.length == 1 ? '' : 's'}.',
      rolledBack: false,
    );
  } on _GenericImportCancelledSignal {
    if (transactionOpen) {
      try {
        database.rollback();
      } catch (_) {
        // Best-effort rollback for cancellation.
      }
    }
    final summary = GenericImportSummary(
      jobId: request.jobId,
      sourcePath: request.sourcePath,
      targetPath: request.targetPath,
      formatLabel: materialized.format.label,
      importedTables: rowsCopiedByTable.keys.toList(growable: false),
      rowsCopiedByTable: rowsCopiedByTable,
      updatedByTable: updatedByTable,
      skippedByTable: skippedByTable,
      warnings: warnings,
      statusMessage: 'Import cancelled and rolled back.',
      rolledBack: true,
    );
    throw _GenericImportCancelled(summary);
  } catch (_) {
    if (transactionOpen) {
      try {
        database.rollback();
      } catch (_) {
        // Best-effort rollback on failure.
      }
    }
    rethrow;
  } finally {
    database.close();
  }
}

String _buildCreateIndexSql(_ResolvedImportTable table) {
  final foreignKey = table.foreignKey!;
  final indexName = 'idx_${table.targetName}_${foreignKey.childTargetColumn}';
  return 'CREATE INDEX ${_quoteIdentifier(indexName)} '
      'ON ${_quoteIdentifier(table.targetName)} '
      '(${_quoteIdentifier(foreignKey.childTargetColumn)})';
}

String? _typedBatchSignatureChar(String targetType) =>
    typedBatchSignatureChar(targetType);

/// True when every column in [columns] can be expressed in the typed-batch
/// signature (i/f/t). UUID and BOOLEAN columns are not supported and will
/// cause the caller to fall back to the untyped batch path.
bool _canUseTypedBatch(List<ImportColumnDraft> columns) {
  return canUseTypedBatchForTargets(
    <String>[for (final c in columns) c.targetType],
    containsNulls: <bool>[for (final c in columns) c.containsNulls],
  );
}

class _CopyTableResult {
  const _CopyTableResult({
    required this.inserted,
    required this.updated,
    required this.skipped,
  });

  final int inserted;
  final int updated;
  final int skipped;

  int get processed => inserted + updated + skipped;
}

Future<_CopyTableResult> _copyTableData({
  required Database database,
  required _ResolvedImportTable table,
  required GenericImportRequest request,
  required int completedTables,
  required int totalTables,
  required int priorRowsCopied,
  required void Function(GenericImportUpdate update) sendUpdate,
  required bool Function() isCancelled,
  required TypeInferenceService typeInferenceService,
}) async {
  final mode = request.writeMode;
  final keyColumns = request.upsertKeyColumns;
  final keyMode =
      (mode == GenericImportWriteMode.ignore ||
          mode == GenericImportWriteMode.upsert) &&
      keyColumns.isNotEmpty;
  final existingKeys = keyMode
      ? _loadExistingKeys(database, table.targetName, keyColumns)
      : const <String>{};
  final statement = database.prepare(
    _buildInsertSqlForMode(table, mode, keyColumns),
  );
  final updateStatement = mode == GenericImportWriteMode.upsert && keyMode
      ? database.prepare(_buildUpdateSqlForMode(table, keyColumns))
      : null;

  var inserted = 0;
  var updated = 0;
  var skipped = 0;

  void reportProgress() {
    final processed = inserted + updated + skipped;
    sendUpdate(
      GenericImportUpdate(
        kind: GenericImportUpdateKind.progress,
        jobId: request.jobId,
        progress: GenericImportProgress(
          jobId: request.jobId,
          currentTable: table.targetName,
          completedTables: completedTables,
          totalTables: totalTables,
          currentTableRowsCopied: processed,
          currentTableRowCount: table.rows.length,
          totalRowsCopied: priorRowsCopied + processed,
          message:
              'Imported $processed of ${table.rows.length} row${table.rows.length == 1 ? '' : 's'} into ${table.targetName}.',
        ),
      ),
    );
  }

  try {
    final useTypedBatch =
        !keyMode &&
        _canUseTypedBatch(table.columns) &&
        table.rows.length > 1 &&
        table.columns.length <= 64;
    if (useTypedBatch) {
      final signature = StringBuffer();
      for (final column in table.columns) {
        signature.write(_typedBatchSignatureChar(column.targetType));
      }
      final batch = <List<Object?>>[];
      final flushBatchSize = 256;
      for (final row in table.rows) {
        _throwIfCancelled(isCancelled);
        final values = <Object?>[
          for (final column in table.columns)
            normalizeValueForTypedBatch(
              typeInferenceService.coerceValue(
                row[column.sourceName],
                column.targetType,
              ),
              column.targetType,
            ),
        ];
        batch.add(values);
        inserted++;
        if (batch.length >= flushBatchSize) {
          statement.executeBatchTyped(signature.toString(), batch);
          batch.clear();
        }
        if (inserted == 1 ||
            inserted % genericImportProgressBatchSize == 0 ||
            inserted == table.rows.length) {
          reportProgress();
          await Future<void>.delayed(Duration.zero);
        }
      }
      if (batch.isNotEmpty) {
        statement.executeBatchTyped(signature.toString(), batch);
        batch.clear();
      }
    } else {
      for (final row in table.rows) {
        _throwIfCancelled(isCancelled);
        final values = <Object?>[
          for (final column in table.columns)
            typeInferenceService.coerceValue(
              row[column.sourceName],
              column.targetType,
            ),
        ];
        var isUpdate = false;
        if (keyMode) {
          final targetValues = <String, Object?>{
            for (var index = 0; index < table.columns.length; index++)
              table.columns[index].targetName: values[index],
          };
          final key = jsonEncode(<Object?>[
            for (final keyColumn in keyColumns) targetValues[keyColumn],
          ]);
          if (existingKeys.contains(key)) {
            if (mode == GenericImportWriteMode.ignore) {
              skipped++;
              reportProgress();
              continue;
            }
            isUpdate = true;
          }
        }
        final keyValues = <Object?>[
          if (keyMode)
            for (final keyColumn in keyColumns)
              values[table.columns.indexWhere(
                (column) => column.targetName == keyColumn,
              )],
        ];
        if (isUpdate && updateStatement != null) {
          updateStatement.reset();
          updateStatement.clearBindings();
          updateStatement.bindAll(<Object?>[...values, ...keyValues]);
          updateStatement.execute();
        } else {
          statement.reset();
          statement.clearBindings();
          statement.bindAll(values);
          statement.execute();
        }
        if (isUpdate) {
          updated++;
        } else {
          inserted++;
        }
        final processed = inserted + updated + skipped;
        if (processed == 1 ||
            processed % genericImportProgressBatchSize == 0 ||
            processed == table.rows.length) {
          reportProgress();
          await Future<void>.delayed(Duration.zero);
        }
      }
    }
  } finally {
    statement.dispose();
    updateStatement?.dispose();
  }
  return _CopyTableResult(
    inserted: inserted,
    updated: updated,
    skipped: skipped,
  );
}

String _buildInsertSqlForMode(
  _ResolvedImportTable table,
  GenericImportWriteMode mode,
  List<String> keyColumns,
) {
  final placeholders = <String>[
    for (var index = 0; index < table.columns.length; index++)
      placeholderForTargetType(table.columns[index].targetType, index + 1),
  ];
  return 'INSERT INTO ${_quoteIdentifier(table.targetName)} '
      '(${table.columns.map((column) => _quoteIdentifier(column.targetName)).join(", ")}) '
      'VALUES (${placeholders.join(", ")})';
}

String _buildUpdateSqlForMode(
  _ResolvedImportTable table,
  List<String> keyColumns,
) {
  final assignments = <String>[
    for (var index = 0; index < table.columns.length; index++)
      '${_quoteIdentifier(table.columns[index].targetName)} = '
          '${placeholderForTargetType(table.columns[index].targetType, index + 1)}',
  ];
  final conditions = <String>[
    for (var index = 0; index < keyColumns.length; index++)
      '${_quoteIdentifier(keyColumns[index])} = '
          '${placeholderForTargetType(table.columns.firstWhere((column) => column.targetName == keyColumns[index]).targetType, table.columns.length + index + 1)}',
  ];
  return 'UPDATE ${_quoteIdentifier(table.targetName)} '
      'SET ${assignments.join(', ')} '
      'WHERE ${conditions.join(' AND ')}';
}

Set<String> _loadExistingKeys(
  Database database,
  String tableName,
  List<String> keyColumns,
) {
  if (keyColumns.isEmpty) {
    return const <String>{};
  }
  final rows = database.query(
    'SELECT ${keyColumns.map(_quoteIdentifier).join(', ')} '
    'FROM ${_quoteIdentifier(tableName)}',
  );
  return <String>{for (final row in rows) jsonEncode(row.values)};
}

String _buildCreateTableSql(_ResolvedImportTable table) {
  final columnSql = <String>[
    for (final column in table.columns)
      _buildCreateColumnSql(
        column,
        primaryKeyTargetColumn: table.primaryKeyTargetColumn,
        foreignKey: table.foreignKey,
      ),
  ];
  return 'CREATE TABLE ${_quoteIdentifier(table.targetName)} (${columnSql.join(", ")})';
}

String _buildCreateColumnSql(
  ImportColumnDraft column, {
  required String? primaryKeyTargetColumn,
  required _ResolvedForeignKey? foreignKey,
}) {
  final buffer = StringBuffer(
    '${_quoteIdentifier(column.targetName)} ${column.targetType}',
  );
  if (column.targetName == primaryKeyTargetColumn) {
    buffer.write(' PRIMARY KEY');
  }
  if (foreignKey != null && column.targetName == foreignKey.childTargetColumn) {
    buffer
      ..write(' REFERENCES ${_quoteIdentifier(foreignKey.parentTargetTable)}')
      ..write('(${_quoteIdentifier(foreignKey.parentTargetColumn)})');
  }
  return buffer.toString();
}

String? _resolveTargetColumnName(
  List<ImportColumnDraft> columns,
  String? sourceColumnName,
) {
  if (sourceColumnName == null) {
    return null;
  }
  for (final column in columns) {
    if (column.sourceName == sourceColumnName) {
      return column.targetName;
    }
  }
  throw StateError(
    'Required import column `$sourceColumnName` is no longer available.',
  );
}

_ResolvedImportTable _finalizeResolvedImportTable(
  _ResolvedImportTable table, {
  required Map<String, _ResolvedImportTable> resolvedBySourceId,
  required List<String> warnings,
}) {
  final pending = table.pendingParentRelation;
  if (pending == null) {
    return table;
  }
  final parent = resolvedBySourceId[pending.parentSourceId];
  if (parent == null) {
    warnings.add(
      'Skipping foreign key for ${table.targetName}.${pending.childTargetColumn} because the parent table `${pending.parentSourceId}` is not selected.',
    );
    return table;
  }
  final parentTargetColumn = _resolveTargetColumnName(<ImportColumnDraft>[
    for (final entry in parent.sourceColumnTargetMap.entries)
      ImportColumnDraft(
        sourceName: entry.key,
        targetName: entry.value,
        inferredTargetType: '',
        targetType: '',
        containsNulls: true,
      ),
  ], pending.parentSourceColumn);
  return table.copyWith(
    foreignKey: _ResolvedForeignKey(
      childTargetColumn: pending.childTargetColumn,
      parentTargetTable: parent.targetName,
      parentTargetColumn: parentTargetColumn!,
      parentSourceId: pending.parentSourceId,
    ),
  );
}

List<_ResolvedImportTable> _orderResolvedImportTables(
  List<_ResolvedImportTable> tables,
) {
  final bySourceId = <String, _ResolvedImportTable>{
    for (final table in tables) table.sourceId: table,
  };
  final ordered = <_ResolvedImportTable>[];
  final permanent = <String>{};
  final temporary = <String>{};

  void visit(_ResolvedImportTable table) {
    if (permanent.contains(table.sourceId)) {
      return;
    }
    if (!temporary.add(table.sourceId)) {
      return;
    }
    final parentSourceId = table.foreignKey?.parentSourceId;
    if (parentSourceId != null) {
      final parent = bySourceId[parentSourceId];
      if (parent != null) {
        visit(parent);
      }
    }
    temporary.remove(table.sourceId);
    permanent.add(table.sourceId);
    ordered.add(table);
  }

  for (final table in tables) {
    visit(table);
  }
  return ordered;
}

String _quoteIdentifier(String value) {
  return '"${value.replaceAll('"', '""')}"';
}

void _throwIfCancelled(bool Function() isCancelled) {
  if (isCancelled()) {
    throw const _GenericImportCancelledSignal();
  }
}

class _ResolvedImportTable {
  const _ResolvedImportTable({
    required this.sourceId,
    required this.sourceName,
    required this.targetName,
    required this.rows,
    required this.columns,
    required this.sourceColumnTargetMap,
    this.primaryKeyTargetColumn,
    this.pendingParentRelation,
    this.foreignKey,
  });

  final String sourceId;
  final String sourceName;
  final String targetName;
  final List<Map<String, Object?>> rows;
  final List<ImportColumnDraft> columns;
  final Map<String, String> sourceColumnTargetMap;
  final String? primaryKeyTargetColumn;
  final _PendingResolvedForeignKey? pendingParentRelation;
  final _ResolvedForeignKey? foreignKey;

  _ResolvedImportTable copyWith({_ResolvedForeignKey? foreignKey}) {
    return _ResolvedImportTable(
      sourceId: sourceId,
      sourceName: sourceName,
      targetName: targetName,
      rows: rows,
      columns: columns,
      sourceColumnTargetMap: sourceColumnTargetMap,
      primaryKeyTargetColumn: primaryKeyTargetColumn,
      pendingParentRelation: pendingParentRelation,
      foreignKey: foreignKey ?? this.foreignKey,
    );
  }
}

class _PendingResolvedForeignKey {
  const _PendingResolvedForeignKey({
    required this.parentSourceId,
    required this.childTargetColumn,
    required this.parentSourceColumn,
  });

  final String parentSourceId;
  final String childTargetColumn;
  final String parentSourceColumn;
}

class _ResolvedForeignKey {
  const _ResolvedForeignKey({
    required this.childTargetColumn,
    required this.parentTargetTable,
    required this.parentTargetColumn,
    required this.parentSourceId,
  });

  final String childTargetColumn;
  final String parentTargetTable;
  final String parentTargetColumn;
  final String parentSourceId;
}

class _GenericImportCancelled implements Exception {
  const _GenericImportCancelled(this.summary);

  final GenericImportSummary summary;
}

class _GenericImportCancelledSignal implements Exception {
  const _GenericImportCancelledSignal();
}
