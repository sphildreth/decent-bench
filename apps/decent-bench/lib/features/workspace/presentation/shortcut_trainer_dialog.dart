import 'package:flutter/material.dart';

class ShortcutTrainerEntry {
  const ShortcutTrainerEntry({
    required this.commandId,
    required this.label,
    required this.keys,
  });

  final String commandId;
  final String label;
  final String keys;
}

/// Searchable shortcut reference for keyboard practice.
class ShortcutTrainerDialog extends StatefulWidget {
  const ShortcutTrainerDialog({
    super.key,
    required this.entries,
    required this.onOpenPreferences,
  });

  final List<ShortcutTrainerEntry> entries;
  final VoidCallback onOpenPreferences;

  @override
  State<ShortcutTrainerDialog> createState() => _ShortcutTrainerDialogState();
}

class _ShortcutTrainerDialogState extends State<ShortcutTrainerDialog> {
  final TextEditingController _filterController = TextEditingController();

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final filter = _filterController.text.trim().toLowerCase();
    final entries =
        widget.entries
            .where(
              (entry) =>
                  filter.isEmpty ||
                  entry.label.toLowerCase().contains(filter) ||
                  entry.keys.toLowerCase().contains(filter) ||
                  entry.commandId.toLowerCase().contains(filter),
            )
            .toList(growable: false)
          ..sort((a, b) => a.label.compareTo(b.label));
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.keyboard_outlined),
          SizedBox(width: 8),
          Text('Shortcut Trainer'),
        ],
      ),
      content: SizedBox(
        width: 640,
        height: 560,
        child: Column(
          children: <Widget>[
            TextField(
              controller: _filterController,
              decoration: const InputDecoration(
                isDense: true,
                prefixIcon: Icon(Icons.search_rounded, size: 18),
                labelText: 'Filter shortcuts',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: entries.isEmpty
                  ? const Center(child: Text('No matching shortcuts.'))
                  : ListView.separated(
                      itemCount: entries.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final entry = entries[index];
                        return ListTile(
                          dense: true,
                          title: Text(entry.label),
                          subtitle: Text(entry.commandId),
                          trailing: Chip(label: Text(entry.keys)),
                        );
                      },
                    ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Grid keys: arrows move the selected cell, Home/End move across '
                'a row, Page Up/Down move ten rows.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: widget.onOpenPreferences,
          child: const Text('Rebind in Preferences'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
