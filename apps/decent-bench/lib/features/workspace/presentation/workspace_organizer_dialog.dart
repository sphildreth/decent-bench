import 'package:flutter/material.dart';

import '../domain/saved_query_models.dart';
import '../domain/workspace_organization.dart';

/// Sessions, templates, bookmarks, collections, and portable snapshots.
class WorkspaceOrganizerDialog extends StatefulWidget {
  const WorkspaceOrganizerDialog({
    super.key,
    required this.organization,
    required this.savedQueries,
    required this.activeSql,
    required this.availableTables,
    required this.onSaveSession,
    required this.onRestoreSession,
    required this.onDeleteSession,
    required this.onSaveBookmark,
    required this.onOpenBookmark,
    required this.onDeleteBookmark,
    required this.onSaveCollection,
    required this.onDeleteCollection,
    required this.onExport,
    required this.onImport,
  });

  final WorkspaceOrganization organization;
  final List<SavedQuery> savedQueries;
  final String activeSql;
  final List<String> availableTables;
  final Future<void> Function(String name, {required bool asTemplate})
  onSaveSession;
  final void Function(String id) onRestoreSession;
  final Future<void> Function(String id) onDeleteSession;
  final Future<void> Function(
    String name,
    WorkspaceBookmarkKind kind,
    String target,
    String note,
  )
  onSaveBookmark;
  final void Function(WorkspaceBookmark bookmark) onOpenBookmark;
  final Future<void> Function(String id) onDeleteBookmark;
  final Future<void> Function(String name, List<String> queryIds)
  onSaveCollection;
  final Future<void> Function(String id) onDeleteCollection;
  final Future<void> Function() onExport;
  final Future<void> Function() onImport;

  @override
  State<WorkspaceOrganizerDialog> createState() =>
      _WorkspaceOrganizerDialogState();
}

class _WorkspaceOrganizerDialogState extends State<WorkspaceOrganizerDialog> {
  int _tabIndex = 0;
  final TextEditingController _bookmarkName = TextEditingController();
  final TextEditingController _bookmarkTarget = TextEditingController();
  final TextEditingController _bookmarkNote = TextEditingController();
  WorkspaceBookmarkKind _bookmarkKind = WorkspaceBookmarkKind.query;
  final TextEditingController _collectionName = TextEditingController();
  final Set<String> _selectedQueryIds = <String>{};

  WorkspaceOrganization get _organization => widget.organization;

