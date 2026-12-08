import 'dart:async';

import 'package:flutter/material.dart';

import '../application/import_sandbox_service.dart';
import '../domain/import_models.dart';
import '../domain/sandbox_models.dart';
import '../../workspace/domain/schema_models.dart';

/// Runs a dry-run import into a throwaway database and shows the result.
///
/// Returns `true` when the user chooses to apply the same import to the real
/// target.
class ImportSandboxDialog extends StatefulWidget {
  const ImportSandboxDialog({
    super.key,
    required this.request,
    required this.currentSchema,
    this.service,
  });

  final GenericImportRequest request;
  final SchemaSnapshot currentSchema;
  final ImportSandboxService? service;

  @override
  State<ImportSandboxDialog> createState() => _ImportSandboxDialogState();
}

class _ImportSandboxDialogState extends State<ImportSandboxDialog> {
  late final ImportSandboxService _service =
      widget.service ?? ImportSandboxService();
  ImportSandboxPreview? _preview;
  Object? _error;
  bool _running = true;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  Future<void> _run() async {
    try {
      final preview = await _service.preview(
        request: widget.request,
        currentSchema: widget.currentSchema,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _preview = preview;
        _running = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error;
        _running = false;
      });
    }
  }

  Future<void> _cancel() async {
    setState(() {
      _cancelled = true;
    });
    await _service.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return AlertDialog(
      title: const Text('Dry Run (Sandbox)'),
      content: SizedBox(
        width: 720,
        height: 460,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (_running) ...<Widget>[
              const LinearProgressIndicator(),
              const SizedBox(height: 12),
              Text(
                _cancelled
                    ? 'Cancelling the dry run...'
                    : 'Importing into a temporary database...',
              ),
            ],
            if (_error != null) ...<Widget>[
              Text(
                _error.toString(),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (preview != null)
              Expanded(child: _previewBody(context, preview)),
          ],
        ),
      ),
      actions: <Widget>[
        if (_running)
          TextButton(
            onPressed: _cancelled ? null : _cancel,
            child: const Text('Cancel'),
          )
        else ...<Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Discard'),
          ),
          if (preview != null && preview.canApply)
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Apply Import'),
            ),
        ],
      ],
    );
  }

  Widget _previewBody(BuildContext context, ImportSandboxPreview preview) {
    if (preview.rolledBack) {
      return const Text('The dry run rolled back; nothing would be imported.');
    }
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '${preview.tables.length} tables, ${preview.totalRows} rows would '
            'be imported in ${preview.elapsed.inMilliseconds} ms.',
          ),
          const SizedBox(height: 12),
          for (final table in preview.tables)
            ListTile(
              dense: true,
              leading: const Icon(Icons.table_chart_outlined),
              title: Text(table.name),
              subtitle: Text(
                '${table.rowCount} rows, ${table.columns.length} columns',
              ),
            ),
          if (preview.hasConflicts) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              'Name conflicts (apply is blocked):',
              style: TextStyle(
                color: Theme.of(context).colorScheme.error,
                fontWeight: FontWeight.w600,
              ),
            ),
            for (final conflict in preview.conflicts)
              ListTile(
                dense: true,
                leading: Icon(
                  Icons.warning_amber_rounded,
                  color: Theme.of(context).colorScheme.error,
                ),
                title: Text(conflict.tableName),
                subtitle: const Text(
                  'A table with this name already exists in the open database.',
                ),
              ),
          ],
          if (preview.warnings.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            const Text('Warnings'),
            for (final warning in preview.warnings)
              ListTile(
                dense: true,
                leading: const Icon(Icons.info_outline),
                title: Text(warning),
              ),
          ],
          const SizedBox(height: 12),
          const Text(
            'The dry run is advisory. Applying runs the same import against '
            'the real target.',
          ),
        ],
      ),
    );
  }
}
