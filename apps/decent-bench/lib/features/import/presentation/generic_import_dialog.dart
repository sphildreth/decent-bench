import 'dart:async';

import 'package:decent_bench/shared/widgets/import_failure_dialog.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../app/logging/app_logger.dart';
import '../../../app/logging/import_log_details.dart';
import '../../workspace/domain/workspace_file_entry.dart';
import '../../workspace/domain/import_target_types.dart';
import '../../workspace/domain/workspace_models.dart';
import '../application/import_sandbox_service.dart';
import '../domain/import_models.dart';
import 'import_transform_editor_dialog.dart';
import '../domain/import_transforms.dart';
import '../domain/import_type_profiles.dart';
import '../domain/transform_presets.dart';
import '../infrastructure/import_type_profile_store.dart';
import '../infrastructure/transform_preset_store.dart';
import '../infrastructure/type_inference_service.dart';
import 'import_sandbox_dialog.dart';
import '../infrastructure/import_execution_service.dart';
import '../infrastructure/import_format_registry.dart';
import '../infrastructure/import_preview_service.dart';
import '../../import_modules/infrastructure/import_module_adapter_dispatcher.dart';
import '../../import_modules/infrastructure/import_module_option_defaults.dart';

const XTypeGroup _decentDbTargetTypeGroup = XTypeGroup(
  label: 'DecentDB database',
  extensions: <String>['ddb'],
);

class GenericImportDialog extends StatefulWidget {
  const GenericImportDialog({
    super.key,
    required this.initialSourcePath,
    required this.initialFormat,
    this.logger,
    this.previewService,
    this.executionService,
    this.replayRequest,
    this.currentSchema,
    this.sandboxService,
    this.profileStore,
    this.transformPresetStore,
  });

  final String initialSourcePath;
  final ImportFormatDefinition initialFormat;
  final AppLogger? logger;
  final ImportPreviewService? previewService;
  final ImportExecutionService? executionService;

  /// When set, the dialog skips inspection and replays this stored request.
  ///
  /// Used by import recipes (ADR-0068). A fresh job id is assigned at run time.
  final GenericImportRequest? replayRequest;

  /// Schema used to report dry-run name conflicts (ADR-0071).
  final SchemaSnapshot? currentSchema;

  /// Injectable for tests.
  final ImportSandboxService? sandboxService;

  /// Injectable for tests; defaults to the user-level profile library.
  final ImportTypeProfileStore? profileStore;

  /// Injectable for tests; defaults to the user-level transform presets.
  final TransformPresetStore? transformPresetStore;

  @override
  State<GenericImportDialog> createState() => _GenericImportDialogState();
}

class _GenericImportDialogState extends State<GenericImportDialog> {
  late final AppLogger _logger = widget.logger ?? const NoOpAppLogger();
  late final ImportPreviewService _previewService =
      widget.previewService ?? ImportPreviewService();
  late final ImportExecutionService _executionService =
      widget.executionService ?? ImportExecutionService();
  late final ImportModuleAdapterDispatcher _adapterDispatcher =
      ImportModuleAdapterDispatcher(
        previewService: _previewService,
        executionService: _executionService,
      );
  late final TextEditingController _sourcePathController =
      TextEditingController(text: widget.initialSourcePath);
  late final TextEditingController _targetPathController =
      TextEditingController();

  GenericImportWizardStep _step = GenericImportWizardStep.source;
  GenericImportJobPhase _phase = GenericImportJobPhase.idle;
  late GenericImportOptions _options;
  GenericImportInspection? _inspection;
  GenericImportProgress? _progress;
  GenericImportSummary? _summary;
  StreamSubscription<GenericImportUpdate>? _importSubscription;
  String? _error;
  List<String> _warnings = <String>[];
  late final ImportTypeProfileStore _profileStore =
      widget.profileStore ?? FileImportTypeProfileStore();
  final TypeInferenceService _typeInferenceService =
      const TypeInferenceService();
  late final TransformPresetStore _transformPresetStore =
      widget.transformPresetStore ?? FileTransformPresetStore();
  ImportTypeProfileLibrary _profileLibrary = ImportTypeProfileLibrary.empty;
  TransformPresetLibrary _transformPresetLibrary = TransformPresetLibrary.empty;
  String? _activeProfileId;
  bool _importIntoExistingTarget = false;
  bool _replaceExistingTarget = true;
  GenericImportWriteMode _writeMode = GenericImportWriteMode.append;
  final TextEditingController _upsertKeysController = TextEditingController();
  String? _focusedTableId;
  String? _lastSuggestedTargetPath;
  String? _shownFailureMessage;
  GenericImportRequest? _lastRunRequest;

  int _durationToNanos(Duration duration) => duration.inMicroseconds * 1000;

  void _logInfo(
    String operation,
    String message, {
    String? databasePath,
    int? rowCount,
    int? elapsedNanos,
    Map<String, Object?>? details,
  }) {
    _logger.info(
      category: 'import.generic',
      operation: operation,
      message: message,
      databasePath: databasePath,
      rowCount: rowCount,
      elapsedNanos: elapsedNanos,
      details: details,
    );
  }

  void _logWarning(
    String operation,
    String message, {
    String? databasePath,
    int? rowCount,
    int? elapsedNanos,
    Map<String, Object?>? details,
    Object? error,
    StackTrace? stackTrace,
  }) {
    _logger.warning(
      category: 'import.generic',
      operation: operation,
      message: message,
      databasePath: databasePath,
      rowCount: rowCount,
      elapsedNanos: elapsedNanos,
      details: details,
      error: error,
      stackTrace: stackTrace,
    );
  }

  void _logError(
    String operation,
    String message, {
    String? databasePath,
    int? rowCount,
    int? elapsedNanos,
    Map<String, Object?>? details,
    Object? error,
    StackTrace? stackTrace,
  }) {
    _logger.error(
      category: 'import.generic',
      operation: operation,
      message: message,
      databasePath: databasePath,
      rowCount: rowCount,
      elapsedNanos: elapsedNanos,
      details: details,
      error: error,
      stackTrace: stackTrace,
    );
  }

