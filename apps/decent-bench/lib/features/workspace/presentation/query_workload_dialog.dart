import 'package:flutter/material.dart';

import '../domain/query_workload_analysis.dart';

/// Read-only workload report derived from bounded query history.
class QueryWorkloadDialog extends StatelessWidget {
  const QueryWorkloadDialog({super.key, required this.analysis});

  final QueryWorkloadAnalysis analysis;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.insights_outlined),
          SizedBox(width: 8),
          Text('Query Workload'),
        ],
      ),
      content: SizedBox(
        width: 860,
        height: 640,
        child: analysis.analyzedCount == 0
            ? const Center(
                child: Text(
                  'Run a few queries first; workload analysis uses the '
                  'bounded query history for this workspace.',
                ),
              )
            : ListView(
                children: <Widget>[
                  _section(theme, 'Overview', <Widget>[
                    Text(
                      '${analysis.analyzedCount} run(s) analyzed'
                      '${analysis.windowStart == null ? '' : ' • ${analysis.windowStart!.toLocal()} → ${analysis.windowEnd!.toLocal()}'}',
                    ),
                    for (final warning in analysis.warnings)
                      Text(
                        warning,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                  ]),
                  _section(theme, 'Most frequent queries', <Widget>[
                    if (analysis.mostFrequent.isEmpty)
                      const Text('No successful queries in the window.')
                    else
                      for (final stat in analysis.mostFrequent) _statTile(stat),
                  ]),
                  _section(theme, 'Slowest queries', <Widget>[
                    if (analysis.slowest.isEmpty)
                      const Text('No timings recorded yet.')
                    else
                      for (final stat in analysis.slowest) _statTile(stat),
                  ]),
                  _section(theme, 'Failing queries', <Widget>[
                    if (analysis.failing.isEmpty)
                      const Text('No failures in the window.')
                    else
                      for (final stat in analysis.failing) _statTile(stat),
                  ]),
                  _section(theme, 'Unused tables', <Widget>[
                    if (analysis.unusedTables.isEmpty)
                      const Text('Every schema table is referenced.')
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: <Widget>[
                          for (final table in analysis.unusedTables)
                            Chip(label: Text(table)),
                        ],
                      ),
                  ]),
                  _section(theme, 'Advisory index hints', <Widget>[
                    if (analysis.indexHints.isEmpty)
                      const Text(
                        'No repeated equality predicates found. Hints are '
                        'advisory and are never applied automatically.',
                      )
                    else
                      for (final hint in analysis.indexHints)
                        ListTile(
                          dense: true,
                          title: Text(
                            '${hint.table} (${hint.columns.join(', ')})',
                          ),
                          subtitle: Text(
                            '${hint.reason} • ${hint.occurrences} run(s)',
                          ),
                        ),
                  ]),
                  _section(theme, 'Elapsed trend', <Widget>[
                    if (analysis.elapsedTrend.isEmpty)
                      const Text('No completed timings to trend.')
                    else
                      for (final bucket in analysis.elapsedTrend)
                        Text(
                          '${bucket.start.toLocal()} • ${bucket.count} run(s) • avg ${bucket.averageElapsed.inMilliseconds} ms',
                        ),
                  ]),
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

  Widget _statTile(WorkloadQueryStat stat) {
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 6),
      child: ListTile(
        dense: true,
        title: Text(
          stat.sql.replaceAll('\n', ' '),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        subtitle: Text(
          '${stat.runCount} run(s) • ${stat.failureCount} failed • '
          'avg ${stat.averageElapsed.inMilliseconds} ms • '
          'max ${stat.maxElapsed.inMilliseconds} ms'
          '${stat.tables.isEmpty ? '' : ' • ${stat.tables.join(', ')}'}',
        ),
      ),
    );
  }

  Widget _section(ThemeData theme, String title, List<Widget> children) {
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      ),
    );
  }
}
