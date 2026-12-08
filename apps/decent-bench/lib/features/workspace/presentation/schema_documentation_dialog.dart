import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/schema_documentation.dart';
import '../domain/schema_models.dart';

/// Options + preview for deterministic schema documentation.
class SchemaDocumentationDialog extends StatefulWidget {
  const SchemaDocumentationDialog({
    super.key,
    required this.schema,
    required this.onLoadSamples,
    required this.onSave,
  });

  final SchemaSnapshot schema;
  final Future<Map<String, List<Map<String, Object?>>>> Function(
    List<String> tables,
  )
  onLoadSamples;
  final Future<void> Function(String content, String extension) onSave;

  @override
  State<SchemaDocumentationDialog> createState() =>
      _SchemaDocumentationDialogState();
}

class _SchemaDocumentationDialogState extends State<SchemaDocumentationDialog> {
  SchemaDocFormat _format = SchemaDocFormat.markdown;
  bool _includeSamples = false;
  bool _includeIndexes = true;
  bool _includeTriggers = true;
  bool _includeConstraints = true;
  bool _generating = false;
  SchemaDocumentationResult? _result;

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return AlertDialog(
      title: const Text('Generate Schema Documentation'),
      content: SizedBox(
        width: 880,
        height: 640,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                SizedBox(
                  width: 180,
                  child: DropdownButtonFormField<SchemaDocFormat>(
                    initialValue: _format,
                    isDense: true,
                    decoration: const InputDecoration(
                      labelText: 'Format',
                      isDense: true,
                    ),
                    items: const <DropdownMenuItem<SchemaDocFormat>>[
                      DropdownMenuItem<SchemaDocFormat>(
                        value: SchemaDocFormat.markdown,
                        child: Text('Markdown'),
                      ),
                      DropdownMenuItem<SchemaDocFormat>(
                        value: SchemaDocFormat.html,
                        child: Text('HTML'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value != null) {
                        setState(() => _format = value);
                      }
                    },
                  ),
                ),
                FilterChip(
                  label: const Text('Samples (3 rows)'),
                  selected: _includeSamples,
                  onSelected: (value) =>
                      setState(() => _includeSamples = value),
                ),
                FilterChip(
                  label: const Text('Indexes'),
                  selected: _includeIndexes,
                  onSelected: (value) =>
                      setState(() => _includeIndexes = value),
                ),
                FilterChip(
                  label: const Text('Triggers'),
                  selected: _includeTriggers,
                  onSelected: (value) =>
                      setState(() => _includeTriggers = value),
                ),
                FilterChip(
                  label: const Text('Constraints'),
                  selected: _includeConstraints,
                  onSelected: (value) =>
                      setState(() => _includeConstraints = value),
                ),
                FilledButton.icon(
                  onPressed: _generating ? null : _generate,
                  icon: const Icon(Icons.description_outlined, size: 18),
                  label: const Text('Generate'),
                ),
              ],
            ),
            if (result != null && result.warnings.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  result.warnings.join(' '),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: result == null
                    ? const Center(
                        child: Text(
                          'Choose options and press Generate to preview.',
                        ),
                      )
                    : SingleChildScrollView(
                        child: SelectableText(
                          result.content,
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: result == null
              ? null
              : () {
                  Clipboard.setData(ClipboardData(text: result.content));
                },
          child: const Text('Copy'),
        ),
        TextButton(
          onPressed: result == null
              ? null
              : () => widget.onSave(
                  result.content,
                  _format == SchemaDocFormat.markdown ? 'md' : 'html',
                ),
          child: const Text('Save...'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Future<void> _generate() async {
    setState(() => _generating = true);
    try {
      final tables = <String>[
        for (final table in widget.schema.tables) table.name,
        for (final view in widget.schema.views) view.name,
      ];
      final samples = _includeSamples
          ? await widget.onLoadSamples(tables)
          : const <String, List<Map<String, Object?>>>{};
      final result = generateSchemaDocumentation(
        widget.schema,
        options: SchemaDocumentationOptions(
          format: _format,
          includeSamples: _includeSamples,
          includeIndexes: _includeIndexes,
          includeTriggers: _includeTriggers,
          includeConstraints: _includeConstraints,
        ),
        samples: samples,
      );
      if (mounted) {
        setState(() => _result = result);
      }
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _result = SchemaDocumentationResult(
            content: '',
            tableCount: 0,
            columnCount: 0,
            warnings: <String>['Generation failed: $error'],
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _generating = false);
      }
    }
  }
}
