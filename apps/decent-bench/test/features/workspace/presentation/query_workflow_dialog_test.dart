import 'package:decent_bench/features/workspace/domain/query_tab_models.dart';
import 'package:decent_bench/features/workspace/domain/query_workflow_models.dart';
import 'package:decent_bench/features/workspace/presentation/query_workflow_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void useLargeSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('records, saves, replays, and deletes a workflow', (
    tester,
  ) async {
    useLargeSurface(tester);

    var library = QueryWorkflowLibrary.empty;
    QueryWorkflow? savedWorkflow;
    QueryWorkflow? deletedWorkflow;
    QueryWorkflow? replayedWorkflow;
    var closed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return QueryWorkflowDialog(
                library: library,
                activeTab: QueryTabState.initial(
                  id: 'tab-1',
                  title: 'Tasks',
                  sql: 'SELECT * FROM tasks;',
                  parameterJson: '[7]',
                ),
                onSave: (workflow) async {
                  savedWorkflow = workflow;
                  library = library.upsert(workflow);
                  setState(() {});
                },
                onDelete: (workflow) async {
                  deletedWorkflow = workflow;
                  library = library.remove(workflow.id);
                  setState(() {});
                },
                onReplay: (workflow) async {
                  replayedWorkflow = workflow;
                  return WorkflowReplayResult(
                    steps: <WorkflowReplayProgress>[
                      WorkflowReplayProgress(
                        stepIndex: 0,
                        stepCount: workflow.steps.length,
                        stepTitle: workflow.steps.first.title,
                        phase: WorkflowReplayPhase.failed,
                        message: 'syntax error',
                      ),
                    ],
                    failedStepIndex: 0,
                  );
                },
                onClose: () => closed = true,
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('No workflows recorded yet'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('workflow.record')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('workflow.nameField')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('workflow.nameField')),
      'Nightly cleanup',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('workflow.descriptionField')),
      'Runs at midnight',
    );
    await tester.tap(find.byKey(const ValueKey<String>('workflow.nameSubmit')));
    await tester.pumpAndSettle();

    expect(find.textContaining('SELECT * FROM tasks;'), findsOneWidget);
    expect(find.textContaining('Parameters: [7]'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('workflow.save')));
    await tester.pumpAndSettle();

    expect(savedWorkflow, isNotNull);
    expect(savedWorkflow!.name, 'Nightly cleanup');
    expect(savedWorkflow!.description, 'Runs at midnight');
    expect(savedWorkflow!.steps, hasLength(1));
    expect(savedWorkflow!.steps.single.sql, 'SELECT * FROM tasks;');
    expect(savedWorkflow!.steps.single.parameterJson, '[7]');
    expect(savedWorkflow!.steps.single.title, 'Tasks');

    await tester.tap(find.byKey(const ValueKey<String>('workflow.replay')));
    await tester.pumpAndSettle();

    expect(replayedWorkflow?.id, savedWorkflow!.id);
    expect(
      find.textContaining('Step 1 (Tasks) failed: syntax error'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('workflow.delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete workflow'));
    await tester.pumpAndSettle();

    expect(deletedWorkflow?.id, savedWorkflow!.id);
    expect(find.textContaining('No workflows recorded yet'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('workflow.close')));
    expect(closed, isTrue);
  });

  testWidgets('refuses to record a tab without SQL', (tester) async {
    useLargeSurface(tester);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: QueryWorkflowDialog(
            library: QueryWorkflowLibrary.empty,
            activeTab: QueryTabState.initial(
              id: 'tab-1',
              title: 'Empty',
              sql: '   ',
            ),
            onSave: (workflow) async {},
            onDelete: (workflow) async {},
            onReplay: (workflow) async => const WorkflowReplayResult(),
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('workflow.record')));
    await tester.pumpAndSettle();

    expect(find.text('The active tab has no SQL to record.'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('workflow.nameField')),
      findsNothing,
    );
  });
}
