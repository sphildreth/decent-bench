import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/schema_evolution_service.dart';
import '../domain/schema_evolution_models.dart';
import '../domain/schema_models.dart';

/// Read-only schema evolution review dialog (BEN-65).
///
/// Lists recorded [SchemaVersion] values, records the current schema through
/// [onRecordVersion], and shows the [MigrationPlan] between the selected
/// baseline and [current]. The dialog never executes SQL: the only way out is
/// copying the generated statements or handing them to the caller through
/// [onOpenSql].
class SchemaEvolutionDialog extends StatefulWidget {
  const SchemaEvolutionDialog({
    super.key,
    required this.versions,
    required this.current,
    required this.onRecordVersion,
    required this.onOpenSql,
  });

  /// Versions owned by the workspace. The dialog reads this list directly so
  /// a recorded version shows up as soon as [onRecordVersion] completes.
  final SchemaVersionLibrary versions;

  /// Schema snapshot to evolve into; usually the live database schema.
  final SchemaSnapshot current;

  /// Records [current] under the supplied label and persists the library.
  ///
  /// The callback owns persistence; the dialog only refreshes its selection
  /// after the future completes.
  final Future<void> Function(String label) onRecordVersion;

  /// Opens [sql] in the SQL editor. The caller decides whether to execute it.
  final void Function(String sql) onOpenSql;

  @override
  State<SchemaEvolutionDialog> createState() => _SchemaEvolutionDialogState();
}

