import 'package:flutter/material.dart';

import '../domain/database_search.dart';
import '../domain/native_type_models.dart';
import '../domain/schema_models.dart';

/// Value search across selected tables and views with streamed, bounded hits.
class GlobalSearchDialog extends StatefulWidget {
  const GlobalSearchDialog({
    super.key,
    required this.schema,
    required this.service,
    required this.onOpenHit,
  });

  final SchemaSnapshot schema;
  final DatabaseSearchService service;
  final Future<void> Function(DatabaseSearchHit hit) onOpenHit;

  @override
  State<GlobalSearchDialog> createState() => _GlobalSearchDialogState();
}

class _GlobalSearchDialogState extends State<GlobalSearchDialog> {
  late final TextEditingController _termController = TextEditingController();
  late final TextEditingController _tableFilterController =
      TextEditingController();
  late final List<DatabaseSearchTable> _tables = <DatabaseSearchTable>[
    for (final table in widget.schema.tables)
      DatabaseSearchTable.fromSchema(table),
    for (final view in widget.schema.views)
      DatabaseSearchTable.fromSchema(view),
  ];
  late final Set<String> _selectedTables = <String>{
    for (final table in _tables)
      if (table.searchableColumns.isNotEmpty) table.name,
  };
  final List<DatabaseSearchHit> _hits = <DatabaseSearchHit>[];
  final List<String> _messages = <String>[];
  bool _running = false;
  bool _cancelRequested = false;
  int _scanned = 0;
  int _total = 0;
  bool _done = false;
  bool _truncated = false;

  @override
  void dispose() {
    _termController.dispose();
    _tableFilterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filter = _tableFilterController.text.trim().toLowerCase();
    final visibleTables = _tables
        .where(
          (table) =>
              filter.isEmpty || table.name.toLowerCase().contains(filter),
        )
        .toList(growable: false);
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.manage_search_outlined),
          SizedBox(width: 8),
          Text('Search Database'),
        ],
      ),
      content: SizedBox(
        width: 940,
        height: 640,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: 320,
                  child: TextField(
                    key: const ValueKey<String>('global_search.term'),
                    controller: _termController,
                    autofocus: true,
                    decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search_rounded, size: 18),
                      labelText: 'Find text in values',
                      hintText: 'alice',
                    ),
                    onSubmitted: (_) => _startSearch(),
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey<String>('global_search.start'),
                  onPressed: _running ? null : _startSearch,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Search'),
                ),
                OutlinedButton(
                  onPressed: _running ? _cancel : null,
                  child: const Text('Stop'),
                ),
                if (_running)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                Text(
                  _running
                      ? 'Searching $_scanned/$_total table(s)...'
                      : _done
                      ? '${_hits.length} hit(s)'
                      : 'Ready',
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const Text('Tables and views'),
                          const Spacer(),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                _selectedTables
                                  ..clear()
                                  ..addAll(
                                    _tables
                                        .where(
                                          (table) => table
                                              .searchableColumns
                                              .isNotEmpty,
                                        )
                                        .map((table) => table.name),
                                  );
                              });
                            },
                            child: const Text('All'),
                          ),
                          TextButton(
                            onPressed: () {
                              setState(_selectedTables.clear);
                            },
                            child: const Text('None'),
                          ),
                        ],
                      ),
                      SizedBox(
                        height: 28,
                        child: TextField(
                          controller: _tableFilterController,
                          decoration: const InputDecoration(
                            isDense: true,
                            prefixIcon: Icon(
                              Icons.filter_alt_outlined,
                              size: 16,
                            ),
                            hintText: 'Filter tables',
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                      const SizedBox(height: 4),
                      SizedBox(
                        height: 150,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Theme.of(context).dividerColor,
                            ),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: ListView.builder(
                            itemCount: visibleTables.length,
                            itemBuilder: (context, index) {
                              final table = visibleTables[index];
                              final searchable =
                                  table.searchableColumns.isNotEmpty;
                              return CheckboxListTile(
                                dense: true,
                                value: _selectedTables.contains(table.name),
                                onChanged: searchable
                                    ? (value) {
                                        setState(() {
                                          if (value ?? false) {
                                            _selectedTables.add(table.name);
                                          } else {
                                            _selectedTables.remove(table.name);
                                          }
                                        });
                                      }
                                    : null,
                                title: Text(
                                  table.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  searchable
                                      ? '${table.isView ? 'view' : 'table'} • '
                                            '${table.searchableColumns.length} searchable column(s)'
                                      : 'no searchable columns',
                                ),
                                controlAffinity:
                                    ListTileControlAffinity.leading,
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (_truncated)
                        Text(
                          'Results were capped. Narrow the table selection or term.',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      for (final message in _messages)
                        Text(
                          message,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Expanded(
                        child: _hits.isEmpty
                            ? const Center(
                                child: Text(
                                  'No hits yet. Choose tables and search.',
                                ),
                              )
                            : ListView.builder(
                                itemCount: _hits.length,
                                itemBuilder: (context, index) {
                                  final hit = _hits[index];
                                  return ListTile(
                                    dense: true,
                                    leading: Icon(
                                      hit.rowId == null
                                          ? Icons.table_view_outlined
                                          : Icons.table_rows_outlined,
                                    ),
                                    title: Text(
                                      '${hit.table} • ${hit.matchedColumn}',
                                    ),
                                    subtitle: Text(
                                      _preview(hit),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: hit.rowId == null
                                        ? null
                                        : Text('row ${hit.rowId}'),
                                    onTap: () => widget.onOpenHit(hit),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
              ],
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

  String _preview(DatabaseSearchHit hit) {
    final parts = <String>[];
    for (final entry in hit.values.entries) {
      if (entry.key == '__rowid') {
        continue;
      }
      parts.add('${entry.key}: ${formatCellValue(entry.value)}');
      if (parts.length >= 4) {
        break;
      }
    }
    return parts.join(' • ');
  }

  Future<void> _startSearch() async {
    final term = _termController.text.trim();
    if (term.isEmpty || _running) {
      return;
    }
    final targets = _tables
        .where(
          (table) =>
              _selectedTables.contains(table.name) &&
              table.searchableColumns.isNotEmpty,
        )
        .toList(growable: false);
    setState(() {
      _running = true;
      _cancelRequested = false;
      _hits.clear();
      _messages.clear();
      _scanned = 0;
      _total = targets.length;
      _done = false;
      _truncated = false;
    });
    await for (final update in widget.service.search(
      term: term,
      tables: targets,
      isCancelled: () => _cancelRequested,
    )) {
      if (!mounted) {
        return;
      }
      setState(() {
        _hits.addAll(update.hits);
        _messages
          ..clear()
          ..addAll(update.messages);
        _scanned = update.scannedTables;
        _total = update.totalTables;
        _done = update.done;
        _truncated = update.truncated;
      });
    }
    if (mounted) {
      setState(() => _running = false);
    }
  }

  void _cancel() {
    setState(() => _cancelRequested = true);
  }
}
