import 'dart:async';

import '../domain/query_workflow_models.dart';

/// Executes a single workflow step. Wiring supplies this callback so the
/// runner never talks to a database or controller directly.
typedef WorkflowStepExecutor = Future<WorkflowStepOutcome> Function(
  QueryWorkflowStep step,
);

/// Replays a [QueryWorkflow] step by step, strictly sequentially.
///
/// The runner is pure Dart: it owns no database handle and no Flutter state.
/// Each step is handed to the injected executor; progress is published on
/// [progress] and the final per-step state is returned from [run].
///
/// Cancellation is checked between steps via the injected `isCancelled`
/// predicate and can also be requested with [requestCancel] (the Stop button
/// path). An in-flight step is always allowed to finish; later steps do not
/// start.
class QueryWorkflowRunner {
  QueryWorkflowRunner({
    required this._executeStep,
    bool Function()? isCancelled,
  }) : _isCancelled = isCancelled ?? _neverCancelled,
       _controller = StreamController<WorkflowReplayProgress>.broadcast();

  static bool _neverCancelled() => false;

  final WorkflowStepExecutor _executeStep;
  final bool Function() _isCancelled;
  final StreamController<WorkflowReplayProgress> _controller;

  bool _running = false;
  bool _stopRequested = false;

  /// Live progress updates for the current or most recent replay.
  Stream<WorkflowReplayProgress> get progress => _controller.stream;

  bool get isRunning => _running;

  /// Requests cancellation before the next step starts.
  void requestCancel() {
    _stopRequested = true;
  }

  /// Alias for [requestCancel].
  void cancel() => requestCancel();

  /// Emits [WorkflowReplayPhase.pending] for every step, then drives them in
  /// order. Never runs two steps concurrently.
  Future<WorkflowReplayResult> run(QueryWorkflow workflow) async {
    if (_running) {
      throw StateError('QueryWorkflowRunner is already running.');
    }
    if (_controller.isClosed) {
      throw StateError('QueryWorkflowRunner has been disposed.');
    }

    _running = true;
    _stopRequested = false;
    final steps = workflow.steps;
    final stepCount = steps.length;
    final latest = <int, WorkflowReplayProgress>{};

    void emit(WorkflowReplayProgress progress) {
      latest[progress.stepIndex] = progress;
      if (!_controller.isClosed) {
        _controller.add(progress);
      }
    }

    try {
      for (var index = 0; index < stepCount; index++) {
        emit(
          WorkflowReplayProgress(
            stepIndex: index,
            stepCount: stepCount,
            stepTitle: steps[index].title,
            phase: WorkflowReplayPhase.pending,
          ),
        );
      }

      for (var index = 0; index < stepCount; index++) {
        final step = steps[index];
        if (_stopRequested || _isCancelled()) {
          emit(
            WorkflowReplayProgress(
              stepIndex: index,
              stepCount: stepCount,
              stepTitle: step.title,
              phase: WorkflowReplayPhase.cancelled,
              message: 'Replay stopped before this step ran.',
            ),
          );
          return _buildResult(steps, latest, cancelled: true);
        }

        emit(
          WorkflowReplayProgress(
            stepIndex: index,
            stepCount: stepCount,
            stepTitle: step.title,
            phase: WorkflowReplayPhase.running,
          ),
        );

        final stopwatch = Stopwatch()..start();
        WorkflowStepOutcome outcome;
        try {
          outcome = await _executeStep(step);
        } catch (error) {
          outcome = WorkflowStepOutcome.failure(message: 'Step threw: $error');
        }
        stopwatch.stop();

        if (outcome.failed) {
          emit(
            WorkflowReplayProgress(
              stepIndex: index,
              stepCount: stepCount,
              stepTitle: step.title,
              phase: WorkflowReplayPhase.failed,
              message: outcome.message.trim().isEmpty
                  ? 'Step failed.'
                  : outcome.message,
              rowsAffected: outcome.rowsAffected,
              elapsed: stopwatch.elapsed,
            ),
          );
          return _buildResult(steps, latest, failedStepIndex: index);
        }

        emit(
          WorkflowReplayProgress(
            stepIndex: index,
            stepCount: stepCount,
            stepTitle: step.title,
            phase: WorkflowReplayPhase.completed,
            message: outcome.message,
            rowsAffected: outcome.rowsAffected,
            elapsed: stopwatch.elapsed,
          ),
        );
      }

      return _buildResult(steps, latest);
    } finally {
      _running = false;
    }
  }

  /// Closes the progress stream. The runner cannot be used afterwards.
  Future<void> dispose() async {
    _stopRequested = true;
    await _controller.close();
  }

  WorkflowReplayResult _buildResult(
    List<QueryWorkflowStep> steps,
    Map<int, WorkflowReplayProgress> latest, {
    bool cancelled = false,
    int? failedStepIndex,
  }) {
    final resultSteps = <WorkflowReplayProgress>[
      for (var index = 0; index < steps.length; index++)
        latest[index] ??
            WorkflowReplayProgress(
              stepIndex: index,
              stepCount: steps.length,
              stepTitle: steps[index].title,
              phase: WorkflowReplayPhase.pending,
            ),
    ];
    return WorkflowReplayResult(
      steps: List<WorkflowReplayProgress>.unmodifiable(resultSteps),
      cancelled: cancelled,
      failedStepIndex: failedStepIndex,
    );
  }
}