class _SchemaEvolutionDialogState extends State<SchemaEvolutionDialog> {
  late final TextEditingController _labelController;
  String? _baselineId;
  bool _recording = false;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _labelController = TextEditingController(text: _suggestedLabel());
    _baselineId = widget.versions.versions.isEmpty
        ? null
        : widget.versions.versions.first.id;
  }

  @override
  void didUpdateWidget(covariant SchemaEvolutionDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    final baselineId = _baselineId;
    if (baselineId == null || widget.versions.byId(baselineId) == null) {
      _baselineId = widget.versions.versions.isEmpty
          ? null
          : widget.versions.versions.first.id;
    }
  }

  @override
  void dispose() {
    _labelController.dispose();
    super.dispose();
  }

  String _suggestedLabel() {
    return 'v${widget.versions.versions.length + 1}';
  }

  SchemaVersion? get _baseline {
    final baselineId = _baselineId;
    if (baselineId == null) {
      return null;
    }
    return widget.versions.byId(baselineId);
  }

  MigrationPlan? _buildPlan() {
    final baseline = _baseline;
    if (baseline == null) {
      return null;
    }
    return const SchemaEvolutionService().plan(
      from: baseline.snapshot,
      to: widget.current,
      fromVersionId: baseline.id,
      fromVersionLabel: baseline.label,
    );
  }

  Future<void> _recordVersion() async {
    final label = _labelController.text.trim();
    if (label.isEmpty) {
      setState(() {
        _error = 'Enter a label for the recorded schema version.';
        _status = null;
      });
      return;
    }
    setState(() {
      _recording = true;
      _error = null;
      _status = null;
    });
    try {
      await widget.onRecordVersion(label);
      if (!mounted) {
        return;
      }
      setState(() {
        _recording = false;
        _status = 'Recorded schema version "$label".';
        final recorded = widget.versions.versions;
        _baselineId = recorded.isEmpty ? null : recorded.first.id;
        _labelController.text = _suggestedLabel();
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _recording = false;
        _error = error.toString();
      });
    }
  }

  Future<void> _copySql(MigrationPlan plan) async {
    await Clipboard.setData(ClipboardData(text: plan.toSql()));
    if (!mounted) {
      return;
    }
    setState(() {
      _status =
          'Copied ${plan.statements.length} statement(s) to the '
          'clipboard. Nothing was executed.';
      _error = null;
    });
  }

  void _openSql(MigrationPlan plan) {
    widget.onOpenSql(plan.toSql());
    if (!mounted) {
      return;
    }
    setState(() {
      _status =
          'Sent ${plan.statements.length} statement(s) to the SQL '
          'editor. Nothing was executed.';
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final plan = _buildPlan();
    return AlertDialog(
      title: Row(
        children: <Widget>[
          const Icon(Icons.history),
          const SizedBox(width: 8),
          const Expanded(child: Text('Schema Evolution')),
          if (plan != null && plan.hasChanges) _RiskChips(plan: plan),
        ],
      ),
      content: SizedBox(
        width: 940,
        height: 600,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _buildRecordRow(context),
            if (_status != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _status!,
                style: TextStyle(color: Theme.of(context).colorScheme.primary),
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Expanded(
              child: widget.versions.versions.isEmpty
                  ? _buildEmptyState(context)
                  : _buildPlanBody(context, plan),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        OutlinedButton.icon(
          onPressed: plan == null || !plan.hasChanges
              ? null
              : () => _copySql(plan),
          icon: const Icon(Icons.copy_all_outlined),
          label: const Text('Copy SQL'),
        ),
        FilledButton.icon(
          onPressed: plan == null || !plan.hasChanges
              ? null
              : () => _openSql(plan),
          icon: const Icon(Icons.open_in_new),
          label: const Text('Open in SQL editor'),
        ),
      ],
    );
  }

  Widget _buildRecordRow(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: <Widget>[
        SizedBox(
          width: 260,
          child: TextField(
            controller: _labelController,
            enabled: !_recording,
            decoration: const InputDecoration(
              labelText: 'New version label',
              hintText: 'e.g. v2 - before order totals',
              isDense: true,
            ),
            onSubmitted: (_) => _recording ? null : _recordVersion(),
          ),
        ),
        const SizedBox(width: 12),
        OutlinedButton.icon(
          onPressed: _recording ? null : _recordVersion,
          icon: _recording
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.bookmark_add_outlined),
          label: const Text('Record current schema'),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'Versions are local review baselines. The dialog only generates '
            'SQL; it never applies it.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.history_toggle_off, size: 40),
          const SizedBox(height: 8),
          Text(
            'Record the current schema to create a baseline.',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            'Migration statements appear here after a baseline is recorded '
            'and the schema changes.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _buildPlanBody(BuildContext context, MigrationPlan? plan) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 280,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'Recorded versions',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: widget.versions.versions.length,
                  itemBuilder: (context, index) {
                    final version = widget.versions.versions[index];
                    final selected = version.id == _baselineId;
                    return ListTile(
                      dense: true,
                      selected: selected,
                      leading: Icon(
                        selected
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: 18,
                      ),
                      title: Text(version.label),
                      subtitle: Text(
                        '${_formatTimestamp(version.recordedAt)} · '
                        '${version.shortFingerprint}',
                      ),
                      onTap: () => setState(() {
                        _baselineId = version.id;
                        _status = null;
                        _error = null;
                      }),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        const VerticalDivider(width: 1),
        const SizedBox(width: 16),
        Expanded(child: _buildPlanSection(context, plan)),
      ],
    );
  }

  Widget _buildPlanSection(BuildContext context, MigrationPlan? plan) {
    final baseline = _baseline;
    if (plan == null || baseline == null) {
      return const Center(
        child: Text('Select a baseline version to generate a migration plan.'),
      );
    }
    final summary = <Widget>[
      Text(
        'Migration plan from ${baseline.label}',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: 4),
      Text(
        'Baseline recorded at ${_formatTimestamp(baseline.recordedAt)} · '
        'Version ${baseline.id}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 12),
    ];
    if (plan.statements.isEmpty) {
      summary.add(
        Text(
          plan.warnings.isEmpty
              ? 'The current schema matches the baseline. No migration '
                    'statements are needed.'
              : 'No automatic migration statements were generated. Review the '
                    'warnings below.',
        ),
      );
    } else {
      summary.add(
        Text(
          '${plan.statements.length} statement(s) generated.',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
      );
    }
    final children = <Widget>[
      ...summary,
      if (plan.warnings.isNotEmpty) ...<Widget>[
        const SizedBox(height: 12),
        Text(
          'Warnings (${plan.warnings.length})',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 4),
        for (final warning in plan.warnings)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  Icons.warning_amber_outlined,
                  size: 18,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: 6),
                Expanded(child: Text(warning)),
              ],
            ),
          ),
      ],
      if (plan.statements.isNotEmpty) ...<Widget>[
        const SizedBox(height: 12),
        Text('Statements', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        for (var index = 0; index < plan.statements.length; index++)
          _StatementCard(index: index + 1, statement: plan.statements[index]),
      ],
    ];
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }

  String _formatTimestamp(DateTime timestamp) {
    final local = timestamp.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}

class _RiskChips extends StatelessWidget {
  const _RiskChips({required this.plan});

  final MigrationPlan plan;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 8,
      children: <Widget>[
        if (plan.destructive)
          Chip(
            label: const Text('Destructive'),
            avatar: Icon(
              Icons.warning_amber,
              size: 16,
              color: colorScheme.error,
            ),
            labelStyle: TextStyle(color: colorScheme.error),
            visualDensity: VisualDensity.compact,
          ),
        Chip(
          label: Text(
            plan.backwardCompatible ? 'Backward compatible' : 'Breaking change',
          ),
          visualDensity: VisualDensity.compact,
        ),
      ],
    );
  }
}

class _StatementCard extends StatelessWidget {
  const _StatementCard({required this.index, required this.statement});

  final int index;
  final MigrationStatement statement;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '$index. ${statement.description}',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                if (!statement.backwardCompatible)
                  const Padding(
                    padding: EdgeInsets.only(left: 8),
                    child: Chip(
                      label: Text('Breaking'),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                if (statement.destructive)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Chip(
                      label: const Text('Destructive'),
                      labelStyle: TextStyle(color: colorScheme.error),
                      avatar: Icon(
                        Icons.delete_outline,
                        size: 16,
                        color: colorScheme.error,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(4),
              ),
              child: SelectableText(
                statement.sql,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
