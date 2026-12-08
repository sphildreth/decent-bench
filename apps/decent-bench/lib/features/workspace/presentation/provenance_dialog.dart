import 'package:flutter/material.dart';

import '../domain/provenance_models.dart';
import '../domain/query_tab_models.dart';
import '../domain/saved_query_models.dart';

/// Read-only provenance and impact browser for the open workspace.
class ProvenanceDialog extends StatefulWidget {
  const ProvenanceDialog({
    super.key,
    required this.log,
    required this.tables,
    required this.savedQueries,
    required this.openTabs,
    required this.onClear,
  });

  final ProvenanceLog log;
  final List<String> tables;
  final List<SavedQuery> savedQueries;
  final List<QueryTabState> openTabs;
  final Future<void> Function() onClear;

  @override
  State<ProvenanceDialog> createState() => _ProvenanceDialogState();
}

class _ProvenanceDialogState extends State<ProvenanceDialog> {
  late ProvenanceLog _log = widget.log;
  String? _selectedTable;
  bool _clearing = false;

  @override
  void didUpdateWidget(covariant ProvenanceDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.log, widget.log)) {
      _log = widget.log;
    }
  }

  @override
  Widget build(BuildContext context) {
    final records = _selectedTable == null
        ? _log.records
        : _log.forTable(_selectedTable!);
    final impact = _selectedTable == null
        ? null
        : buildProvenanceImpact(
            table: _selectedTable!,
            log: _log,
            savedQueries: widget.savedQueries,
            openTabs: widget.openTabs,
          );
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.history_toggle_off_outlined),
          SizedBox(width: 8),
          Text('Provenance & Audit'),
        ],
      ),
      content: SizedBox(
        width: 880,
        height: 620,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: 280,
                  child: DropdownButtonFormField<String?>(
                    key: const ValueKey<String>('provenance.table'),
                    initialValue: _selectedTable,
                    decoration: const InputDecoration(
                      labelText: 'Table impact',
                      isDense: true,
                    ),
                    items: <DropdownMenuItem<String?>>[
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('All events'),
                      ),
                      for (final table in widget.tables)
                        DropdownMenuItem<String?>(
                          value: table,
                          child: Text(table),
                        ),
                    ],
                    onChanged: (value) {
                      setState(() => _selectedTable = value);
                    },
                  ),
                ),
                Text('${records.length} event(s)'),
                const Spacer(),
                TextButton.icon(
                  onPressed: _clearing || _log.records.isEmpty
                      ? null
                      : _clearHistory,
                  icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                  label: const Text('Clear history'),
                ),
              ],
            ),
            if (impact != null) ...<Widget>[
              const SizedBox(height: 8),
              _ImpactSummary(impact: impact),
            ],
            const SizedBox(height: 8),
            const Divider(height: 1),
            Expanded(
              child: records.isEmpty
                  ? const Center(
                      child: Text(
                        'No provenance events yet. Successful imports and '
                        'mutating SQL statements are recorded here.',
                      ),
                    )
                  : ListView.builder(
                      itemCount: records.length,
                      itemBuilder: (context, index) {
                        final record = records[index];
                        return _ProvenanceRecordTile(
                          record: record,
                          initiallyExpanded: index == 0,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Future<void> _clearHistory() async {
    setState(() {
      _clearing = true;
      _log = _log.clear();
    });
    try {
      await widget.onClear();
    } finally {
      if (mounted) {
        setState(() => _clearing = false);
      }
    }
  }
}

class _ImpactSummary extends StatelessWidget {
  const _ImpactSummary({required this.impact});

  final ProvenanceImpact impact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('Impact for ${impact.table}', style: theme.textTheme.labelLarge),
          const SizedBox(height: 4),
          Text(
            '${impact.records.length} provenance event(s), '
            '${impact.savedQueries.length} saved query/queries, '
            '${impact.openTabs.length} open tab(s).',
          ),
          if (impact.savedQueries.isNotEmpty)
            Text(
              'Saved queries: ${impact.savedQueries.map((query) => query.name).join(', ')}',
            ),
          if (impact.openTabs.isNotEmpty)
            Text(
              'Open tabs: ${impact.openTabs.map((tab) => tab.title).join(', ')}',
            ),
        ],
      ),
    );
  }
}

class _ProvenanceRecordTile extends StatelessWidget {
  const _ProvenanceRecordTile({
    required this.record,
    required this.initiallyExpanded,
  });

  final ProvenanceRecord record;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = switch (record.kind) {
      ProvenanceEventKind.import => Icons.file_download_outlined,
      ProvenanceEventKind.export => Icons.file_upload_outlined,
      ProvenanceEventKind.mutation => Icons.edit_note_outlined,
    };
    return ExpansionTile(
      initiallyExpanded: initiallyExpanded,
      leading: Icon(icon),
      title: Text(record.summary),
      subtitle: Text(
        '${_formatTimestamp(record.occurredAt)} • ${record.kind.name}'
        '${record.profileName == null ? '' : ' • ${record.profileName}'}',
        style: theme.textTheme.bodySmall,
      ),
      childrenPadding: const EdgeInsets.fromLTRB(56, 0, 16, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (record.tables.isNotEmpty)
          Text(
            'Tables: ${record.tables.map((table) => table.rowCount == null ? table.name : '${table.name} (${table.rowCount} rows)').join(', ')}',
          ),
        if (record.sourcePath != null) Text('Source: ${record.sourcePath}'),
        if (record.sourceSizeBytes != null)
          Text('Source size: ${record.sourceSizeBytes} bytes'),
        if (record.sourceHeaderSha256 != null)
          Text('Source hash: ${record.sourceHeaderSha256}'),
        if (record.transforms.isNotEmpty)
          Text('Transforms: ${record.transforms.join('; ')}'),
        if (record.masking.isNotEmpty)
          Text('Masking: ${record.masking.join('; ')}'),
        if (record.sql != null)
          SelectableText(
            record.sql!,
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
        if (record.warnings.isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          for (final warning in record.warnings)
            Text(
              'Warning: $warning',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
        ],
      ],
    );
  }

  String _formatTimestamp(DateTime value) {
    final utc = value.toUtc();
    final month = utc.month.toString().padLeft(2, '0');
    final day = utc.day.toString().padLeft(2, '0');
    final hour = utc.hour.toString().padLeft(2, '0');
    final minute = utc.minute.toString().padLeft(2, '0');
    return '${utc.year}-$month-$day $hour:$minute UTC';
  }
}
