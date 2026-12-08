import 'package:flutter/material.dart';

import '../domain/profiling_history_models.dart';

/// Read-only profiling history and trend browser for the open workspace.
///
/// The dialog never opens a database or writes a file: recording and deleting
/// are delegated to [onRecordSnapshot] and [onDeleteTable] so the caller can
/// profile against a live connection and persist through the workspace store.
class ProfilingHistoryDialog extends StatefulWidget {
  const ProfilingHistoryDialog({
    super.key,
    required this.history,
    required this.tables,
    required this.onRecordSnapshot,
    required this.onDeleteTable,
  });

  final ProfilingHistory history;
  final List<String> tables;
  final Future<void> Function(String table) onRecordSnapshot;
  final Future<void> Function(String table) onDeleteTable;

  @override
  State<ProfilingHistoryDialog> createState() => _ProfilingHistoryDialogState();
}

class _ProfilingHistoryDialogState extends State<ProfilingHistoryDialog> {
  late ProfilingHistory _history;
  String? _selectedTable;
  bool _busy = false;
  String? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _history = widget.history;
    _selectedTable = _defaultTable();
  }

  @override
  void didUpdateWidget(covariant ProfilingHistoryDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.history, widget.history)) {
      _history = widget.history;
    }
    final options = _tableOptions;
    if (_selectedTable == null || !options.contains(_selectedTable)) {
      _selectedTable = _defaultTable();
    }
  }

  List<String> get _tableOptions {
    final seen = <String>{};
    return <String>[
      for (final table in <String>[...widget.tables, ..._history.tables])
        if (table.trim().isNotEmpty && seen.add(table)) table,
    ];
  }

  String? _defaultTable() {
    final options = _tableOptions;
    if (options.isEmpty) {
      return null;
    }
    for (final table in options) {
      if (_history.forTable(table).isNotEmpty) {
        return table;
      }
    }
    return options.first;
  }

  @override
  Widget build(BuildContext context) {
    final options = _tableOptions;
    final selected = _selectedTable;
    final snapshots = selected == null
        ? const <ProfilingSnapshot>[]
        : _history.forTable(selected);
    final trend = selected == null
        ? null
        : computeProfilingTrend(_history, selected);

    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.timeline_outlined),
          SizedBox(width: 8),
          Text('Profiling History'),
        ],
      ),
      content: SizedBox(
        width: 900,
        height: 640,
        child: options.isEmpty
            ? const Center(
                child: Text(
                  'No tables are available in this workspace yet.',
                  textAlign: TextAlign.center,
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _buildToolbar(options, selected, snapshots.length),
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      key: const ValueKey<String>('profiling_history.error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  if (_status != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(
                      _status!,
                      key: const ValueKey<String>('profiling_history.status'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 12),
                  Expanded(
                    child: selected == null
                        ? const Center(child: Text('Select a table.'))
                        : snapshots.isEmpty
                        ? _buildEmptyTable(selected)
                        : _buildTableHistory(trend!, snapshots),
                  ),
                ],
              ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('profiling_history.close'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildToolbar(
    List<String> options,
    String? selected,
    int snapshotCount,
  ) {
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        SizedBox(
          width: 280,
          child: InputDecorator(
            decoration: const InputDecoration(
              labelText: 'Table',
              isDense: true,
              border: OutlineInputBorder(),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                key: const ValueKey<String>('profiling_history.table'),
                value: selected,
                isExpanded: true,
                isDense: true,
                items: <DropdownMenuItem<String>>[
                  for (final table in options)
                    DropdownMenuItem<String>(value: table, child: Text(table)),
                ],
                onChanged: _busy
                    ? null
                    : (value) {
                        setState(() {
                          _selectedTable = value;
                          _status = null;
                          _error = null;
                        });
                      },
              ),
            ),
          ),
        ),
        Text(
          snapshotCount == 1 ? '1 snapshot' : '$snapshotCount snapshots',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_busy)
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        FilledButton.tonalIcon(
          key: const ValueKey<String>('profiling_history.record'),
          onPressed: _busy || selected == null ? null : _record,
          icon: const Icon(Icons.add_chart_outlined, size: 18),
          label: const Text('Record snapshot'),
        ),
        TextButton.icon(
          key: const ValueKey<String>('profiling_history.delete'),
          onPressed: _busy || selected == null || snapshotCount == 0
              ? null
              : _delete,
          icon: const Icon(Icons.delete_sweep_outlined, size: 18),
          label: const Text('Delete history'),
        ),
      ],
    );
  }

  Widget _buildEmptyTable(String table) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.query_stats_outlined,
            size: 40,
            color: Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(height: 8),
          Text('No snapshots recorded for "$table" yet.'),
          const SizedBox(height: 4),
          Text(
            'Use Record snapshot to capture row counts, null percentages and '
            'a schema fingerprint.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  Widget _buildTableHistory(
    ProfilingTrend trend,
    List<ProfilingSnapshot> snapshots,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _TrendCard(trend: trend),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Text(
              'Snapshots',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 8),
            Text('newest first', style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
        const SizedBox(height: 4),
        const Divider(height: 1),
        Expanded(
          child: ListView.separated(
            key: const ValueKey<String>('profiling_history.snapshots'),
            itemCount: snapshots.length,
            separatorBuilder: (context, index) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final snapshot = snapshots[index];
              final previous = index + 1 < snapshots.length
                  ? snapshots[index + 1]
                  : null;
              return _SnapshotTile(
                snapshot: snapshot,
                latest: index == 0,
                schemaDrift:
                    previous != null &&
                    previous.schemaFingerprint != snapshot.schemaFingerprint,
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _record() async {
    final table = _selectedTable;
    if (table == null || _busy) {
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
      _error = null;
    });
    try {
      await widget.onRecordSnapshot(table);
      if (!mounted) {
        return;
      }
      setState(() => _status = 'Snapshot recorded for "$table".');
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = 'Recording failed: $error');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _delete() async {
    final table = _selectedTable;
    if (table == null || _busy) {
      return;
    }
    final count = _history.forTable(table).length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete profiling history?'),
        content: Text('Delete all $count snapshot(s) recorded for "$table"?'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _status = null;
      _error = null;
    });
    try {
      await widget.onDeleteTable(table);
      if (!mounted) {
        return;
      }
      setState(() {
        _history = _history.removeTable(table);
        _status = 'Deleted history for "$table".';
        if (!_tableOptions.contains(table)) {
          _selectedTable = _defaultTable();
        }
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() => _error = 'Delete failed: $error');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.trend});

  final ProfilingTrend trend;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final from = trend.from!;
    final to = trend.to!;
    final rowDelta = trend.rowCountDelta ?? 0;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Trend',
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: _MetricTile(
                    key: const ValueKey<String>('profiling_history.rowDelta'),
                    label: 'Row count',
                    value: _signedInt(rowDelta),
                    caption: '${from.rowCount} -> ${to.rowCount}',
                    color: rowDelta < 0
                        ? colorScheme.error
                        : colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _MetricTile(
                    label: 'Snapshots compared',
                    value: '${trend.comparedSnapshotCount}',
                    caption: 'window',
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _MetricTile(
                    key: const ValueKey<String>('profiling_history.schema'),
                    label: 'Schema',
                    value: trend.schemaDrift ? 'Drift' : 'Stable',
                    caption: trend.schemaDrift
                        ? 'fingerprint changed'
                        : 'fingerprint unchanged',
                    color: trend.schemaDrift
                        ? colorScheme.tertiary
                        : colorScheme.primary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            const Divider(height: 1),
            const SizedBox(height: 8),
            Text(
              'Null percentage by column',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            SizedBox(height: 132, child: _ColumnTrendList(trend: trend)),
          ],
        ),
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    super.key,
    required this.label,
    required this.value,
    required this.caption,
    required this.color,
  });

  final String label;
  final String value;
  final String caption;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: Theme.of(context).textTheme.labelSmall),
          const SizedBox(height: 2),
          Text(
            value,
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: color, fontWeight: FontWeight.w600),
          ),
          Text(caption, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _ColumnTrendList extends StatelessWidget {
  const _ColumnTrendList({required this.trend});

  final ProfilingTrend trend;

  @override
  Widget build(BuildContext context) {
    if (trend.columnTrends.isEmpty) {
      return const Align(
        alignment: Alignment.centerLeft,
        child: Text('No column metrics were recorded.'),
      );
    }
    final colorScheme = Theme.of(context).colorScheme;
    return ListView.builder(
      itemCount: trend.columnTrends.length,
      itemBuilder: (context, index) {
        final column = trend.columnTrends[index];
        final delta = column.deltaPercent;
        final deltaColor = delta == null
            ? colorScheme.onSurfaceVariant
            : delta > 0
            ? colorScheme.error
            : delta < 0
            ? colorScheme.primary
            : colorScheme.onSurfaceVariant;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 200,
                child: Text(
                  column.column,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
              Text(
                '${_formatPercent(column.fromNullPercent)} -> '
                '${_formatPercent(column.toNullPercent)} null',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Spacer(),
              _Pill(
                label: delta == null ? 'n/a' : _signedPercent(delta),
                color: deltaColor,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SnapshotTile extends StatelessWidget {
  const _SnapshotTile({
    required this.snapshot,
    required this.latest,
    required this.schemaDrift,
  });

  final ProfilingSnapshot snapshot;
  final bool latest;
  final bool schemaDrift;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final duplicateGroups = snapshot.duplicateGroupCount;
    final details = <String>[
      '${snapshot.rowCount} rows',
      '${snapshot.columns.length} columns',
      if (duplicateGroups != null) '$duplicateGroups duplicate groups',
    ];
    return ListTile(
      dense: true,
      leading: Icon(
        latest ? Icons.radio_button_checked : Icons.history,
        size: 20,
        color: latest ? colorScheme.primary : colorScheme.outline,
      ),
      title: Row(
        children: <Widget>[
          Text(_formatTimestamp(snapshot.recordedAt)),
          const SizedBox(width: 8),
          if (latest) _Pill(label: 'Latest', color: colorScheme.primary),
          if (schemaDrift) ...<Widget>[
            const SizedBox(width: 6),
            _Pill(label: 'Schema drift', color: colorScheme.tertiary),
          ],
        ],
      ),
      subtitle: Text(details.join(' · ')),
      trailing: Text(
        snapshot.schemaFingerprint.isEmpty
            ? 'no fingerprint'
            : _shortFingerprint(snapshot.schemaFingerprint),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

String _formatTimestamp(DateTime value) {
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
}

String _formatPercent(double? value) {
  if (value == null) {
    return '—';
  }
  return '${value.toStringAsFixed(1)}%';
}

String _signedInt(int value) {
  if (value == 0) {
    return '0';
  }
  return value > 0 ? '+$value' : '$value';
}

String _signedPercent(double value) {
  final formatted = value.abs().toStringAsFixed(2);
  if (value == 0) {
    return '0.00pp';
  }
  return value > 0 ? '+${formatted}pp' : '-${formatted}pp';
}

String _shortFingerprint(String fingerprint) {
  return fingerprint.length <= 10 ? fingerprint : fingerprint.substring(0, 10);
}