  @override
  void initState() {
    super.initState();
    _options = defaultGenericImportOptionsForModule(widget.initialFormat.key);
    unawaited(_loadTypeProfiles());
    unawaited(_loadTransformPresets());
    final replay = widget.replayRequest;
    if (replay != null) {
      _options = replay.options;
      _sourcePathController.text = replay.sourcePath;
      _targetPathController.text = replay.targetPath;
      _importIntoExistingTarget = replay.importIntoExistingTarget;
      _replaceExistingTarget = replay.replaceExistingTarget;
      _writeMode = replay.writeMode == GenericImportWriteMode.create
          ? GenericImportWriteMode.append
          : replay.writeMode;
      _upsertKeysController.text = replay.upsertKeyColumns.join(', ');
      _inspection = GenericImportInspection(
        sourcePath: replay.sourcePath,
        format: widget.initialFormat,
        options: replay.options,
        tables: replay.tables,
        warnings: const <String>[],
      );
      _step = GenericImportWizardStep.execute;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_runImport());
        }
      });
      return;
    }
    _syncSuggestedTargetPath(widget.initialSourcePath);
    unawaited(_inspectSource());
  }

  @override
  void dispose() {
    _upsertKeysController.dispose();
    unawaited(_importSubscription?.cancel());
    _sourcePathController.dispose();
    _targetPathController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _maybeShowFailureDialog();
    return AlertDialog(
      title: Text('${widget.initialFormat.label} Import Wizard'),
      content: SizedBox(
        width: 1080,
        height: 720,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildStepHeader(),
            const SizedBox(height: 16),
            if (_error != null) ...<Widget>[
              _Banner(
                color: Theme.of(context).colorScheme.errorContainer,
                icon: Icons.error_outline_rounded,
                text: _error!,
              ),
              const SizedBox(height: 12),
            ],
            if (_warnings.isNotEmpty &&
                _step != GenericImportWizardStep.summary) ...<Widget>[
              _Banner(
                color: Theme.of(context).colorScheme.tertiaryContainer,
                icon: Icons.warning_amber_rounded,
                text: _warnings.join('\n'),
              ),
              const SizedBox(height: 12),
            ],
            Expanded(child: _buildStepBody()),
          ],
        ),
      ),
      actions: _buildActions(context),
    );
  }

  void _maybeShowFailureDialog() {
    if (_phase != GenericImportJobPhase.failed ||
        _step != GenericImportWizardStep.summary ||
        _error == null) {
      _shownFailureMessage = null;
      return;
    }
    if (_shownFailureMessage == _error) {
      return;
    }
    _shownFailureMessage = _error;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _error == null) {
        return;
      }
      showImportFailureDialog(
        context: context,
        title: '${widget.initialFormat.label} import failed',
        message: _error!,
        onAcknowledged: () {
          if (mounted) {
            Navigator.of(context).pop();
          }
        },
      );
    });
  }

  Widget _buildStepHeader() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: <Widget>[
        for (final step in GenericImportWizardStep.values)
          ChoiceChip(
            label: Text(_stepLabel(step)),
            selected: _step == step,
            onSelected: (selected) {
              if (!selected) {
                return;
              }
              setState(() {
                _step = step;
              });
            },
          ),
        Chip(label: Text('Phase: ${_phase.name}')),
      ],
    );
  }

  Widget _buildStepBody() {
    return switch (_step) {
      GenericImportWizardStep.source => _buildSourceStep(),
      GenericImportWizardStep.target => _buildTargetStep(),
      GenericImportWizardStep.preview => _buildPreviewStep(),
      GenericImportWizardStep.transforms => _buildTransformsStep(),
      GenericImportWizardStep.execute => _buildExecuteStep(),
      GenericImportWizardStep.summary => _buildSummaryStep(),
    };
  }

  Widget _buildSourceStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Confirm the source file and review the detected import family before loading a preview.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _sourcePathController,
                decoration: const InputDecoration(
                  labelText: 'Source path',
                  hintText: '/tmp/source.csv',
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.tonal(
              onPressed: _browseSourceFile,
              child: const Text('Browse'),
            ),
            const SizedBox(width: 12),
            FilledButton(
              onPressed: _phase == GenericImportJobPhase.inspecting
                  ? null
                  : _inspectSource,
              child: Text(
                _phase == GenericImportJobPhase.inspecting
                    ? 'Inspecting...'
                    : 'Load Preview',
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card.outlined(
          child: ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(widget.initialFormat.label),
            subtitle: Text(widget.initialFormat.description),
          ),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: _inspection == null
              ? const _EmptyState(
                  title: 'No preview loaded yet',
                  message: 'Load the source preview to inspect tables, inferred columns, and row samples.',
                )
              : _buildInspectionOverview(),
        ),
      ],
    );
  }

  Widget _buildInspectionOverview() {
    final inspection = _inspection;
    if (inspection == null) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (inspection.explanation != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(inspection.explanation!),
          ),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: <Widget>[
            Chip(label: Text('Tables: ${inspection.tables.length}')),
            Chip(
              label: Text(
                'Rows: ${inspection.tables.fold<int>(0, (sum, table) => sum + table.rowCount)}',
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
            ),
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: inspection.tables.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final table = inspection.tables[index];
                return ListTile(
                  title: Text(table.targetName),
                  subtitle: Text(
                    '${table.rowCount} rows • ${table.columns.length} columns${table.description == null ? '' : ' • ${table.description}'}',
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTargetStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Choose whether to create a new DecentDB file or import into an existing target.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        SegmentedButton<bool>(
          segments: const <ButtonSegment<bool>>[
            ButtonSegment<bool>(value: false, label: Text('Create New')),
            ButtonSegment<bool>(value: true, label: Text('Use Existing')),
          ],
          selected: <bool>{_importIntoExistingTarget},
          onSelectionChanged: (selection) {
            setState(() {
              _importIntoExistingTarget = selection.first;
              _replaceExistingTarget = !_importIntoExistingTarget;
            });
          },
        ),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _targetPathController,
                decoration: InputDecoration(
                  labelText: _importIntoExistingTarget
                      ? 'Existing DecentDB target'
                      : 'New DecentDB target',
                  hintText: '/tmp/workspace.ddb',
                ),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.tonal(
              onPressed: () => _browseTarget(_importIntoExistingTarget),
              child: const Text('Browse'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Replace existing file when creating a new target'),
          subtitle: const Text(
            'Disable this to require a fresh target path if the file already exists.',
          ),
          value: _replaceExistingTarget,
          onChanged: _importIntoExistingTarget
              ? null
              : (value) {
                  setState(() {
                    _replaceExistingTarget = value;
                  });
                },
        ),
        if (_importIntoExistingTarget) ...<Widget>[
          const Divider(height: 24),
          SizedBox(
            width: 280,
            child: DropdownButtonFormField<GenericImportWriteMode>(
              key: ValueKey<String>('import.writeMode.${_writeMode.name}'),
              initialValue: _writeMode,
              decoration: const InputDecoration(
                labelText: 'When tables already exist',
                helperText:
                    'Append keeps rows, Replace recreates tables, Ignore skips '
                    'existing keys, Upsert updates them.',
                helperMaxLines: 2,
              ),
              items: const <DropdownMenuItem<GenericImportWriteMode>>[
                DropdownMenuItem<GenericImportWriteMode>(
                  value: GenericImportWriteMode.append,
                  child: Text('Append'),
                ),
                DropdownMenuItem<GenericImportWriteMode>(
                  value: GenericImportWriteMode.replace,
                  child: Text('Replace'),
                ),
                DropdownMenuItem<GenericImportWriteMode>(
                  value: GenericImportWriteMode.ignore,
                  child: Text('Ignore duplicates'),
                ),
                DropdownMenuItem<GenericImportWriteMode>(
                  value: GenericImportWriteMode.upsert,
                  child: Text('Upsert'),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _writeMode = value);
                }
              },
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _upsertKeysController,
            decoration: const InputDecoration(
              labelText: 'Key columns (comma separated)',
              hintText: 'id, tenant_id',
              helperText:
                  'Required for Upsert. Ignore uses them when provided.',
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPreviewStep() {
    final inspection = _inspection;
    if (inspection == null) {
      return const _EmptyState(
        title: 'Preview unavailable',
        message: 'Load the source first to inspect import options.',
      );
    }
    return Row(
      children: <Widget>[
        SizedBox(width: 320, child: _buildOptionsCard()),
        const SizedBox(width: 16),
        Expanded(child: _buildTablePreviewCard()),
      ],
    );
  }

  Widget _buildOptionsCard() {
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: ListView(
          children: <Widget>[
            Text(
              'Preview Options',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            if (_supportsDelimitedOptions) ...<Widget>[
              DropdownButtonFormField<String>(
                initialValue: _options.delimiter,
                decoration: const InputDecoration(labelText: 'Delimiter'),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem(value: ',', child: Text('Comma (, )')),
                  DropdownMenuItem(value: '\t', child: Text('Tab (\\t)')),
                  DropdownMenuItem(value: ';', child: Text('Semicolon (;)')),
                  DropdownMenuItem(value: '|', child: Text('Pipe (|)')),
                ],
                onChanged: (value) {
                  if (value == null) {
                    return;
                  }
                  setState(() {
                    _options = _options.copyWith(delimiter: value);
                  });
                },
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _options.headerRow,
                onChanged: (value) {
                  if (value == null) {
                    return;
                  }
                  setState(() {
                    _options = _options.copyWith(headerRow: value);
                  });
                },
                title: const Text('Treat the first row as headers'),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<DelimitedMalformedRowStrategy>(
                initialValue: _options.malformedRowStrategy,
                decoration: const InputDecoration(labelText: 'Malformed rows'),
                items: DelimitedMalformedRowStrategy.values
                    .map(
                      (
                        strategy,
                      ) => DropdownMenuItem<DelimitedMalformedRowStrategy>(
                        value: strategy,
                        child: Text(
                          strategy ==
                                  DelimitedMalformedRowStrategy.padOrTruncate
                              ? 'Pad / truncate'
                              : 'Skip row',
                        ),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (value) {
                  if (value == null) {
                    return;
                  }
                  setState(() {
                    _options = _options.copyWith(malformedRowStrategy: value);
                  });
                },
              ),
              const SizedBox(height: 12),
            ],
            if (_supportsStructuredOptions) ...<Widget>[
              DropdownButtonFormField<StructuredImportStrategy>(
                initialValue: _options.structuredStrategy,
                decoration: const InputDecoration(
                  labelText: 'Structure strategy',
                ),
                items: const <DropdownMenuItem<StructuredImportStrategy>>[
                  DropdownMenuItem(
                    value: StructuredImportStrategy.flatten,
                    child: Text('Flatten to one table'),
                  ),
                  DropdownMenuItem(
                    value: StructuredImportStrategy.normalize,
                    child: Text('Normalize child tables'),
                  ),
                ],
                onChanged: (value) {
                  if (value == null) {
                    return;
                  }
                  setState(() {
                    _options = _options.copyWith(structuredStrategy: value);
                  });
                },
              ),
              const SizedBox(height: 12),
            ],
            DropdownButtonFormField<GenericImportEncoding>(
              initialValue: _options.encoding,
              decoration: const InputDecoration(labelText: 'Encoding'),
              items: GenericImportEncoding.values
                  .map(
                    (encoding) => DropdownMenuItem<GenericImportEncoding>(
                      value: encoding,
                      child: Text(encoding.name),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (value) {
                if (value == null) {
                  return;
                }
                setState(() {
                  _options = _options.copyWith(encoding: value);
                });
              },
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _phase == GenericImportJobPhase.inspecting
                  ? null
                  : _inspectSource,
              child: const Text('Reload Preview'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTablePreviewCard() {
    final inspection = _inspection;
    if (inspection == null || inspection.tables.isEmpty) {
      return const _EmptyState(
        title: 'No tables detected',
        message: 'Adjust the preview options or choose another source file.',
      );
    }
    final focused = _focusedTable(inspection);
    return Card.outlined(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            DropdownButtonFormField<String>(
              initialValue: focused.sourceId,
              decoration: const InputDecoration(labelText: 'Preview table'),
              items: inspection.tables
                  .map(
                    (table) => DropdownMenuItem<String>(
                      value: table.sourceId,
                      child: Text(table.targetName),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (value) {
                if (value == null) {
                  return;
                }
                setState(() {
                  _focusedTableId = value;
                });
              },
            ),
            const SizedBox(height: 16),
            Text(
              focused.description ?? 'Preview rows',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: focused.previewRows.isEmpty
                  ? const _EmptyState(
                      title: 'No preview rows',
                      message: 'The source did not produce any rows for the selected table.',
                    )
                  : _PreviewGrid(rows: focused.previewRows),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransformsStep() {
    final inspection = _inspection;
    if (inspection == null || inspection.tables.isEmpty) {
      return const _EmptyState(
        title: 'Transforms unavailable',
        message: 'Load a source preview first.',
      );
    }
    final focused = _focusedTable(inspection);
    return Row(
      children: <Widget>[
        SizedBox(
          width: 320,
          child: Card.outlined(
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: inspection.tables.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final table = inspection.tables[index];
                return CheckboxListTile(
                  value: table.selected,
                  onChanged: (value) {
                    if (value == null) {
                      return;
                    }
                    _updateTable(table.copyWith(selected: value));
                  },
                  title: Text(table.targetName),
                  subtitle: Text('${table.rowCount} rows'),
                  controlAffinity: ListTileControlAffinity.leading,
                  secondary: IconButton(
                    onPressed: () {
                      setState(() {
                        _focusedTableId = table.sourceId;
                      });
                    },
                    icon: const Icon(Icons.visibility_outlined),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Card.outlined(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      SizedBox(
                        width: 300,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey<String>(
                            'import.profile.${_activeProfileId ?? 'none'}.${_profileLibrary.profiles.length}',
                          ),
                          initialValue: _activeProfileId,
                          decoration: const InputDecoration(
                            labelText: 'Type profile',
                            helperText:
                                'Apply saved column-type rules to this source.',
                          ),
                          items: <DropdownMenuItem<String>>[
                            const DropdownMenuItem<String>(
                              value: null,
                              child: Text('No profile'),
                            ),
                            for (final profile in _profileLibrary.profiles)
                              DropdownMenuItem<String>(
                                value: profile.id,
                                child: Text(profile.name),
                              ),
                          ],
                          onChanged: _applySelectedProfile,
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _inspection == null
                            ? null
                            : _saveCurrentTypesAsProfile,
                        icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                        label: const Text('Save as profile'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _editTransforms(focused),
                        icon: const Icon(Icons.tune_outlined, size: 18),
                        label: Text(
                          'Transforms: ${_transformSummary(focused.transformPlan)}',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: TextEditingController(text: focused.targetName),
                    onChanged: (value) {
                      _updateTable(focused.copyWith(targetName: value));
                    },
                    decoration: const InputDecoration(
                      labelText: 'Target table name',
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: ListView.separated(
                      itemCount: focused.columns.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final column = focused.columns[index];
                        return Row(
                          children: <Widget>[
                            Expanded(
                              child: TextField(
                                controller: TextEditingController(
                                  text: column.targetName,
                                ),
                                onChanged: (value) {
                                  final columns = List<ImportColumnDraft>.from(
                                    focused.columns,
                                  );
                                  columns[index] = column.copyWith(
                                    targetName: value,
                                  );
                                  _updateTable(
                                    focused.copyWith(columns: columns),
                                  );
                                },
                                decoration: InputDecoration(
                                  labelText: column.sourceName,
                                  helperText: _columnInferenceHelper(column),
                                  helperMaxLines: 2,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            SizedBox(
                              width: 200,
                              child: DropdownButtonFormField<String>(
                                initialValue: column.targetType,
                                decoration: const InputDecoration(
                                  labelText: 'Target type',
                                ),
                                items:
                                    <String>{
                                          ...decentDbImportTargetTypes,
                                          column.targetType,
                                          column.inferredTargetType,
                                        }
                                        .map(
                                          (type) => DropdownMenuItem<String>(
                                            value: type,
                                            child: Text(type),
                                          ),
                                        )
                                        .toList(growable: false),
                                onChanged: (value) {
                                  if (value == null) {
                                    return;
                                  }
                                  final columns = List<ImportColumnDraft>.from(
                                    focused.columns,
                                  );
                                  columns[index] = column.copyWith(
                                    targetType: value,
                                  );
                                  _updateTable(
                                    focused.copyWith(columns: columns),
                                  );
                                },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildExecuteStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          'Run the import in the background. The target file stays transactional where possible, and cancellation rolls back the current job.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        Card.outlined(
          child: ListTile(
            title: Text(_progress?.message ?? 'Ready to import'),
            subtitle: Text(
              _progress == null
                  ? 'No active import job.'
                  : '${_progress!.currentTableRowsCopied}/${_progress!.currentTableRowCount} rows in ${_progress!.currentTable}',
            ),
            trailing:
                _phase == GenericImportJobPhase.running ||
                    _phase == GenericImportJobPhase.cancelling
                ? const CircularProgressIndicator()
                : const Icon(Icons.play_circle_outline_rounded),
          ),
        ),
        const SizedBox(height: 16),
        Expanded(
          child: _inspection == null
              ? const _EmptyState(
                  title: 'Nothing queued',
                  message: 'Preview a source and choose a target before running the import.',
                )
              : ListView(
                  children: <Widget>[
                    for (final table in _inspection!.tables.where(
                      (table) => table.selected,
                    ))
                      ListTile(
                        title: Text(table.targetName),
                        subtitle: Text(
                          '${table.rowCount} rows • ${table.columns.length} columns',
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _buildSummaryStep() {
    if (_summary == null) {
      return _EmptyState(
        title: _phase == GenericImportJobPhase.failed
            ? 'Import failed'
            : _phase == GenericImportJobPhase.cancelled
            ? 'Import cancelled'
            : 'No summary yet',
        message:
            _error ??
            (_phase == GenericImportJobPhase.cancelled
                ? 'The import was cancelled before a summary was produced.'
                : 'Run the import to populate the summary view.'),
      );
    }
    return ListView(
      children: <Widget>[
        ListTile(
          title: const Text('Status'),
          subtitle: Text(_summary!.statusMessage),
        ),
        ListTile(
          title: const Text('Target DecentDB'),
          subtitle: Text(_summary!.targetPath),
        ),
        ListTile(
          title: const Text('Source format'),
          subtitle: Text(_summary!.formatLabel),
        ),
        for (final entry in _summary!.rowsCopiedByTable.entries)
          ListTile(
            title: Text(entry.key),
            subtitle: Text(
              '${entry.value} rows processed'
              '${_summary!.updatedByTable[entry.key] == null ? '' : ', ${_summary!.updatedByTable[entry.key]} updated'}'
              '${_summary!.skippedByTable[entry.key] == null ? '' : ', ${_summary!.skippedByTable[entry.key]} skipped'}',
            ),
          ),
        if (_summary!.warnings.isNotEmpty) ...<Widget>[
          const Divider(height: 32),
          Text('Warnings', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final warning in _summary!.warnings)
            ListTile(
              leading: const Icon(Icons.warning_amber_rounded),
              title: Text(warning),
            ),
        ],
      ],
    );
  }

  List<Widget> _buildActions(BuildContext context) {
    final isBusy =
        _phase == GenericImportJobPhase.inspecting ||
        _phase == GenericImportJobPhase.running ||
        _phase == GenericImportJobPhase.cancelling;
    return <Widget>[
      TextButton(
        onPressed: isBusy
            ? null
            : () {
                if (_summary != null) {
                  Navigator.of(context).pop(
                    GenericImportDialogResult(
                      targetPath: _summary!.targetPath,
                      summary: _summary!,
                      request: _lastRunRequest,
                    ),
                  );
                  return;
                }
                Navigator.of(context).pop();
              },
        child: Text(_summary == null ? 'Close' : 'Done'),
      ),
      if (_summary != null && !_summary!.rolledBack)
        TextButton.icon(
          onPressed: isBusy
              ? null
              : () {
                  Navigator.of(context).pop(
                    GenericImportDialogResult(
                      targetPath: _summary!.targetPath,
                      summary: _summary!,
                      runQualityAfterImport: true,
                      request: _lastRunRequest,
                    ),
                  );
                },
          icon: const Icon(Icons.fact_check_outlined),
          label: const Text('Run Quality Profile'),
        ),
      if (_step == GenericImportWizardStep.execute &&
          _phase == GenericImportJobPhase.idle)
        TextButton.icon(
          onPressed: isBusy ? null : _dryRun,
          icon: const Icon(Icons.science_outlined),
          label: const Text('Dry Run'),
        ),
      if (_step != GenericImportWizardStep.source)
        TextButton(
          onPressed: isBusy
              ? null
              : () {
                  setState(() {
                    _step = GenericImportWizardStep.values[_step.index - 1];
                  });
                },
          child: const Text('Back'),
        ),
      if (_step == GenericImportWizardStep.execute &&
          (_phase == GenericImportJobPhase.running ||
              _phase == GenericImportJobPhase.cancelling))
        FilledButton.tonal(
          onPressed: _phase == GenericImportJobPhase.cancelling
              ? null
              : _cancelImport,
          child: Text(
            _phase == GenericImportJobPhase.cancelling
                ? 'Cancelling...'
                : 'Cancel Import',
          ),
        )
      else
        FilledButton(
          onPressed: isBusy ? null : _handlePrimaryAction,
          child: Text(_primaryActionLabel),
        ),
    ];
  }

  String get _primaryActionLabel {
    return switch (_step) {
      GenericImportWizardStep.source => 'Next',
      GenericImportWizardStep.target => 'Next',
      GenericImportWizardStep.preview => 'Next',
      GenericImportWizardStep.transforms => 'Next',
      GenericImportWizardStep.execute => 'Run Import',
      GenericImportWizardStep.summary => _summary == null ? 'Close' : 'Done',
    };
  }

  Future<void> _handlePrimaryAction() async {
    switch (_step) {
      case GenericImportWizardStep.source:
        if (_inspection == null) {
          await _inspectSource();
        }
        if (_inspection != null && mounted) {
          setState(() {
            _step = GenericImportWizardStep.target;
          });
        }
        break;
      case GenericImportWizardStep.target:
        if (_targetPathController.text.trim().isEmpty) {
          setState(() {
            _error = 'Choose a DecentDB target before continuing.';
          });
          return;
        }
        final targetError = validateDecentDbTargetPath(
          _targetPathController.text,
        );
        if (targetError != null) {
          setState(() {
            _error = targetError;
          });
          return;
        }
        setState(() {
          _step = GenericImportWizardStep.preview;
        });
        break;
      case GenericImportWizardStep.preview:
        setState(() {
          _step = GenericImportWizardStep.transforms;
        });
        break;
      case GenericImportWizardStep.transforms:
        if (_inspection == null ||
            _inspection!.tables.where((table) => table.selected).isEmpty) {
          setState(() {
            _error = 'Select at least one table before running the import.';
          });
          return;
        }
        setState(() {
          _step = GenericImportWizardStep.execute;
        });
        break;
      case GenericImportWizardStep.execute:
        await _runImport();
        break;
      case GenericImportWizardStep.summary:
        if (!mounted) {
          return;
        }
        if (_summary == null) {
          Navigator.of(context).pop();
          return;
        }
        Navigator.of(context).pop(
          GenericImportDialogResult(
            targetPath: _summary!.targetPath,
            summary: _summary!,
            request: _lastRunRequest,
          ),
        );
        break;
    }
  }

  Future<void> _browseSourceFile() async {
    final file = await openFile(
      acceptedTypeGroups: <XTypeGroup>[_genericImportSourceTypeGroup()],
    );
    if (file == null) {
      return;
    }
    _sourcePathController.text = file.path;
    await _inspectSource();
  }

  XTypeGroup _genericImportSourceTypeGroup() {
    return XTypeGroup(
      label: 'Import source',
      extensions: ImportFormatRegistry.instance.formats
          .where((format) => format.launchesGenericWizard)
          .expand((format) => format.extensions)
          .map((extension) {
            return extension.startsWith('.')
                ? extension.substring(1)
                : extension;
          })
          .toList(growable: false),
    );
  }

  Future<void> _browseTarget(bool existing) async {
    if (existing) {
      final file = await openFile(
        acceptedTypeGroups: const <XTypeGroup>[_decentDbTargetTypeGroup],
      );
      if (file != null) {
        _targetPathController.text = file.path;
      }
      return;
    }
    final suggestedTargetPath = _resolvedNewTargetPath();
    final location = await getSaveLocation(
      acceptedTypeGroups: const <XTypeGroup>[_decentDbTargetTypeGroup],
      initialDirectory: p.dirname(suggestedTargetPath),
      suggestedName: p.basename(suggestedTargetPath),
    );
    if (location != null) {
      _targetPathController.text = location.path;
    }
  }

  Future<void> _inspectSource() async {
    final stopwatch = Stopwatch()..start();
    final sourcePath = _sourcePathController.text.trim();
    if (sourcePath.isEmpty) {
      setState(() {
        _error = 'Choose a source file to continue.';
      });
      return;
    }
    setState(() {
      _phase = GenericImportJobPhase.inspecting;
      _error = null;
      _warnings = <String>[];
    });
    try {
      final inspection = await _adapterDispatcher.inspectGeneric(
        sourcePath: sourcePath,
        format: widget.initialFormat,
        options: _options,
      );
      final details = buildImportInspectionLogDetails(
        sourcePath: inspection.sourcePath,
        tableCount: inspection.tables.length,
        warnings: inspection.warnings,
        extra: <String, Object?>{
          'format_key': widget.initialFormat.key.name,
          'format_label': widget.initialFormat.label,
          if (inspection.explanation != null)
            'explanation': inspection.explanation,
        },
      );
      _logInfo(
        'inspect_generic_import_source',
        'Loaded generic import inspection.',
        elapsedNanos: _durationToNanos(stopwatch.elapsed),
        details: details,
      );
      if (inspection.warnings.isNotEmpty) {
        _logWarning(
          'inspect_generic_import_source_warnings',
          'Generic import inspection produced warnings.',
          elapsedNanos: _durationToNanos(stopwatch.elapsed),
          details: details,
        );
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _syncSuggestedTargetPath(inspection.sourcePath);
        _inspection = inspection;
        _warnings = inspection.warnings;
        _phase = GenericImportJobPhase.ready;
        _focusedTableId = inspection.tables.isEmpty
            ? null
            : inspection.tables.first.sourceId;
      });
    } catch (error) {
      _logError(
        'inspect_generic_import_source',
        'Generic import inspection failed.',
        elapsedNanos: _durationToNanos(stopwatch.elapsed),
        error: error,
        details: <String, Object?>{
          'source_path': sourcePath,
          'format_key': widget.initialFormat.key.name,
          'format_label': widget.initialFormat.label,
        },
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = GenericImportJobPhase.failed;
        _error = '$error';
      });
    }
  }

  String _resolvedNewTargetPath() {
    final currentTarget = _targetPathController.text.trim();
    if (currentTarget.isNotEmpty) {
      return currentTarget;
    }
    return suggestNewDecentDbTargetPath(_sourcePathController.text.trim());
  }

  void _syncSuggestedTargetPath(String sourcePath) {
    final suggestedTargetPath = suggestNewDecentDbTargetPath(sourcePath);
    final currentTarget = _targetPathController.text.trim();
    if (currentTarget.isEmpty || currentTarget == _lastSuggestedTargetPath) {
      _targetPathController.text = suggestedTargetPath;
    }
    _lastSuggestedTargetPath = suggestedTargetPath;
  }

  GenericImportRequest? _buildRequest() {
    final inspection = _inspection;
    if (inspection == null) {
      return null;
    }
    return GenericImportRequest(
      jobId: DateTime.now().microsecondsSinceEpoch.toString(),
      sourcePath: _sourcePathController.text.trim(),
      targetPath: _targetPathController.text.trim(),
      importIntoExistingTarget: _importIntoExistingTarget,
      replaceExistingTarget: _replaceExistingTarget,
      formatKey: widget.replayRequest?.formatKey ?? widget.initialFormat.key,
      options: _options,
      tables: inspection.tables,
      writeMode: _importIntoExistingTarget
          ? _writeMode
          : GenericImportWriteMode.create,
      upsertKeyColumns: _upsertKeysController.text
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toList(growable: false),
    );
  }

  Future<void> _dryRun() async {
    final request = _buildRequest();
    if (request == null) {
      setState(() {
        _error = 'Preview the source before running a dry run.';
      });
      return;
    }
    final apply = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => ImportSandboxDialog(
        request: request,
        currentSchema: widget.currentSchema ?? SchemaSnapshot.empty(),
        service: widget.sandboxService,
      ),
    );
    if (apply == true && mounted) {
      await _runImport();
    }
  }

  Future<void> _runImport() async {
    final stopwatch = Stopwatch()..start();
    final inspection = _inspection;
    if (inspection == null) {
      setState(() {
        _error = 'Preview the source before running the import.';
      });
      return;
    }
    final request = _buildRequest();
    if (request == null) {
      setState(() {
        _error = 'Preview the source before running the import.';
      });
      return;
    }
    _lastRunRequest = request;
    await _importSubscription?.cancel();
    setState(() {
      _phase = GenericImportJobPhase.running;
      _progress = null;
      _summary = null;
      _error = null;
    });
    _logInfo(
      'run_generic_import',
      'Starting generic import.',
      details: buildGenericImportRequestLogDetails(
        request: request,
        formatLabel: widget.initialFormat.label,
      ),
    );
    _importSubscription = _adapterDispatcher
        .executeGeneric(request: request)
        .listen((update) {
          switch (update.kind) {
            case GenericImportUpdateKind.progress:
              if (!mounted) {
                return;
              }
              setState(() {
                _phase = GenericImportJobPhase.running;
                _progress = update.progress;
              });
            case GenericImportUpdateKind.completed:
              final summary = update.summary;
              _logInfo(
                'run_generic_import',
                'Generic import completed.',
                databasePath: summary?.targetPath,
                rowCount: summary?.totalRowsCopied,
                elapsedNanos: _durationToNanos(stopwatch.elapsed),
                details: summary == null
                    ? <String, Object?>{
                        'job_id': update.jobId,
                        'format_label': widget.initialFormat.label,
                      }
                    : buildGenericImportSummaryLogDetails(summary),
              );
              if (summary != null && summary.warnings.isNotEmpty) {
                _logWarning(
                  'run_generic_import_warnings',
                  'Generic import completed with warnings.',
                  databasePath: summary.targetPath,
                  rowCount: summary.totalRowsCopied,
                  elapsedNanos: _durationToNanos(stopwatch.elapsed),
                  details: buildGenericImportSummaryLogDetails(summary),
                );
              }
              if (!mounted) {
                return;
              }
              setState(() {
                _phase = GenericImportJobPhase.completed;
                _summary = summary;
                _step = GenericImportWizardStep.summary;
              });
            case GenericImportUpdateKind.cancelled:
              final summary = update.summary;
              _logWarning(
                'run_generic_import',
                'Generic import was cancelled.',
                databasePath: summary?.targetPath,
                rowCount: summary?.totalRowsCopied,
                elapsedNanos: _durationToNanos(stopwatch.elapsed),
                details: summary == null
                    ? <String, Object?>{
                        'job_id': update.jobId,
                        'format_label': widget.initialFormat.label,
                      }
                    : buildGenericImportSummaryLogDetails(summary),
              );
              if (!mounted) {
                return;
              }
              setState(() {
                _phase = GenericImportJobPhase.cancelled;
                _summary = summary;
                _step = GenericImportWizardStep.summary;
              });
            case GenericImportUpdateKind.failed:
              final message = update.message ?? 'The import failed.';
              _logError(
                'run_generic_import',
                'Generic import failed.',
                elapsedNanos: _durationToNanos(stopwatch.elapsed),
                details: <String, Object?>{
                  'job_id': update.jobId,
                  'source_path': request.sourcePath,
                  'target_path': request.targetPath,
                  'format_key': request.formatKey.name,
                  'format_label': widget.initialFormat.label,
                  'selected_table_count': request.selectedTables.length,
                  'message': message,
                },
              );
              if (!mounted) {
                return;
              }
              setState(() {
                _phase = GenericImportJobPhase.failed;
                _step = GenericImportWizardStep.summary;
                _error = message;
              });
          }
        });
  }

  Future<void> _cancelImport() async {
    final progress = _progress;
    final summary = _summary;
    final jobId = progress?.jobId ?? summary?.jobId;
    if (jobId == null) {
      return;
    }
    _logWarning(
      'cancel_generic_import',
      'Cancelling generic import.',
      details: <String, Object?>{
        'job_id': jobId,
        'source_path': _sourcePathController.text.trim(),
        'target_path': _targetPathController.text.trim(),
        'format_key': widget.initialFormat.key.name,
        'format_label': widget.initialFormat.label,
      },
    );
    setState(() {
      _phase = GenericImportJobPhase.cancelling;
    });
    await _executionService.cancel(jobId);
  }

  ImportTableDraft _focusedTable(GenericImportInspection inspection) {
    return inspection.tables.firstWhere(
      (table) => table.sourceId == _focusedTableId,
      orElse: () => inspection.tables.first,
    );
  }

  void _updateTable(ImportTableDraft updated) {
    final inspection = _inspection;
    if (inspection == null) {
      return;
    }
    final tables = inspection.tables
        .map((table) => table.sourceId == updated.sourceId ? updated : table)
        .toList(growable: false);
    setState(() {
      _inspection = GenericImportInspection(
        sourcePath: inspection.sourcePath,
        format: inspection.format,
        options: inspection.options,
        tables: tables,
        warnings: inspection.warnings,
        explanation: inspection.explanation,
      );
    });
  }

  Future<void> _loadTransformPresets() async {
    try {
      final library = await _transformPresetStore.load();
      if (!mounted) {
        return;
      }
      setState(() {
        _transformPresetLibrary = library;
      });
    } on Object catch (error) {
      _logWarning(
        'loadTransformPresets',
        'Could not load reusable transform presets.',
        error: error,
      );
    }
  }

  Future<TransformPreset?> _saveTransformPreset(
    String name,
    ImportTransformPlan plan,
  ) async {
    final now = DateTime.now().toUtc();
    final preset = TransformPreset(
      id: 'transform-${now.microsecondsSinceEpoch}',
      name: name,
      plan: plan,
      createdAt: now,
      updatedAt: now,
    );
    final nextLibrary = _transformPresetLibrary.upsert(preset);
    try {
      await _transformPresetStore.save(nextLibrary);
    } on Object catch (error) {
      _logError(
        'saveTransformPreset',
        'Could not save the transform preset.',
        error: error,
      );
      return null;
    }
    if (!mounted) {
      return null;
    }
    setState(() {
      _transformPresetLibrary = nextLibrary;
    });
    return preset;
  }

  Future<void> _deleteTransformPreset(String id) async {
    final nextLibrary = _transformPresetLibrary.remove(id);
    try {
      await _transformPresetStore.save(nextLibrary);
    } on Object catch (error) {
      _logError(
        'deleteTransformPreset',
        'Could not delete the transform preset.',
        error: error,
      );
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _transformPresetLibrary = nextLibrary;
    });
  }

  Future<void> _editTransforms(ImportTableDraft table) async {
    final plan = await showDialog<ImportTransformPlan>(
      context: context,
      builder: (context) => ImportTransformEditorDialog(
        tableName: table.targetName,
        columns: table.columns,
        initialPlan: table.transformPlan,
        presets: _transformPresetLibrary,
        onSavePreset: _saveTransformPreset,
        onDeletePreset: _deleteTransformPreset,
      ),
    );
    if (!mounted || plan == null) {
      return;
    }
    _updateTable(table.copyWith(transformPlan: plan));
    _logInfo(
      'editTransforms',
      'Updated the transform plan for ${table.targetName}.',
      details: <String, Object?>{
        'filters': plan.rowFilters.length,
        'defaults': plan.defaultValues.length,
        'computed_columns': plan.computedColumns.length,
        'deduplicated': plan.deduplication != null,
      },
    );
  }

  String _transformSummary(ImportTransformPlan plan) {
    final parts = <String>[
      if (plan.rowFilters.isNotEmpty) '${plan.rowFilters.length} filter(s)',
      if (plan.defaultValues.isNotEmpty)
        '${plan.defaultValues.length} default(s)',
      if (plan.computedColumns.isNotEmpty)
        '${plan.computedColumns.length} computed',
      if (plan.deduplication != null) 'deduplicated',
    ];
    return parts.isEmpty ? 'No transforms' : parts.join(' • ');
  }

  String _columnInferenceHelper(ImportColumnDraft column) {
    final confidence = column.inferenceConfidence;
    final percent = confidence == null
        ? ''
        : ' (${(confidence * 100).round()}%)';
    final parts = <String>['Inferred: ${column.inferredTargetType}$percent'];
    final reason = column.inferenceReason?.trim();
    if (reason != null && reason.isNotEmpty) {
      parts.add(reason);
    }
    if (column.inferenceSuggestions.isNotEmpty &&
        column.inferenceSuggestions.length <= 6) {
      parts.add('Values: ${column.inferenceSuggestions.join(', ')}');
    }
    return parts.join(' - ');
  }

  Future<void> _loadTypeProfiles() async {
    try {
      final library = await _profileStore.load();
      if (!mounted) {
        return;
      }
      setState(() {
        _profileLibrary = library;
      });
    } on Object catch (error) {
      _logWarning(
        'loadTypeProfiles',
        'Could not load reusable type profiles.',
        error: error,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _profileLibrary = ImportTypeProfileLibrary.empty;
      });
    }
  }

  void _applySelectedProfile(String? profileId) {
    final inspection = _inspection;
    if (profileId == null) {
      setState(() {
        _activeProfileId = null;
      });
      return;
    }
    final profile = _profileLibrary.byId(profileId);
    if (profile == null || inspection == null) {
      return;
    }
    final tables = inspection.tables
        .map((table) {
          final columns = _typeInferenceService.applyTypeProfile(
            columns: table.columns,
            profile: profile,
          );
          return table.copyWith(columns: columns);
        })
        .toList(growable: false);
    setState(() {
      _activeProfileId = profileId;
      _inspection = GenericImportInspection(
        sourcePath: inspection.sourcePath,
        format: inspection.format,
        options: inspection.options,
        tables: tables,
        warnings: inspection.warnings,
        explanation: inspection.explanation,
      );
    });
    _logInfo(
      'applyTypeProfile',
      'Applied type profile `${profile.name}`.',
      details: <String, Object?>{'profile_id': profile.id},
    );
  }

  Future<void> _saveCurrentTypesAsProfile() async {
    final inspection = _inspection;
    if (inspection == null || inspection.tables.isEmpty) {
      return;
    }
    final name = await _promptProfileName();
    if (!mounted || name == null || name.trim().isEmpty) {
      return;
    }
    final focused = _focusedTable(inspection);
    final now = DateTime.now().toUtc();
    final profile = ImportTypeProfile(
      id: 'profile-${now.microsecondsSinceEpoch}',
      name: name.trim(),
      rules: <ImportTypeProfileRule>[
        for (final column in focused.columns)
          ImportTypeProfileRule(
            columnPattern: column.sourceName,
            targetType: column.targetType,
          ),
      ],
      createdAt: now,
      updatedAt: now,
    );
    final nextLibrary = _profileLibrary.upsert(profile);
    try {
      await _profileStore.save(nextLibrary);
    } on Object catch (error) {
      _logError(
        'saveTypeProfile',
        'Could not save the type profile.',
        error: error,
      );
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() {
      _profileLibrary = nextLibrary;
    });
    _applySelectedProfile(profile.id);
  }

  Future<String?> _promptProfileName() async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('Save type profile'),
            content: TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Profile name',
                hintText: 'Monthly sales export',
              ),
              onSubmitted: (value) => Navigator.of(context).pop(value),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(controller.text),
                child: const Text('Save'),
              ),
            ],
          );
        },
      );
    } finally {
      controller.dispose();
    }
  }

  bool get _supportsDelimitedOptions {
    return switch (widget.initialFormat.key) {
      ImportFormatKey.csv ||
      ImportFormatKey.tsv ||
      ImportFormatKey.genericDelimited ||
      ImportFormatKey.markdownTable => true,
      _ => false,
    };
  }

  bool get _supportsStructuredOptions {
    return switch (widget.initialFormat.key) {
      ImportFormatKey.json ||
      ImportFormatKey.ndjson ||
      ImportFormatKey.xml => true,
      _ => false,
    };
  }

  String _stepLabel(GenericImportWizardStep step) {
    return switch (step) {
      GenericImportWizardStep.source => 'Source',
      GenericImportWizardStep.target => 'Target',
      GenericImportWizardStep.preview => 'Preview',
      GenericImportWizardStep.transforms => 'Transforms',
      GenericImportWizardStep.execute => 'Execute',
      GenericImportWizardStep.summary => 'Summary',
    };
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.color, required this.icon, required this.text});

  final Color color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(icon),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Text(message, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

class _PreviewGrid extends StatelessWidget {
  const _PreviewGrid({required this.rows});

  final List<Map<String, Object?>> rows;

  @override
  Widget build(BuildContext context) {
    final columns = rows.first.keys.toList(growable: false);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columns: <DataColumn>[
          for (final column in columns) DataColumn(label: Text(column)),
        ],
        rows: <DataRow>[
          for (final row in rows)
            DataRow(
              cells: <DataCell>[
                for (final column in columns)
                  DataCell(Text(formatCellValue(row[column]))),
              ],
            ),
        ],
      ),
    );
  }
}
