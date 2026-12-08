import 'package:flutter/material.dart';

import '../domain/data_masking.dart';

/// Configures the masking rules applied to query exports in this workspace.
class ExportMaskingDialog extends StatefulWidget {
  const ExportMaskingDialog({
    super.key,
    required this.initialRules,
    required this.columns,
    required this.onSave,
  });

  final MaskingRuleSet initialRules;
  final List<String> columns;
  final Future<void> Function(MaskingRuleSet rules) onSave;

  @override
  State<ExportMaskingDialog> createState() => _ExportMaskingDialogState();
}

class _ExportMaskingDialogState extends State<ExportMaskingDialog> {
  late MaskingRuleSet _rules = widget.initialRules;
  late String _column = widget.columns.isEmpty ? '' : widget.columns.first;
  MaskingKind _kind = MaskingKind.redact;
  final TextEditingController _replacementController = TextEditingController(
    text: '***',
  );
  final TextEditingController _saltController = TextEditingController();
  final TextEditingController _prefixController = TextEditingController(
    text: '0',
  );
  final TextEditingController _suffixController = TextEditingController(
    text: '0',
  );
  String? _error;

  @override
  void dispose() {
    _replacementController.dispose();
    _saltController.dispose();
    _prefixController.dispose();
    _suffixController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Export Masking'),
      content: SizedBox(
        width: 780,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Masking is irreversible and applies to every export in this '
              'workspace. The export summary and provenance record name the '
              'masked columns. NULL values stay NULL.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(
                children: <Widget>[
                  for (final rule in _rules.rules)
                    ListTile(
                      dense: true,
                      title: Text('${rule.column} — ${rule.kind.name}'),
                      subtitle: Text(
                        '${rule.hashUsesSalt ? 'salted • ' : ''}'
                        'replacement "${rule.options.replacement}"'
                        '${rule.options.keepPrefix > 0 || rule.options.keepSuffix > 0 ? ' • keep ${rule.options.keepPrefix}/${rule.options.keepSuffix}' : ''}',
                      ),
                      trailing: IconButton(
                        onPressed: () {
                          setState(() {
                            _rules = _rules.remove(rule.column);
                          });
                        },
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                ],
              ),
            ),
            const Divider(),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: 150,
                  child: DropdownButtonFormField<String>(
                    initialValue: _column.isEmpty ? null : _column,
                    isDense: true,
                    decoration: const InputDecoration(labelText: 'Column'),
                    items: <DropdownMenuItem<String>>[
                      for (final column in widget.columns)
                        DropdownMenuItem<String>(
                          value: column,
                          child: Text(column),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _column = value);
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: DropdownButtonFormField<MaskingKind>(
                    initialValue: _kind,
                    isDense: true,
                    decoration: const InputDecoration(labelText: 'Kind'),
                    items: <DropdownMenuItem<MaskingKind>>[
                      for (final kind in MaskingKind.values)
                        DropdownMenuItem<MaskingKind>(
                          value: kind,
                          child: Text(kind.name),
                        ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _kind = value);
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 90,
                  child: TextField(
                    controller: _replacementController,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Replace',
                    ),
                  ),
                ),
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: _saltController,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Salt',
                    ),
                  ),
                ),
                SizedBox(
                  width: 70,
                  child: TextField(
                    controller: _prefixController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Prefix',
                    ),
                  ),
                ),
                SizedBox(
                  width: 70,
                  child: TextField(
                    controller: _suffixController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Suffix',
                    ),
                  ),
                ),
                OutlinedButton(
                  onPressed: _column.isEmpty ? null : _addRule,
                  child: const Text('Add rule'),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () async {
            await widget.onSave(_rules);
            if (context.mounted) {
              Navigator.of(context).pop();
            }
          },
          child: const Text('Save'),
        ),
      ],
    );
  }

  void _addRule() {
    final rule = MaskingRule(
      column: _column,
      kind: _kind,
      options: MaskingOptions(
        replacement: _replacementController.text,
        salt: _saltController.text,
        keepPrefix: int.tryParse(_prefixController.text) ?? 0,
        keepSuffix: int.tryParse(_suffixController.text) ?? 0,
      ),
    );
    final error = rule.validationError;
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    setState(() {
      _rules = _rules.add(rule);
      _error = null;
    });
  }
}
