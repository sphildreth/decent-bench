import 'package:decent_bench/features/workspace/domain/query_workflow_models.dart';
import 'package:flutter_test/flutter_test.dart';

QueryWorkflowStep _step(String id, String sql) {
  return QueryWorkflowStep(
    id: id,
    title: 'Step $id',
    sql: sql,
    parameterJson: '[]',
  );
}

QueryWorkflow _workflow({
  String id = 'workflow-1',
  String name = 'Nightly cleanup',
  String description = '',
  List<QueryWorkflowStep>? steps,
}) {
  final now = DateTime.utc(2026, 12, 8, 10, 30);
  return QueryWorkflow(
    id: id,
    name: name,
    description: description,
    steps:
        steps ??
        <QueryWorkflowStep>[
          _step('step-1', 'DELETE FROM sessions;'),
          _step('step-2', 'SELECT COUNT(*) FROM tasks;'),
        ],
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('QueryWorkflowStep', () {
    test('round-trips through JSON', () {
      final step = QueryWorkflowStep(
        id: 'step-1',
        title: 'Tasks',
        sql: 'SELECT * FROM tasks WHERE id = ?',
        parameterJson: '[42]',
      );
      final restored = QueryWorkflowStep.fromJson(step.toJson());
      expect(restored.id, step.id);
      expect(restored.title, step.title);
      expect(restored.sql, step.sql);
      expect(restored.parameterJson, step.parameterJson);
    });

    test('handles missing JSON fields', () {
      final restored = QueryWorkflowStep.fromJson(const <String, Object?>{});
      expect(restored.id, isEmpty);
      expect(restored.title, isEmpty);
      expect(restored.sql, isEmpty);
      expect(restored.parameterJson, isEmpty);
    });
  });

  group('QueryWorkflow', () {
    test('round-trips through JSON', () {
      final workflow = _workflow(description: 'Cleanup');
      final restored = QueryWorkflow.fromJson(workflow.toJson());
      expect(restored.id, workflow.id);
      expect(restored.name, workflow.name);
      expect(restored.description, workflow.description);
      expect(restored.steps, hasLength(2));
      expect(restored.steps.first.sql, 'DELETE FROM sessions;');
      expect(restored.steps.last.parameterJson, '[]');
      expect(restored.createdAt, workflow.createdAt);
      expect(restored.updatedAt, workflow.updatedAt);
    });

    test('copyWith replaces only the supplied fields', () {
      final workflow = _workflow();
      final updated = workflow.copyWith(
        name: 'Renamed',
        steps: <QueryWorkflowStep>[_step('step-3', 'SELECT 3;')],
      );
      expect(updated.name, 'Renamed');
      expect(updated.id, workflow.id);
      expect(updated.description, workflow.description);
      expect(updated.steps.single.id, 'step-3');
      expect(updated.createdAt, workflow.createdAt);
    });

    test('validates name, steps, and SQL', () {
      expect(_workflow().validate(), isEmpty);
      expect(_workflow().isValid, isTrue);

      final noName = _workflow(name: '   ');
      expect(noName.validate(), contains('Workflow name is required.'));
      expect(noName.isValid, isFalse);

      final noSteps = _workflow(steps: const <QueryWorkflowStep>[]);
      expect(
        noSteps.validate(),
        contains('A workflow needs at least one step.'),
      );

      final blankSql = _workflow(
        steps: <QueryWorkflowStep>[
          _step('step-1', '   '),
          _step('step-2', 'SELECT 1;'),
        ],
      );
      expect(blankSql.validate(), <String>['Step 1 needs SQL.']);
    });

    test('validateOrThrow throws a FormatException with the messages', () {
      final invalid = _workflow(name: '');
      expect(
        () => invalid.validateOrThrow(),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            contains('Workflow name is required.'),
          ),
        ),
      );
      expect(() => _workflow().validateOrThrow(), returnsNormally);
    });
  });

  group('QueryWorkflowLibrary', () {
    test('starts empty and encodes a versioned envelope', () {
      final empty = QueryWorkflowLibrary.empty;
      expect(empty.workflows, isEmpty);
      expect(empty.encode(), contains('"library_version": 1'));

      final library = empty.add(_workflow());
      final decoded = QueryWorkflowLibrary.decode(library.encode());
      expect(decoded.libraryVersion, queryWorkflowLibraryVersion);
      expect(decoded.workflows.single.name, 'Nightly cleanup');
    });

    test('adds, upserts, removes, and looks up by id', () {
      final first = _workflow(id: 'a', name: 'Alpha');
      final second = _workflow(id: 'b', name: 'Bravo');
      var library = QueryWorkflowLibrary.empty.add(first).upsert(second);
      expect(library.workflows.map((workflow) => workflow.id), <String>[
        'a',
        'b',
      ]);

      final renamed = first.copyWith(name: 'Aardvark');
      library = library.upsert(renamed);
      expect(library.workflows, hasLength(2));
      expect(library.byId('a')?.name, 'Aardvark');
      expect(library.workflows.first.id, 'a');
      expect(library.byId('missing'), isNull);

      library = library.remove('a');
      expect(library.workflows.single.id, 'b');
      expect(library.byId('a'), isNull);
    });

    test('keeps workflows sorted by name', () {
      final library = QueryWorkflowLibrary.empty
          .add(_workflow(id: 'z', name: 'zebra'))
          .add(_workflow(id: 'a', name: 'Apple'))
          .add(_workflow(id: 'm', name: 'mango'));
      expect(library.workflows.map((workflow) => workflow.name), <String>[
        'Apple',
        'mango',
        'zebra',
      ]);
    });

    test('rejects an unsupported envelope version', () {
      final json = <String, Object?>{
        'library_version': queryWorkflowLibraryVersion + 1,
        'workflows': const <Object?>[],
      };
      expect(
        () => QueryWorkflowLibrary.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('decode rejects non-object JSON', () {
      expect(
        () => QueryWorkflowLibrary.decode('[]'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('WorkflowReplayProgress and result', () {
    test('exposes the failed step and terminal state', () {
      const failed = WorkflowReplayProgress(
        stepIndex: 1,
        stepCount: 2,
        stepTitle: 'Step two',
        phase: WorkflowReplayPhase.failed,
        message: 'boom',
      );
      const pending = WorkflowReplayProgress(
        stepIndex: 0,
        stepCount: 2,
        stepTitle: 'Step one',
        phase: WorkflowReplayPhase.completed,
      );
      final result = WorkflowReplayResult(
        steps: const <WorkflowReplayProgress>[pending, failed],
        failedStepIndex: 1,
      );
      expect(result.failed, isTrue);
      expect(result.completedSuccessfully, isFalse);
      expect(result.failedStep?.message, 'boom');
      expect(pending.isTerminal, isTrue);
      expect(failed.isTerminal, isTrue);
      expect(
        const WorkflowReplayProgress(
          stepIndex: 0,
          stepCount: 1,
          stepTitle: '',
          phase: WorkflowReplayPhase.running,
        ).isTerminal,
        isFalse,
      );
    });
  });
}
