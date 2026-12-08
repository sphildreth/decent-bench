import 'dart:async';

import 'package:flutter/material.dart';

import '../application/batch_import_controller.dart';
import '../domain/batch_import_models.dart';

/// Modal progress and result surface for a multi-file batch import.
///
/// The dialog owns the batch controller and never blocks the UI thread: the
/// executor runs each item through the worker-backed import pipeline.
class BatchImportDialog extends StatefulWidget {
  const BatchImportDialog({
    super.key,
    required this.targetPath,
    required this.sourcePaths,
    required this.onOpenWizard,
    this.controller,
  });

  final String targetPath;
  final List<String> sourcePaths;

  /// Invoked for items that could not be imported automatically.
  final Future<void> Function(String sourcePath) onOpenWizard;

  /// Injectable for tests.
  final BatchImportController? controller;

  @override
  State<BatchImportDialog> createState() => _BatchImportDialogState();
}

class _BatchImportDialogState extends State<BatchImportDialog> {
  late final BatchImportController _controller =
      widget.controller ??
      BatchImportController(
        executor: GenericBatchImportExecutor(),
        sourcePaths: widget.sourcePaths,
        targetPath: widget.targetPath,
      );
  bool _started = false;
  bool _finished = false;

  @override
  void dispose() {
    if (_controller.isRunning) {
      unawaited(_controller.cancel());
    }
    super.dispose();
  }

  Future<void> _start() async {
    if (_started) {
      return;
    }
    setState(() {
      _started = true;
    });
    await _controller.run(
      onChanged: (_) {
        if (mounted) {
          setState(() {});
        }
      },
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _finished = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final summary = _controller.summary;
    final running = _controller.isRunning;
    final terminal = summary.items.where((item) => item.isTerminal).length;
    return AlertDialog(
      title: const Text('Batch Import'),
      content: SizedBox(
        width: 760,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Importing ${summary.total} files into '
              '${widget.targetPath}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            if (running) ...<Widget>[
              LinearProgressIndicator(
                value: summary.total == 0 ? null : terminal / summary.total,
              ),
              const SizedBox(height: 8),
              Text(
                _controller.isCancelRequested
                    ? 'Cancelling after the current file...'
                    : 'Importing file $terminal of ${summary.total}...',
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: ListView.separated(
                itemCount: summary.items.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, index) {
                  return _BatchItemTile(
                    item: summary.items[index],
                    running: running,
                    onOpenWizard: widget.onOpenWizard,
                  );
                },
              ),
            ),
            if (_finished) ...<Widget>[
              const Divider(height: 24),
              Text(_summaryLine(summary)),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        if (running)
          TextButton(
            onPressed: _controller.isCancelRequested
                ? null
                : () async {
                    await _controller.cancel();
                    if (mounted) {
                      setState(() {});
                    }
                  },
            child: const Text('Cancel'),
          )
        else
          TextButton(
            onPressed: () => Navigator.of(context).pop(_finished),
            child: Text(_finished ? 'Done' : 'Close'),
          ),
        if (!_started)
          FilledButton.icon(
            onPressed: _start,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start Import'),
          ),
      ],
    );
  }

  String _summaryLine(BatchImportSummary summary) {
    final parts = <String>[
      '${summary.succeeded} succeeded',
      if (summary.failed > 0) '${summary.failed} failed',
      if (summary.cancelled > 0) '${summary.cancelled} cancelled',
      if (summary.needsWizard > 0) '${summary.needsWizard} need the wizard',
    ];
    return 'Finished: ${parts.join(', ')}. '
        '${summary.totalRows} rows imported.';
  }
}

class _BatchItemTile extends StatelessWidget {
  const _BatchItemTile({
    required this.item,
    required this.running,
    required this.onOpenWizard,
  });

  final BatchImportItem item;
  final bool running;
  final Future<void> Function(String sourcePath) onOpenWizard;

  @override
  Widget build(BuildContext context) {
    final canOpenWizard =
        !running && item.status == BatchImportItemStatus.needsWizard;
    return ListTile(
      dense: true,
      leading: Icon(
        _iconFor(item.status),
        color: _colorFor(context, item.status),
      ),
      title: Text(item.fileName),
      subtitle: Text(
        item.message ??
            (item.formatLabel == null ? item.sourcePath : item.formatLabel!),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (item.status == BatchImportItemStatus.succeeded)
            Text('${item.rowsCopied} rows'),
          if (canOpenWizard)
            TextButton(
              onPressed: () => onOpenWizard(item.sourcePath),
              child: const Text('Use wizard'),
            ),
        ],
      ),
    );
  }

  IconData _iconFor(BatchImportItemStatus status) {
    return switch (status) {
      BatchImportItemStatus.pending => Icons.schedule,
      BatchImportItemStatus.running => Icons.sync,
      BatchImportItemStatus.succeeded => Icons.check_circle_outline,
      BatchImportItemStatus.failed => Icons.error_outline,
      BatchImportItemStatus.cancelled => Icons.cancel_outlined,
      BatchImportItemStatus.needsWizard => Icons.help_outline,
    };
  }

  Color _colorFor(BuildContext context, BatchImportItemStatus status) {
    final colors = Theme.of(context).colorScheme;
    return switch (status) {
      BatchImportItemStatus.pending => colors.outline,
      BatchImportItemStatus.running => colors.primary,
      BatchImportItemStatus.succeeded => colors.primary,
      BatchImportItemStatus.failed => colors.error,
      BatchImportItemStatus.cancelled => colors.outline,
      BatchImportItemStatus.needsWizard => colors.tertiary,
    };
  }
}
