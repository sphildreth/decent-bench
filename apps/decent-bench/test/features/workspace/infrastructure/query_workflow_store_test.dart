import 'dart:convert';
import 'dart:io';

import 'package:decent_bench/features/workspace/domain/query_workflow_models.dart';
import 'package:decent_bench/features/workspace/infrastructure/query_workflow_store.dart';
import 'package:flutter_test/flutter_test.dart';

QueryWorkflow _workflow(String id, String name) {
  final now = DateTime.utc(2026, 12, 8);
  return QueryWorkflow(
    id: id,
    name: name,
    steps: <QueryWorkflowStep>[
      QueryWorkflowStep(
        id: '$id-step',
        title: 'Tab',
        sql: 'SELECT 1;',
        parameterJson: '[1]',
      ),
    ],
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('workflow-store-');
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('missing file loads an empty library', () async {
    final store = FileQueryWorkflowStore(rootOverride: root);
    final loaded = await store.load('/tmp/workspace.ddb');
    expect(loaded.workflows, isEmpty);
  });

  test('saves and loads a per-database library', () async {
    final store = FileQueryWorkflowStore(rootOverride: root);
    final library = QueryWorkflowLibrary.empty
        .add(_workflow('workflow-1', 'Nightly'))
        .add(_workflow('workflow-2', 'Weekly'));

    await store.save('/tmp/workspace.ddb', library);
    final restored = await store.load('/tmp/workspace.ddb');

    expect(restored.workflows, hasLength(2));
    expect(restored.byId('workflow-1')?.name, 'Nightly');
    expect(restored.byId('workflow-2')?.steps.single.parameterJson, '[1]');
    expect(
      await File(store.describeLocation('/tmp/workspace.ddb')).exists(),
      isTrue,
    );
  });

  test('keys the file by base64url of the database path', () async {
    final store = FileQueryWorkflowStore(rootOverride: root);
    final location = store.describeLocation('/tmp/workspace.ddb');
    final fileName = location.split(Platform.pathSeparator).last;

    expect(fileName, endsWith('-workflows.json'));
    final encoded = base64Url
        .encode(utf8.encode('/tmp/workspace.ddb'))
        .replaceAll('=', '');
    expect(fileName, '$encoded-workflows.json');
    expect(await File(location).parent.exists(), isTrue);
  });

  test('creates the root directory when saving', () async {
    final nested = Directory('${root.path}/nested/root');
    final store = FileQueryWorkflowStore(rootOverride: nested);
    await store.save('/tmp/other.ddb', QueryWorkflowLibrary.empty);
    expect(
      await File(store.describeLocation('/tmp/other.ddb')).exists(),
      isTrue,
    );
  });
}
