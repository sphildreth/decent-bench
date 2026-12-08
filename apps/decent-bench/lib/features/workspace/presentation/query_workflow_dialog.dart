import 'dart:async';

import 'package:flutter/material.dart';

import '../domain/query_tab_models.dart';
import '../domain/query_workflow_models.dart';

/// Records named SQL workflows from the active query tab and replays them.
///
/// The dialog intentionally holds no controller, gateway, or database
/// references. Saving, deleting, and replaying are delegated to the injected
/// callbacks, and replay progress can be streamed in from the caller's
/// [QueryWorkflowRunner]. Recording copies only the active tab's SQL,
/// parameter JSON, and title; no other editor content or credentials are read.
class QueryWorkflowDialog extends StatefulWidget {
  const QueryWorkflowDialog({
    super.key,
    required this.library,
    required this.activeTab,
    required this.onSave,
    required this.onDelete,
    required this.onReplay,
    required this.onClose,
    this.onCancelReplay,
    this.replayProgress,
  });

  final QueryWorkflowLibrary library;
  final QueryTabState activeTab;
  final Future<void> Function(QueryWorkflow workflow) onSave;
  final Future<void> Function(QueryWorkflow workflow) onDelete;
  final Future<WorkflowReplayResult> Function(QueryWorkflow workflow) onReplay;
  final VoidCallback onClose;

  /// Stops the in-flight replay. Wiring should call
  /// `QueryWorkflowRunner.requestCancel` so no further step starts.
  final Future<void> Function()? onCancelReplay;

  /// Optional live step progress emitted by the caller's runner for the
  /// current replay.
  final Stream<WorkflowReplayProgress>? replayProgress;

  @override
  State<QueryWorkflowDialog> createState() => _QueryWorkflowDialogState();
}

class _QueryWorkflowDialogState extends State<QueryWorkflowDialog> {
  late QueryWorkflowLibrary _library = widget.library;
  String? _selectedId;
  QueryWorkflow? _draft;
  QueryWorkflow? _replayWorkflow;
  WorkflowReplayResult? _lastResult;
  final Map<int, WorkflowReplayProgress> _liveProgress =
      <int, WorkflowReplayProgress>{};
  StreamSubscription<WorkflowReplayProgress>? _progressSubscription;
  bool _busy = false;
  bool _replaying = false;
  String? _error;

