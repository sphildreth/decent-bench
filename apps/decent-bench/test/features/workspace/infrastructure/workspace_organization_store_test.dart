import 'dart:io';

import 'package:decent_bench/features/workspace/domain/workspace_organization.dart';
import 'package:decent_bench/features/workspace/infrastructure/workspace_organization_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late FileWorkspaceOrganizationStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('workspace-org');
    store = FileWorkspaceOrganizationStore(rootOverride: tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('missing file returns an empty organization', () async {
    expect((await store.load('/tmp/app.ddb')).sessions, isEmpty);
  });

  test('saves and loads per database', () async {
    final now = DateTime.utc(2026, 12, 8);
    final organization = WorkspaceOrganization.empty.upsertBookmark(
      WorkspaceBookmark(
        id: 'b1',
        name: 'Customers',
        kind: WorkspaceBookmarkKind.table,
        target: 'customers',
        note: '',
        createdAt: now,
      ),
    );
    await store.save('/tmp/app.ddb', organization);
    final loaded = await store.load('/tmp/app.ddb');
    expect(loaded.bookmarks.single.name, 'Customers');
    expect((await store.load('/tmp/other.ddb')).bookmarks, isEmpty);
    expect(
      store.describeLocation('/tmp/app.ddb'),
      endsWith('-workspace-organization.json'),
    );
  });
}
