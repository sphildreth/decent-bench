import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/maintenance_models.dart';

/// Database size, integrity, sidecar, and maintenance actions.
class MaintenanceHealthDialog extends StatefulWidget {
  const MaintenanceHealthDialog({
    super.key,
    required this.report,
    required this.vacuumCommand,
    required this.onRefresh,
    required this.onAnalyze,
    required this.onDeleteSidecar,
  });

  final MaintenanceReport report;
  final String vacuumCommand;
  final Future<MaintenanceReport> Function() onRefresh;
  final Future<void> Function() onAnalyze;
  final Future<void> Function(WorkspaceSidecar sidecar) onDeleteSidecar;

  @override
  State<MaintenanceHealthDialog> createState() =>
      _MaintenanceHealthDialogState();
}

class _MaintenanceHealthDialogState extends State<MaintenanceHealthDialog> {
  late MaintenanceReport _report = widget.report;
  bool _busy = false;
  String? _message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stale = _report.staleSidecars;
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.health_and_safety_outlined),
          SizedBox(width: 8),
          Text('Maintenance & Health'),
        ],
      ),
      content: SizedBox(
        width: 820,
        height: 600,
        child: ListView(
          children: <Widget>[
            _section(theme, 'Database file', <Widget>[
              _line('Path', _report.databasePath),
              _line('Database', _formatBytes(_report.sizes.databaseBytes)),
              _line('WAL', _formatBytes(_report.sizes.walBytes)),
              _line('SHM', _formatBytes(_report.sizes.shmBytes)),
              _line('Total', _formatBytes(_report.sizes.totalBytes)),
              _line('Engine', _report.engineVersion ?? 'Unknown'),
              _line(
                'Native library',
                _report.nativeLibraryPath ?? 'Resolved at runtime',
              ),
            ]),
            _section(theme, 'Integrity', <Widget>[
              _line(
                'Result',
                _report.integrity.ok ? 'OK' : 'Problems reported',
              ),
              for (final message in _report.integrity.messages)
                Text(message, style: theme.textTheme.bodySmall),
            ]),
            _section(theme, 'Actions', <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _refresh,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: const Text('Refresh'),
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _confirmAnalyze,
                    icon: const Icon(Icons.analytics_outlined, size: 18),
                    label: const Text('Run ANALYZE'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _copyVacuumCommand,
                    icon: const Icon(Icons.copy_outlined, size: 18),
                    label: const Text('Copy VACUUM command'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'ANALYZE updates planner statistics and is safe to repeat. '
                'VACUUM writes a new file; run the copied command after '
                'closing this workspace, then reopen.',
                style: theme.textTheme.bodySmall,
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _message!,
                    style: TextStyle(color: theme.colorScheme.primary),
                  ),
                ),
            ]),
            _section(theme, 'Workspace sidecars', <Widget>[
              if (_report.sidecars.isEmpty)
                const Text('No workspace state files found.')
              else
                for (final sidecar in _report.sidecars)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      sidecar.isStale
                          ? Icons.warning_amber_rounded
                          : Icons.description_outlined,
                    ),
                    title: Text(sidecar.fileName),
                    subtitle: Text(
                      '${sidecar.databaseExists ? 'Database exists' : 'Database is missing'}'
                      ' • ${_formatBytes(sidecar.sizeBytes)}'
                      '${sidecar.lastModified == null ? '' : ' • ${sidecar.lastModified!.toLocal()}'}',
                    ),
                    trailing: sidecar.isStale
                        ? TextButton(
                            onPressed: () => _confirmDeleteSidecar(sidecar),
                            child: const Text('Delete'),
                          )
                        : null,
                  ),
              if (stale.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '${stale.length} sidecar file(s) belong to missing databases.',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ]),
            if (_report.warnings.isNotEmpty)
              _section(theme, 'Warnings', <Widget>[
                for (final warning in _report.warnings)
                  Text(
                    warning,
                    style: TextStyle(color: theme.colorScheme.error),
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

  Widget _line(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(width: 140, child: Text(label)),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
  }

  Future<void> _refresh() async {
    setState(() => _busy = true);
    try {
      final report = await widget.onRefresh();
      if (mounted) {
        setState(() {
          _report = report;
          _message = 'Refreshed.';
        });
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _message = 'Refresh failed: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmAnalyze() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Run ANALYZE?'),
        content: const Text(
          'ANALYZE recomputes planner statistics for the open database. '
          'It does not change table data and is safe to repeat.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Run ANALYZE'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    setState(() => _busy = true);
    try {
      await widget.onAnalyze();
      if (mounted) {
        setState(() => _message = 'ANALYZE completed.');
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _message = 'ANALYZE failed: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmDeleteSidecar(WorkspaceSidecar sidecar) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete stale sidecar?'),
        content: Text(
          'Delete ${sidecar.fileName}? Its database '
          '${sidecar.databasePath} no longer exists.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await widget.onDeleteSidecar(sidecar);
      await _refresh();
    } on Object catch (error) {
      if (mounted) {
        setState(() => _message = 'Delete failed: $error');
      }
    }
  }

  Future<void> _copyVacuumCommand() async {
    await Clipboard.setData(ClipboardData(text: widget.vacuumCommand));
    if (mounted) {
      setState(() => _message = 'VACUUM command copied.');
    }
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GiB';
  }
}
