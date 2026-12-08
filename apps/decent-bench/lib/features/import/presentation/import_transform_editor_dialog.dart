import 'package:flutter/material.dart';

import '../../workspace/domain/data_masking.dart';
import '../../workspace/domain/import_target_types.dart';
import '../domain/import_expression_parser.dart';
import '../domain/import_models.dart';
import '../domain/import_transforms.dart';
import '../domain/transform_presets.dart';

/// Editor for the row filters, defaults, computed columns, deduplication, and
/// reusable presets that make up an [ImportTransformPlan].
class ImportTransformEditorDialog extends StatefulWidget {
  const ImportTransformEditorDialog({
    super.key,
    required this.tableName,
    required this.columns,
    required this.initialPlan,
    required this.presets,
    required this.onSavePreset,
    required this.onDeletePreset,
  });

  final String tableName;
  final List<ImportColumnDraft> columns;
  final ImportTransformPlan initialPlan;
  final TransformPresetLibrary presets;
  final Future<TransformPreset?> Function(String name, ImportTransformPlan plan)
  onSavePreset;
  final Future<void> Function(String presetId) onDeletePreset;

  @override
  State<ImportTransformEditorDialog> createState() =>
      _ImportTransformEditorDialogState();
}

class _ImportTransformEditorDialogState
    extends State<ImportTransformEditorDialog> {
  late ImportTransformPlan _plan = widget.initialPlan;
  late TransformPresetLibrary _presetLibrary = widget.presets;
  String? _selectedPresetId;

  late String _filterColumn = _columnNames.isEmpty ? '' : _columnNames.first;
  ImportRowFilterOperator _filterOperator = ImportRowFilterOperator.equals;
  final TextEditingController _filterValueController = TextEditingController();
  bool _filterKeep = true;

  late String _defaultColumn = _columnNames.isEmpty ? '' : _columnNames.first;
  final TextEditingController _defaultValueController = TextEditingController();
  ImportDefaultApplyMode _defaultMode = ImportDefaultApplyMode.whenNull;

  final TextEditingController _computedNameController = TextEditingController();
  final TextEditingController _computedExpressionController =
      TextEditingController();
  String _computedType = 'TEXT';
  String? _computedError;

  ImportDeduplicationKeep _dedupKeep = ImportDeduplicationKeep.first;

  late String _maskColumn = _columnNames.isEmpty ? '' : _columnNames.first;
  MaskingKind _maskKind = MaskingKind.redact;
  final TextEditingController _maskReplacementController =
      TextEditingController(text: '***');
  final TextEditingController _maskSaltController = TextEditingController();
  final TextEditingController _maskPrefixController = TextEditingController(
    text: '0',
  );
  final TextEditingController _maskSuffixController = TextEditingController(
    text: '0',
  );
  String? _maskError;

  List<String> get _columnNames => <String>[
    for (final column in widget.columns) column.targetName,
  ];

  @override
  void dispose() {
    _filterValueController.dispose();
    _defaultValueController.dispose();
    _computedNameController.dispose();
    _computedExpressionController.dispose();
    _maskReplacementController.dispose();
    _maskSaltController.dispose();
    _maskPrefixController.dispose();
    _maskSuffixController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Transforms — ${widget.tableName}'),
      content: SizedBox(
        width: 920,
        height: 660,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildPresetBar(),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: <Widget>[
                  _buildFiltersSection(),
                  _buildDefaultsSection(),
                  _buildComputedSection(),
                  _buildMaskingSection(),
                  _buildDedupSection(),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_plan),
          child: const Text('Save transforms'),
        ),
      ],
    );
  }

  Widget _buildPresetBar() {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 280,
          child: DropdownButtonFormField<String?>(
            key: ValueKey<String>(
              'transform.preset.${_selectedPresetId ?? 'none'}.${_presetLibrary.presets.length}',
            ),
            initialValue: _selectedPresetId,
            isDense: true,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'Transform preset',
            ),
            items: <DropdownMenuItem<String?>>[
              const DropdownMenuItem<String?>(
                value: null,
                child: Text('No preset'),
              ),
              for (final preset in _presetLibrary.presets)
                DropdownMenuItem<String?>(
                  value: preset.id,
                  child: Text(preset.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (value) => setState(() => _selectedPresetId = value),
          ),
        ),
        const SizedBox(width: 8),
        OutlinedButton(
          onPressed: _selectedPresetId == null ? null : _applySelectedPreset,
          child: const Text('Apply'),
        ),
        const SizedBox(width: 8),
        OutlinedButton.icon(
          onPressed: _savePreset,
          icon: const Icon(Icons.bookmark_add_outlined, size: 18),
          label: const Text('Save as preset'),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Delete preset',
          onPressed: _selectedPresetId == null ? null : _deleteSelectedPreset,
          icon: const Icon(Icons.delete_outline),
        ),
        const Spacer(),
        Text(
          '${_plan.rowFilters.length} filter(s), '
          '${_plan.defaultValues.length} default(s), '
          '${_plan.computedColumns.length} computed column(s)',
        ),
      ],
    );
  }

  Widget _buildFiltersSection() {
    return _TransformSection(
      title: 'Row filters',
      subtitle: 'Drop rows before import. Counts are reported as warnings.',
      children: <Widget>[
        for (final filter in _plan.rowFilters)
          ListTile(
            dense: true,
            title: Text(
              '${filter.columnName} ${filter.operator.name} '
              '${filter.value ?? ''} ${filter.keepWhenMatched ? '(keep)' : '(drop)'}',
            ),
            trailing: IconButton(
              onPressed: () => _updatePlan(
                rowFilters: _plan.rowFilters
                    .where((candidate) => candidate != filter)
                    .toList(growable: false),
              ),
              icon: const Icon(Icons.delete_outline, size: 18),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<String>(
                initialValue: _filterColumn.isEmpty ? null : _filterColumn,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Column'),
                items: <DropdownMenuItem<String>>[
                  for (final name in _columnNames)
                    DropdownMenuItem<String>(value: name, child: Text(name)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _filterColumn = value);
                  }
                },
              ),
            ),
            SizedBox(
              width: 150,
              child: DropdownButtonFormField<ImportRowFilterOperator>(
                initialValue: _filterOperator,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Condition'),
                items: <DropdownMenuItem<ImportRowFilterOperator>>[
                  for (final operator in ImportRowFilterOperator.values)
                    DropdownMenuItem<ImportRowFilterOperator>(
                      value: operator,
                      child: Text(operator.name),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _filterOperator = value);
                  }
                },
              ),
            ),
            SizedBox(
              width: 170,
              child: TextField(
                controller: _filterValueController,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Value',
                ),
              ),
            ),
            FilterChip(
              label: const Text('Keep matches'),
              selected: _filterKeep,
              onSelected: (value) => setState(() => _filterKeep = value),
            ),
            OutlinedButton(
              onPressed: _filterColumn.isEmpty ? null : _addFilter,
              child: const Text('Add filter'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDefaultsSection() {
    return _TransformSection(
      title: 'Default values',
      subtitle: 'Fill missing values before computed columns run.',
      children: <Widget>[
        for (final transform in _plan.defaultValues)
          ListTile(
            dense: true,
            title: Text(
              '${transform.columnName} ← ${transform.value} '
              '(${transform.applyMode.name})',
            ),
            trailing: IconButton(
              onPressed: () => _updatePlan(
                defaultValues: _plan.defaultValues
                    .where((candidate) => candidate != transform)
                    .toList(growable: false),
              ),
              icon: const Icon(Icons.delete_outline, size: 18),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<String>(
                initialValue: _defaultColumn.isEmpty ? null : _defaultColumn,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Column'),
                items: <DropdownMenuItem<String>>[
                  for (final name in _columnNames)
                    DropdownMenuItem<String>(value: name, child: Text(name)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _defaultColumn = value);
                  }
                },
              ),
            ),
            SizedBox(
              width: 170,
              child: TextField(
                controller: _defaultValueController,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Value',
                ),
              ),
            ),
            SizedBox(
              width: 170,
              child: DropdownButtonFormField<ImportDefaultApplyMode>(
                initialValue: _defaultMode,
                isDense: true,
                decoration: const InputDecoration(labelText: 'When'),
                items: <DropdownMenuItem<ImportDefaultApplyMode>>[
                  for (final mode in ImportDefaultApplyMode.values)
                    DropdownMenuItem<ImportDefaultApplyMode>(
                      value: mode,
                      child: Text(mode.name),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _defaultMode = value);
                  }
                },
              ),
            ),
            OutlinedButton(
              onPressed: _defaultColumn.isEmpty ? null : _addDefault,
              child: const Text('Add default'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildComputedSection() {
    return _TransformSection(
      title: 'Computed columns',
      subtitle:
          'Functions: regexextract, regexreplace, splitpart, join, lookup, '
          'mapvalue, dateparse, concat, upper, lower, trim, coalesce, tointeger.',
      children: <Widget>[
        for (final column in _plan.computedColumns)
          ListTile(
            dense: true,
            title: Text('${column.columnName} (${column.targetType})'),
            subtitle: Text(formatImportExpression(column.expression)),
            trailing: IconButton(
              onPressed: () => _updatePlan(
                computedColumns: _plan.computedColumns
                    .where(
                      (candidate) => candidate.columnName != column.columnName,
                    )
                    .toList(growable: false),
              ),
              icon: const Icon(Icons.delete_outline, size: 18),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 150,
              child: TextField(
                controller: _computedNameController,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'New column',
                ),
              ),
            ),
            SizedBox(
              width: 150,
              child: DropdownButtonFormField<String>(
                initialValue: _computedType,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Type'),
                items: <DropdownMenuItem<String>>[
                  for (final type in decentDbImportTargetTypes)
                    DropdownMenuItem<String>(value: type, child: Text(type)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _computedType = value);
                  }
                },
              ),
            ),
            SizedBox(
              width: 320,
              child: TextField(
                controller: _computedExpressionController,
                decoration: InputDecoration(
                  isDense: true,
                  labelText: 'Expression',
                  hintText: r'splitpart(region, "-", 2)',
                  errorText: _computedError,
                ),
              ),
            ),
            OutlinedButton(
              onPressed: _addComputedColumn,
              child: const Text('Add computed column'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildMaskingSection() {
    final ruleSet = _plan.maskingRuleSet ?? MaskingRuleSet.empty;
    return _TransformSection(
      title: 'Masking',
      subtitle:
          'Irreversible. Rules run after computed columns, before export, and '
          'are recorded in provenance.',
      children: <Widget>[
        for (final rule in ruleSet.rules)
          ListTile(
            dense: true,
            title: Text('${rule.column} — ${rule.kind.name}'),
            subtitle: Text(
              '${rule.kind.name}'
              '${rule.hashUsesSalt ? ' • salted' : ''}'
              '${rule.options.keepPrefix > 0 || rule.options.keepSuffix > 0 ? ' • keep ${rule.options.keepPrefix}/${rule.options.keepSuffix}' : ''}',
            ),
            trailing: IconButton(
              onPressed: () {
                final next = ruleSet.remove(rule.column);
                _updatePlan(
                  clearMasking: next.isEmpty,
                  maskingRuleSet: next.isEmpty ? null : next,
                );
              },
              icon: const Icon(Icons.delete_outline, size: 18),
            ),
          ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 150,
              child: DropdownButtonFormField<String>(
                initialValue: _maskColumn.isEmpty ? null : _maskColumn,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Column'),
                items: <DropdownMenuItem<String>>[
                  for (final name in _columnNames)
                    DropdownMenuItem<String>(value: name, child: Text(name)),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _maskColumn = value);
                  }
                },
              ),
            ),
            SizedBox(
              width: 150,
              child: DropdownButtonFormField<MaskingKind>(
                initialValue: _maskKind,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Kind'),
                items: <DropdownMenuItem<MaskingKind>>[
                  for (final kind in MaskingKind.values)
                    DropdownMenuItem<MaskingKind>(
                      value: kind,
                      child: Text(kind.name),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _maskKind = value);
                  }
                },
              ),
            ),
            SizedBox(
              width: 90,
              child: TextField(
                controller: _maskReplacementController,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Replace',
                ),
              ),
            ),
            SizedBox(
              width: 130,
              child: TextField(
                controller: _maskSaltController,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Salt',
                ),
              ),
            ),
            SizedBox(
              width: 70,
              child: TextField(
                controller: _maskPrefixController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Prefix',
                ),
              ),
            ),
            SizedBox(
              width: 70,
              child: TextField(
                controller: _maskSuffixController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Suffix',
                ),
              ),
            ),
            OutlinedButton(
              onPressed: _maskColumn.isEmpty ? null : _addMaskingRule,
              child: const Text('Add masking rule'),
            ),
          ],
        ),
        if (_maskError != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _maskError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }

  void _addMaskingRule() {
    final rule = MaskingRule(
      column: _maskColumn,
      kind: _maskKind,
      options: MaskingOptions(
        replacement: _maskReplacementController.text,
        salt: _maskSaltController.text,
        keepPrefix: int.tryParse(_maskPrefixController.text) ?? 0,
        keepSuffix: int.tryParse(_maskSuffixController.text) ?? 0,
      ),
    );
    final error = rule.validationError;
    if (error != null) {
      setState(() => _maskError = error);
      return;
    }
    final ruleSet = (_plan.maskingRuleSet ?? MaskingRuleSet.empty).add(rule);
    _updatePlan(maskingRuleSet: ruleSet);
    setState(() => _maskError = null);
  }

  Widget _buildDedupSection() {
    final keyColumns = _plan.deduplication?.keyColumns ?? const <String>[];
    return _TransformSection(
      title: 'Deduplication',
      subtitle: 'Keep one row per key combination.',
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final name in _columnNames)
              FilterChip(
                label: Text(name),
                selected: keyColumns.contains(name),
                onSelected: (selected) {
                  final next = <String>[...keyColumns];
                  if (selected) {
                    next.add(name);
                  } else {
                    next.remove(name);
                  }
                  _updatePlan(
                    clearDeduplication: next.isEmpty,
                    deduplication: next.isEmpty
                        ? null
                        : ImportDeduplicationTransform(
                            keyColumns: next,
                            keep: _dedupKeep,
                          ),
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<ImportDeduplicationKeep>(
          initialValue: _dedupKeep,
          isDense: true,
          decoration: const InputDecoration(labelText: 'Keep'),
          items: <DropdownMenuItem<ImportDeduplicationKeep>>[
            for (final keep in ImportDeduplicationKeep.values)
              DropdownMenuItem<ImportDeduplicationKeep>(
                value: keep,
                child: Text(keep.name),
              ),
          ],
          onChanged: (value) {
            if (value == null) {
              return;
            }
            setState(() => _dedupKeep = value);
            final current = _plan.deduplication;
            if (current != null) {
              _updatePlan(
                deduplication: ImportDeduplicationTransform(
                  keyColumns: current.keyColumns,
                  keep: value,
                ),
              );
            }
          },
        ),
      ],
    );
  }

  void _addFilter() {
    final raw = _filterValueController.text.trim();
    _updatePlan(
      rowFilters: <ImportRowFilterTransform>[
        ..._plan.rowFilters,
        ImportRowFilterTransform(
          columnName: _filterColumn,
          operator: _filterOperator,
          value: raw.isEmpty ? null : raw,
          keepWhenMatched: _filterKeep,
        ),
      ],
    );
    _filterValueController.clear();
  }

  void _addDefault() {
    _updatePlan(
      defaultValues: <ImportDefaultValueTransform>[
        ..._plan.defaultValues,
        ImportDefaultValueTransform(
          columnName: _defaultColumn,
          value: _defaultValueController.text,
          applyMode: _defaultMode,
        ),
      ],
    );
    _defaultValueController.clear();
  }

  void _addComputedColumn() {
    final name = _computedNameController.text.trim();
    final source = _computedExpressionController.text.trim();
    if (name.isEmpty) {
      setState(() => _computedError = 'Column name is required.');
      return;
    }
    if (_columnNames.contains(name)) {
      setState(
        () => _computedError = 'A column with that name already exists.',
      );
      return;
    }
    if (source.isEmpty) {
      setState(() => _computedError = 'Expression is required.');
      return;
    }
    final ImportExpression expression;
    try {
      expression = ImportExpressionParser.parseExpression(source);
    } on FormatException catch (error) {
      setState(() => _computedError = error.message);
      return;
    }
    _updatePlan(
      computedColumns: <ImportComputedColumnTransform>[
        ..._plan.computedColumns,
        ImportComputedColumnTransform(
          columnName: name,
          targetType: _computedType,
          expression: expression,
        ),
      ],
    );
    _computedNameController.clear();
    _computedExpressionController.clear();
    setState(() => _computedError = null);
  }

  void _updatePlan({
    List<ImportRowFilterTransform>? rowFilters,
    List<ImportDefaultValueTransform>? defaultValues,
    List<ImportComputedColumnTransform>? computedColumns,
    ImportDeduplicationTransform? deduplication,
    bool clearDeduplication = false,
    MaskingRuleSet? maskingRuleSet,
    bool clearMasking = false,
  }) {
    setState(() {
      _plan = ImportTransformPlan(
        rowFilters: rowFilters ?? _plan.rowFilters,
        defaultValues: defaultValues ?? _plan.defaultValues,
        computedColumns: computedColumns ?? _plan.computedColumns,
        columnOrder: _plan.columnOrder,
        deduplication: clearDeduplication
            ? null
            : deduplication ?? _plan.deduplication,
        maskingRuleSet: clearMasking
            ? null
            : maskingRuleSet ?? _plan.maskingRuleSet,
      );
    });
  }

  void _applySelectedPreset() {
    final preset = _presetLibrary.byId(_selectedPresetId ?? '');
    if (preset == null) {
      return;
    }
    setState(() => _plan = preset.plan);
  }

  Future<void> _savePreset() async {
    final name = await _promptName('Save transform preset', 'Preset name');
    if (!mounted || name == null || name.trim().isEmpty) {
      return;
    }
    final preset = await widget.onSavePreset(name.trim(), _plan);
    if (!mounted || preset == null) {
      return;
    }
    setState(() {
      _presetLibrary = _presetLibrary.upsert(preset);
      _selectedPresetId = preset.id;
    });
  }

  Future<void> _deleteSelectedPreset() async {
    final id = _selectedPresetId;
    if (id == null) {
      return;
    }
    await widget.onDeletePreset(id);
    if (!mounted) {
      return;
    }
    setState(() {
      _presetLibrary = _presetLibrary.remove(id);
      _selectedPresetId = null;
    });
  }

  Future<String?> _promptName(String title, String label) async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: InputDecoration(labelText: label),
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
        ),
      );
    } finally {
      controller.dispose();
    }
  }
}

class _TransformSection extends StatelessWidget {
  const _TransformSection({
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 10),
      child: ExpansionTile(
        initiallyExpanded: true,
        title: Text(title),
        subtitle: Text(subtitle),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}