  @override
  void dispose() {
    _bookmarkName.dispose();
    _bookmarkTarget.dispose();
    _bookmarkNote.dispose();
    _collectionName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.bookmarks_outlined),
          SizedBox(width: 8),
          Text('Workspace Organizer'),
        ],
      ),
      content: SizedBox(
        width: 900,
        height: 640,
        child: Column(
          children: <Widget>[
            TabBar(
              onTap: (index) => setState(() => _tabIndex = index),
              tabs: const <Tab>[
                Tab(text: 'Sessions'),
                Tab(text: 'Templates'),
                Tab(text: 'Bookmarks'),
                Tab(text: 'Collections'),
                Tab(text: 'Portable'),
              ],
            ),
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: <Widget>[
                  _buildSessions(isTemplate: false),
                  _buildSessions(isTemplate: true),
                  _buildBookmarks(),
                  _buildCollections(),
                  _buildPortable(),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildSessions({required bool isTemplate}) {
    final sessions = isTemplate
        ? _organization.templates.toList(growable: false)
        : _organization.normalSessions.toList(growable: false);
    return ListView(
      padding: const EdgeInsets.all(8),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                isTemplate
                    ? 'Templates open a known set of tabs with their SQL.'
                    : 'Sessions capture the current tabs (SQL and parameters only).',
              ),
            ),
            FilledButton.icon(
              onPressed: _saveSession,
              icon: const Icon(Icons.add, size: 18),
              label: Text(
                isTemplate ? 'Save current as template' : 'Save current tabs',
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (sessions.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('Nothing saved yet.'),
          )
        else
          for (final session in sessions)
            ListTile(
              dense: true,
              title: Text(session.name),
              subtitle: Text(
                '${session.tabs.length} tab(s) • ${session.updatedAt.toLocal()}',
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextButton(
                    onPressed: () => widget.onRestoreSession(session.id),
                    child: Text(isTemplate ? 'Apply' : 'Open'),
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: () => widget.onDeleteSession(session.id),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildBookmarks() {
    return ListView(
      padding: const EdgeInsets.all(8),
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 180,
              child: TextField(
                controller: _bookmarkName,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Bookmark name',
                ),
              ),
            ),
            SizedBox(
              width: 150,
              child: DropdownButtonFormField<WorkspaceBookmarkKind>(
                initialValue: _bookmarkKind,
                isDense: true,
                decoration: const InputDecoration(labelText: 'Kind'),
                items: const <DropdownMenuItem<WorkspaceBookmarkKind>>[
                  DropdownMenuItem<WorkspaceBookmarkKind>(
                    value: WorkspaceBookmarkKind.query,
                    child: Text('Query'),
                  ),
                  DropdownMenuItem<WorkspaceBookmarkKind>(
                    value: WorkspaceBookmarkKind.table,
                    child: Text('Table'),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() {
                      _bookmarkKind = value;
                      _bookmarkTarget.text =
                          value == WorkspaceBookmarkKind.query
                          ? widget.activeSql
                          : (widget.availableTables.isEmpty
                                ? ''
                                : widget.availableTables.first);
                    });
                  }
                },
              ),
            ),
            SizedBox(
              width: 300,
              child: TextField(
                controller: _bookmarkTarget,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Target (SQL or table)',
                ),
                maxLines: 2,
              ),
            ),
            SizedBox(
              width: 180,
              child: TextField(
                controller: _bookmarkNote,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Note',
                ),
              ),
            ),
            OutlinedButton(
              onPressed: _saveBookmark,
              child: const Text('Add bookmark'),
            ),
          ],
        ),
        const Divider(height: 24),
        if (_organization.bookmarks.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text('No bookmarks yet.'),
          )
        else
          for (final bookmark in _organization.bookmarks)
            ListTile(
              dense: true,
              leading: Icon(
                bookmark.kind == WorkspaceBookmarkKind.table
                    ? Icons.table_chart_outlined
                    : Icons.code,
              ),
              title: Text(bookmark.name),
              subtitle: Text(
                bookmark.note.isEmpty
                    ? bookmark.target
                    : '${bookmark.target} • ${bookmark.note}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  TextButton(
                    onPressed: () => widget.onOpenBookmark(bookmark),
                    child: const Text('Open'),
                  ),
                  IconButton(
                    onPressed: () => widget.onDeleteBookmark(bookmark.id),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  Widget _buildCollections() {
    return ListView(
      padding: const EdgeInsets.all(8),
      children: <Widget>[
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            SizedBox(
              width: 220,
              child: TextField(
                controller: _collectionName,
                decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Collection name',
                ),
              ),
            ),
            OutlinedButton(
              onPressed: _saveCollection,
              child: const Text('Save collection from selected queries'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (widget.savedQueries.isEmpty)
          const Text('Save a query first to build a collection.')
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final query in widget.savedQueries)
                FilterChip(
                  label: Text(query.name),
                  selected: _selectedQueryIds.contains(query.id),
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        _selectedQueryIds.add(query.id);
                      } else {
                        _selectedQueryIds.remove(query.id);
                      }
                    });
                  },
                ),
            ],
          ),
        const Divider(height: 24),
        for (final collection in _organization.collections)
          ListTile(
            dense: true,
            title: Text(collection.name),
            subtitle: Text(
              '${collection.queryIds.length} query/queries'
              '${_collectionQueryNames(collection)}',
            ),
            trailing: IconButton(
              onPressed: () => widget.onDeleteCollection(collection.id),
              icon: const Icon(Icons.delete_outline),
            ),
          ),
      ],
    );
  }

  String _collectionQueryNames(QueryCollection collection) {
    final names = <String>[
      for (final id in collection.queryIds)
        for (final query in widget.savedQueries)
          if (query.id == id) query.name,
    ];
    return names.isEmpty ? '' : ' • ${names.join(', ')}';
  }

  Widget _buildPortable() {
    return ListView(
      padding: const EdgeInsets.all(8),
      children: <Widget>[
        const Text(
          'A portable snapshot contains sessions, templates, bookmarks, and '
          'collections as JSON. It never embeds absolute paths or export '
          'destinations. Query text and parameter values are included, so '
          'review the file before sharing it.',
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: <Widget>[
            FilledButton.tonalIcon(
              onPressed: widget.onExport,
              icon: const Icon(Icons.upload_file_outlined),
              label: const Text('Export portable snapshot...'),
            ),
            OutlinedButton.icon(
              onPressed: widget.onImport,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Import portable snapshot...'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _saveSession() async {
    final name = await _promptName(
      _tabIndex == 1 ? 'Save template' : 'Save tab session',
    );
    if (name == null || name.trim().isEmpty) {
      return;
    }
    await widget.onSaveSession(name.trim(), asTemplate: _tabIndex == 1);
  }

  Future<void> _saveBookmark() async {
    final name = _bookmarkName.text.trim();
    final target = _bookmarkTarget.text.trim();
    if (name.isEmpty || target.isEmpty) {
      return;
    }
    await widget.onSaveBookmark(
      name,
      _bookmarkKind,
      target,
      _bookmarkNote.text.trim(),
    );
    _bookmarkName.clear();
    _bookmarkNote.clear();
  }

  Future<void> _saveCollection() async {
    final name = _collectionName.text.trim();
    if (name.isEmpty || _selectedQueryIds.isEmpty) {
      return;
    }
    await widget.onSaveCollection(name, _selectedQueryIds.toList());
    _collectionName.clear();
    setState(_selectedQueryIds.clear);
  }

  Future<String?> _promptName(String title) async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Name'),
            onSubmitted: (value) => Navigator.of(context).pop(value),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }
}
