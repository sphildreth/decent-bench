import 'dart:async';

import 'package:decent_bench/features/workspace/application/query_workflow_runner.dart';
import 'package:decent_bench/features/workspace/domain/query_workflow_models.dart';
import 'package:flutter_test/flutter_test.dart';

QueryWorkflow _workflow({int stepCount = 3}) {
  final now = DateTime.utc(2026, 12, 8);
  return QueryWorkflow(
    id: 'workflow-1',
    name: 'Workflow',
    steps: <QueryWorkflowStep>[
      for (var index = 0; index < stepCount; index++)
        QueryWorkflowStep(
          id: 'step-$index',
          title: 'Step $index',
          sql: 'SELECT $index;',
        ),
    ],
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('runs steps sequentially in order without overlap', () async {
    final executed = <String>[];
    var active = 0;
    var maxActive = 0;
    final runner = QueryWorkflowRunner(
      executeStep: (step) async {
        active++;
        if (active > maxActive) {
          maxActive = active;
        }
        executed.add(step.id);
        await Future<void>.delayed(const Duration(milliseconds: 2));
        active--;
        return const WorkflowStepOutcome(rowsAffected: 1);
      },
    );
    addTearDown(runner.dispose);

    final result = await runner.run(_workflow());

    expect(executed, <String>['step-0', 'step-1', 'step-2']);
    expect(maxActive, 1);
    expect(result.failed, isFalse);
    expect(result.cancelled, isFalse);
    expect(result.completedSuccessfully, isTrue);
    expect(result.steps.map((step) => step.phase), <WorkflowReplayPhase>[
      WorkflowReplayPhase.completed,
      WorkflowReplayPhase.completed,
      WorkflowReplayPhase.completed,
    ]);
  });

  test(
    'emits pending, then running/completed progress for every step',
    () async {
      final runner = QueryWorkflowRunner(
        executeStep: (step) async => const WorkflowStepOutcome(rowsAffected: 4),
      );
      addTearDown(runner.dispose);
      final events = <WorkflowReplayProgress>[];
      final subscription = runner.progress.listen(events.add);
      addTearDown(subscription.cancel);

      final result = await runner.run(_workflow());
      await pumpEventQueue();

      expect(events.map((event) => event.phase), <WorkflowReplayPhase>[
        WorkflowReplayPhase.pending,
        WorkflowReplayPhase.pending,
        WorkflowReplayPhase.pending,
        WorkflowReplayPhase.running,
        WorkflowReplayPhase.completed,
        WorkflowReplayPhase.running,
        WorkflowReplayPhase.completed,
        WorkflowReplayPhase.running,
        WorkflowReplayPhase.completed,
      ]);
      expect(events.take(3).map((event) => event.stepIndex), <int>[0, 1, 2]);
      expect(events.first.stepCount, 3);
      expect(events.first.stepTitle, 'Step 0');
      expect(events.last.rowsAffected, 4);
      expect(result.steps, hasLength(3));
    },
  );

  test('stops on the first failed step and does not run later steps', () async {
    final executed = <String>[];
    final runner = QueryWorkflowRunner(
      executeStep: (step) async {
        executed.add(step.id);
        if (step.id == 'step-1') {
          return const WorkflowStepOutcome.failure(
            message: 'constraint failed',
          );
        }
        return const WorkflowStepOutcome();
      },
    );
    addTearDown(runner.dispose);

    final result = await runner.run(_workflow());

    expect(executed, <String>['step-0', 'step-1']);
    expect(result.failed, isTrue);
    expect(result.failedStepIndex, 1);
    expect(result.failedStep?.message, 'constraint failed');
    expect(result.steps, hasLength(3));
    expect(result.steps[1].phase, WorkflowReplayPhase.failed);
    expect(result.steps[2].phase, WorkflowReplayPhase.pending);
    expect(result.cancelled, isFalse);
  });

  test('treats a thrown executor error as a failed step', () async {
    final executed = <String>[];
    final runner = QueryWorkflowRunner(
      executeStep: (step) async {
        executed.add(step.id);
        if (step.id == 'step-1') {
          throw StateError('boom');
        }
        return const WorkflowStepOutcome();
      },
    );
    addTearDown(runner.dispose);

    final result = await runner.run(_workflow());

    expect(executed, <String>['step-0', 'step-1']);
    expect(result.failedStepIndex, 1);
    expect(result.failedStep?.message, contains('boom'));
    expect(result.steps[2].phase, WorkflowReplayPhase.pending);
  });

  test('cancels between steps using the injected predicate', () async {
    final executed = <String>[];
    final runner = QueryWorkflowRunner(
      executeStep: (step) async {
        executed.add(step.id);
        return const WorkflowStepOutcome();
      },
      isCancelled: () => executed.isNotEmpty,
    );
    addTearDown(runner.dispose);

    final result = await runner.run(_workflow());

    expect(executed, <String>['step-0']);
    expect(result.cancelled, isTrue);
    expect(result.failed, isFalse);
    expect(result.steps[1].phase, WorkflowReplayPhase.cancelled);
    expect(result.steps[2].phase, WorkflowReplayPhase.pending);
    expect(result.steps[0].phase, WorkflowReplayPhase.completed);
  });

  test('requestCancel stops before the next step (Stop button path)', () async {
    final executed = <String>[];
    late final QueryWorkflowRunner runner;
    runner = QueryWorkflowRunner(
      executeStep: (step) async {
        executed.add(step.id);
        runner.requestCancel();
        return const WorkflowStepOutcome();
      },
    );
    addTearDown(runner.dispose);

    final result = await runner.run(_workflow());

    expect(executed, <String>['step-0']);
    expect(result.cancelled, isTrue);
    expect(result.steps[1].phase, WorkflowReplayPhase.cancelled);
  });

  test('cancels before the first step when already cancelled', () async {
    var executed = 0;
    final runner = QueryWorkflowRunner(
      executeStep: (step) async {
        executed++;
        return const WorkflowStepOutcome();
      },
      isCancelled: () => true,
    );
    addTearDown(runner.dispose);

    final result = await runner.run(_workflow());

    expect(executed, 0);
    expect(result.cancelled, isTrue);
    expect(result.steps.first.phase, WorkflowReplayPhase.cancelled);
  });

  test('rejects concurrent runs and use after dispose', () async {
    final completer = Completer<void>();
    final runner = QueryWorkflowRunner(
      executeStep: (step) async {
        await completer.future;
        return const WorkflowStepOutcome();
      },
    );
    final running = runner.run(_workflow(stepCount: 1));
    await expectLater(runner.run(_workflow()), throwsStateError);
    completer.complete();
    await running;
    expect(runner.isRunning, isFalse);

    await runner.dispose();
    await expectLater(runner.run(_workflow()), throwsStateError);
  });
}
