import 'package:decent_bench/features/workspace/domain/workspace_organization.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final at = DateTime.utc(2026, 12, 8);

  TabSession session(String id, {bool template = false}) {
    return TabSession(
      id: id,
      name: 'Session $id',
      isTemplate: template,
      tabs: const <TabSnapshot>[
        TabSnapshot(title: 'Customers', sql: 'SELECT * FROM customers'),
      ],
      createdAt: at,
      updatedAt: at,
    );
  }

  test('round-trips sessions, bookmarks, and collections', () {
    final organization = WorkspaceOrganization.empty
        .upsertSession(session('s1', template: true))
        .upsertBookmark(
          WorkspaceBookmark(
            id: 'b1',
            name: 'Customers',
            kind: WorkspaceBookmarkKind.table,
            target: 'customers',
            note: 'Main table',
            createdAt: at,
          ),
        )
        .upsertCollection(
          QueryCollection(
            id: 'c1',
            name: 'Reports',
            queryIds: const <String>['q1', 'q2'],
            createdAt: at,
          ),
        );
    final decoded = WorkspaceOrganization.decode(organization.encode());
    expect(decoded.templates.single.id, 's1');
    expect(decoded.normalSessions, isEmpty);
    expect(decoded.bookmarks.single.kind, WorkspaceBookmarkKind.table);
    expect(decoded.collections.single.queryIds, <String>['q1', 'q2']);
  });

  test('upserts by id and removes', () {
    final organization = WorkspaceOrganization.empty
        .upsertSession(session('s1'))
        .upsertSession(session('s1').copyWith(name: 'Renamed'));
    expect(organization.sessions.single.name, 'Renamed');
    expect(organization.removeSession('s1').sessions, isEmpty);
  });

  test('retains newest entries at the cap', () {
    var organization = WorkspaceOrganization.empty;
    for (
      var index = 0;
      index < WorkspaceOrganization.maxSessions + 5;
      index++
    ) {
      organization = organization.upsertSession(session('s$index'));
    }
    expect(organization.sessions, hasLength(WorkspaceOrganization.maxSessions));
    expect(
      organization.sessions.last.id,
      's${WorkspaceOrganization.maxSessions + 4}',
    );
  });

  test('portable snapshot excludes paths and merges on import', () {
    final organization = WorkspaceOrganization.empty
        .upsertSession(session('s1'))
        .upsertBookmark(
          WorkspaceBookmark(
            id: 'b1',
            name: 'Customers',
            kind: WorkspaceBookmarkKind.table,
            target: 'customers',
            note: '',
            createdAt: at,
          ),
        );
    final portable = organization.encodePortableSnapshot();
    expect(portable, contains(WorkspaceOrganization.portableKind));
    expect(portable, isNot(contains('/home/')));

    final imported = WorkspaceOrganization.importPortableSnapshot(portable);
    expect(imported.sessions.single.id, 's1');
    expect(imported.bookmarks.single.id, 'b1');

    final merged = WorkspaceOrganization.importPortableSnapshot(
      portable,
      base: organization,
    );
    expect(merged.sessions, hasLength(1));
    expect(merged.bookmarks, hasLength(1));
  });

  test('rejects unsupported or foreign snapshots', () {
    expect(
      () => WorkspaceOrganization.decode(
        '{"organization_version": 99, "sessions": []}',
      ),
      throwsFormatException,
    );
    expect(
      () => WorkspaceOrganization.importPortableSnapshot('{"kind":"other"}'),
      throwsFormatException,
    );
  });
}