  @override
  void didUpdateWidget(covariant QueryWorkflowDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.library, widget.library)) {
      _library = widget.library;
      final selectedId = _selectedId;
      if (selectedId != null && _library.byId(selectedId) == null) {
        _selectedId = null;
      }
    }
  }

  @override
  void dispose() {
    _progressSubscription?.cancel();
    super.dispose();
  }

  QueryWorkflow? get _selectedSaved {
    final selectedId = _selectedId;
    return selectedId == null ? null : _library.byId(selectedId);
  }

  QueryWorkflow? get _displayedWorkflow => _draft ?? _selectedSaved;

  bool get _interactionsDisabled => _busy || _replaying;

  Future<void> _recordCurrentTab() async {
    final sql = widget.activeTab.sql;
    if (sql.trim().isEmpty) {
      setState(() => _error = 'The active tab has no SQL to record.');
      return;
    }

    final now = DateTime.now().toUtc();
    var draft = _draft;
    if (draft == null) {
      final selected = _selectedSaved;
      if (selected != null) {
        // Editing a saved workflow: keep its identity so Save updates it.
        draft = selected;
      } else {
        final details = await _promptForDetails(
          title: 'Name this workflow',
          initialName: widget.activeTab.title.trim(),
        );
        if (details == null || !mounted) {
          return;
        }
        draft = QueryWorkflow(
          id: generateQueryWorkflowId(),
          name: details.name,
          description: details.description,
          steps: const <QueryWorkflowStep>[],
          createdAt: now,
          updatedAt: now,
        );
      }
    }

    final rawTitle = widget.activeTab.title.trim();
    final step = QueryWorkflowStep(
      id: generateQueryWorkflowId(),
      title: rawTitle.isEmpty ? 'Step ${draft.steps.length + 1}' : rawTitle,
      sql: sql,
      parameterJson: widget.activeTab.parameterJson,
    );
    final updatedDraft = draft.copyWith(
      steps: <QueryWorkflowStep>[...draft.steps, step],
      updatedAt: now,
    );
    setState(() {
      _draft = updatedDraft;
      _selectedId = _selectedId ?? updatedDraft.id;
      _lastResult = null;
      _replayWorkflow = null;
      _liveProgress.clear();
      _error = null;
    });
  }

  Future<void> _renameDraft() async {
    final draft = _draft;
    if (draft == null) {
      return;
    }
    final details = await _promptForDetails(
      title: 'Edit workflow',
      initialName: draft.name,
      initialDescription: draft.description,
      submitLabel: 'Apply',
    );
    if (details == null || !mounted) {
      return;
    }
    setState(() {
      _draft = draft.copyWith(
        name: details.name,
        description: details.description,
        updatedAt: DateTime.now().toUtc(),
      );
      _error = null;
    });
  }

  void _removeDraftStep(int index) {
    final draft = _draft;
    if (draft == null || index < 0 || index >= draft.steps.length) {
      return;
    }
    final steps = <QueryWorkflowStep>[...draft.steps]..removeAt(index);
    setState(() {
      _draft = draft.copyWith(steps: steps, updatedAt: DateTime.now().toUtc());
      _lastResult = null;
      _replayWorkflow = null;
      _liveProgress.clear();
      _error = null;
    });
  }

  void _discardDraft() {
    setState(() {
      _draft = null;
      final selectedId = _selectedId;
      if (selectedId != null && _library.byId(selectedId) == null) {
        _selectedId = null;
      }
      _lastResult = null;
      _replayWorkflow = null;
      _liveProgress.clear();
      _error = null;
    });
  }

  Future<void> _save() async {
    final draft = _draft;
    if (draft == null || _interactionsDisabled) {
      return;
    }
    final errors = draft.validate();
    if (errors.isNotEmpty) {
      setState(() => _error = errors.join(' '));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSave(draft);
      if (!mounted) {
        return;
      }
      setState(() {
        _library = _library.upsert(draft);
        _selectedId = draft.id;
        _draft = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not save workflow: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _delete() async {
    final workflow = _selectedSaved;
    if (workflow == null || _interactionsDisabled) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete workflow?'),
        content: Text('Delete "${workflow.name}"? This cannot be undone.'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete workflow'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onDelete(workflow);
      if (!mounted) {
        return;
      }
      setState(() {
        _library = _library.remove(workflow.id);
        if (_selectedId == workflow.id) {
          _selectedId = null;
        }
        if (_replayWorkflow?.id == workflow.id) {
          _replayWorkflow = null;
          _lastResult = null;
          _liveProgress.clear();
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not delete workflow: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _replay() async {
    final workflow = _displayedWorkflow;
    if (workflow == null || _replaying || _busy) {
      return;
    }
    final errors = workflow.validate();
    if (errors.isNotEmpty) {
      setState(() => _error = errors.join(' '));
      return;
    }

    setState(() {
      _replaying = true;
      _error = null;
      _lastResult = null;
      _replayWorkflow = workflow;
      _liveProgress.clear();
    });

    final progressStream = widget.replayProgress;
    if (progressStream != null) {
      _progressSubscription = progressStream.listen(
        (progress) {
          if (!mounted) {
            return;
          }
          setState(() => _liveProgress[progress.stepIndex] = progress);
        },
        onError: (Object error) {
          if (!mounted) {
            return;
          }
          setState(() => _error = 'Replay progress error: $error');
        },
      );
    }

    try {
      final result = await widget.onReplay(workflow);
      if (!mounted) {
        return;
      }
      setState(() {
        _lastResult = result;
        for (final progress in result.steps) {
          _liveProgress[progress.stepIndex] = progress;
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Replay failed: $error');
      }
    } finally {
      await _progressSubscription?.cancel();
      _progressSubscription = null;
      if (mounted) {
        setState(() => _replaying = false);
      }
    }
  }

  Future<void> _stopReplay() async {
    final cancel = widget.onCancelReplay;
    if (cancel == null) {
      return;
    }
    try {
      await cancel();
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not stop replay: $error');
      }
    }
  }

  Future<({String name, String description})?> _promptForDetails({
    required String title,
    String initialName = '',
    String initialDescription = '',
    String submitLabel = 'Create',
  }) {
    return showDialog<({String name, String description})>(
      context: context,
      builder: (dialogContext) => _WorkflowDetailsPrompt(
        title: title,
        initialName: initialName,
        initialDescription: initialDescription,
        submitLabel: submitLabel,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final workflow = _displayedWorkflow;
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.playlist_play_outlined),
          SizedBox(width: 8),
          Text('Query workflows'),
        ],
      ),
      content: SizedBox(
        width: 1000,
        height: 640,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (_error != null)
              _ErrorBanner(
                message: _error!,
                onDismiss: () => setState(() => _error = null),
              ),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(width: 320, child: _buildLibraryPane()),
                  const VerticalDivider(width: 1),
                  Expanded(child: _buildDetailPane(workflow)),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('workflow.close'),
          onPressed: widget.onClose,
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildLibraryPane() {
    final draft = _draft;
    final hasItems = _library.workflows.isNotEmpty || draft != null;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          FilledButton.tonalIcon(
            key: const ValueKey<String>('workflow.record'),
            onPressed: _interactionsDisabled ? null : _recordCurrentTab,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Record current tab as step'),
          ),
          const SizedBox(height: 8),
          Text(
            'Active tab: ${widget.activeTab.title}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          const Divider(height: 1),
          Expanded(
            child: hasItems
                ? ListView(
                    children: <Widget>[
                      if (draft != null)
                        ListTile(
                          key: const ValueKey<String>('workflow.draft'),
                          selected: true,
                          leading: const Icon(Icons.edit_note, size: 20),
                          title: Text(
                            draft.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            'Unsaved · ${draft.steps.length} step(s)',
                          ),
                        ),
                      for (final workflow in _library.workflows)
                        ListTile(
                          key: ValueKey<String>('workflow.item.${workflow.id}'),
                          selected: draft == null && _selectedId == workflow.id,
                          leading: const Icon(Icons.playlist_play, size: 20),
                          title: Text(
                            workflow.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('${workflow.steps.length} step(s)'),
                          onTap: _interactionsDisabled || draft != null
                              ? null
                              : () => _selectWorkflow(workflow),
                        ),
                    ],
                  )
                : Center(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No workflows recorded yet.\n'
                        'Record the active query tab to start one.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  void _selectWorkflow(QueryWorkflow workflow) {
    setState(() {
      _selectedId = workflow.id;
      _draft = null;
      _lastResult = null;
      _replayWorkflow = null;
      _liveProgress.clear();
      _error = null;
    });
  }

  Widget _buildDetailPane(QueryWorkflow? workflow) {
    if (workflow == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Select a workflow to replay it, or record the active tab '
            'as the first step of a new one.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      );
    }

    final isDraft = _draft != null;
    final progress = _progressFor(workflow);
    final failedStep = _lastResult?.failedStep;
    final result = _lastResult;
    return Padding(
      padding: const EdgeInsets.only(left: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      isDraft ? '${workflow.name} (unsaved)' : workflow.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    if (workflow.description.trim().isNotEmpty)
                      Text(
                        workflow.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
              ),
              if (isDraft)
                IconButton(
                  key: const ValueKey<String>('workflow.rename'),
                  tooltip: 'Edit name and description',
                  onPressed: _interactionsDisabled ? null : _renameDraft,
                  icon: const Icon(Icons.edit_outlined, size: 20),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              if (isDraft)
                FilledButton.icon(
                  key: const ValueKey<String>('workflow.save'),
                  onPressed: _interactionsDisabled ? null : _save,
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: const Text('Save workflow'),
                ),
              if (isDraft)
                TextButton(
                  key: const ValueKey<String>('workflow.discard'),
                  onPressed: _interactionsDisabled ? null : _discardDraft,
                  child: const Text('Discard'),
                ),
              OutlinedButton.icon(
                key: const ValueKey<String>('workflow.replay'),
                onPressed: _interactionsDisabled || workflow.steps.isEmpty
                    ? null
                    : _replay,
                icon: const Icon(Icons.play_arrow_outlined, size: 18),
                label: const Text('Replay'),
              ),
              if (_replaying && widget.onCancelReplay != null)
                TextButton.icon(
                  key: const ValueKey<String>('workflow.stop'),
                  onPressed: _stopReplay,
                  icon: const Icon(Icons.stop_circle_outlined, size: 18),
                  label: const Text('Stop'),
                ),
              if (!isDraft)
                TextButton.icon(
                  key: const ValueKey<String>('workflow.delete'),
                  onPressed: _interactionsDisabled ? null : _delete,
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: const Text('Delete'),
                ),
            ],
          ),
          if (_replaying) ...<Widget>[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          if (failedStep != null) ...<Widget>[
            const SizedBox(height: 8),
            _ReplayBanner(
              icon: Icons.error_outline,
              color: Theme.of(context).colorScheme.errorContainer,
              onColor: Theme.of(context).colorScheme.onErrorContainer,
              message:
                  'Step ${failedStep.stepIndex + 1} '
                  '(${failedStep.stepTitle}) failed: ${failedStep.message}',
            ),
          ] else if (result != null && result.cancelled) ...<Widget>[
            const SizedBox(height: 8),
            _ReplayBanner(
              icon: Icons.stop_circle_outlined,
              color: Theme.of(context).colorScheme.secondaryContainer,
              onColor: Theme.of(context).colorScheme.onSecondaryContainer,
              message: 'Replay stopped before every step ran.',
            ),
          ] else if (result != null) ...<Widget>[
            const SizedBox(height: 8),
            _ReplayBanner(
              icon: Icons.check_circle_outline,
              color: Theme.of(context).colorScheme.tertiaryContainer,
              onColor: Theme.of(context).colorScheme.onTertiaryContainer,
              message: 'Replay completed: ${result.steps.length} step(s) ran.',
            ),
          ],
          const SizedBox(height: 8),
          const Divider(height: 1),
          Expanded(
            child: ListView.builder(
              itemCount: workflow.steps.length,
              itemBuilder: (context, index) {
                final step = workflow.steps[index];
                return _buildStepTile(
                  step: step,
                  progress: progress[index],
                  index: index,
                  editable: isDraft && !_interactionsDisabled,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  List<WorkflowReplayProgress> _progressFor(QueryWorkflow workflow) {
    final isCurrentReplay = _replayWorkflow?.id == workflow.id;
    final resultSteps = <int, WorkflowReplayProgress>{
      if (isCurrentReplay)
        for (final progress
            in _lastResult?.steps ?? const <WorkflowReplayProgress>[])
          progress.stepIndex: progress,
    };
    return <WorkflowReplayProgress>[
      for (var index = 0; index < workflow.steps.length; index++)
        (isCurrentReplay ? _liveProgress[index] : null) ??
            resultSteps[index] ??
            WorkflowReplayProgress(
              stepIndex: index,
              stepCount: workflow.steps.length,
              stepTitle: workflow.steps[index].title,
              phase: WorkflowReplayPhase.pending,
            ),
    ];
  }

  Widget _buildStepTile({
    required QueryWorkflowStep step,
    required WorkflowReplayProgress progress,
    required int index,
    required bool editable,
  }) {
    final theme = Theme.of(context);
    final color = _phaseColor(theme.colorScheme, progress.phase);
    final details = <String>[
      if (progress.rowsAffected != null) '${progress.rowsAffected} row(s)',
      if (progress.elapsed > Duration.zero)
        '${progress.elapsed.inMilliseconds} ms',
    ].join(' · ');
    return ListTile(
      key: ValueKey<String>('workflow.step.$index'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(_phaseIcon(progress.phase), color: color, size: 22),
      title: Text(
        '${index + 1}. ${step.title.isEmpty ? 'Step' : step.title}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            step.sql,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
          ),
          if (step.parameterJson.trim().isNotEmpty)
            Text(
              'Parameters: ${step.parameterJson}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          if (progress.message.trim().isNotEmpty)
            Text(
              progress.message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (details.isNotEmpty)
            Text(details, style: theme.textTheme.bodySmall),
          if (editable)
            IconButton(
              key: ValueKey<String>('workflow.step.$index.remove'),
              tooltip: 'Remove step',
              onPressed: () => _removeDraftStep(index),
              icon: const Icon(Icons.remove_circle_outline, size: 18),
            ),
        ],
      ),
    );
  }
}

class _WorkflowDetailsPrompt extends StatefulWidget {
  const _WorkflowDetailsPrompt({
    required this.title,
    required this.initialName,
    required this.initialDescription,
    required this.submitLabel,
  });

  final String title;
  final String initialName;
  final String initialDescription;
  final String submitLabel;

  @override
  State<_WorkflowDetailsPrompt> createState() => _WorkflowDetailsPromptState();
}

class _WorkflowDetailsPromptState extends State<_WorkflowDetailsPrompt> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initialName,
  );
  late final TextEditingController _description = TextEditingController(
    text: widget.initialDescription,
  );
  String? _nameError;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = 'Workflow name is required.');
      return;
    }
    Navigator.of(context)
        .pop((name: name, description: _description.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const ValueKey<String>('workflow.nameField'),
              controller: _name,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Workflow name',
                errorText: _nameError,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey<String>('workflow.descriptionField'),
              controller: _description,
              decoration: const InputDecoration(
                labelText: 'Description (optional)',
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('workflow.nameCancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const ValueKey<String>('workflow.nameSubmit'),
          onPressed: _submit,
          child: Text(widget.submitLabel),
        ),
      ],
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.error_outline, color: colors.onErrorContainer, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: colors.onErrorContainer),
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            onPressed: onDismiss,
            icon: Icon(Icons.close, color: colors.onErrorContainer, size: 18),
          ),
        ],
      ),
    );
  }
}

class _ReplayBanner extends StatelessWidget {
  const _ReplayBanner({
    required this.icon,
    required this.color,
    required this.onColor,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final Color onColor;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, color: onColor, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(color: onColor)),
          ),
        ],
      ),
    );
  }
}

IconData _phaseIcon(WorkflowReplayPhase phase) {
  return switch (phase) {
    WorkflowReplayPhase.pending => Icons.radio_button_unchecked,
    WorkflowReplayPhase.running => Icons.autorenew,
    WorkflowReplayPhase.completed => Icons.check_circle_outline,
    WorkflowReplayPhase.failed => Icons.error_outline,
    WorkflowReplayPhase.cancelled => Icons.stop_circle_outlined,
  };
}

Color _phaseColor(ColorScheme colors, WorkflowReplayPhase phase) {
  return switch (phase) {
    WorkflowReplayPhase.pending => colors.onSurfaceVariant,
    WorkflowReplayPhase.running => colors.primary,
    WorkflowReplayPhase.completed => colors.tertiary,
    WorkflowReplayPhase.failed => colors.error,
    WorkflowReplayPhase.cancelled => colors.secondary,
  };
}
