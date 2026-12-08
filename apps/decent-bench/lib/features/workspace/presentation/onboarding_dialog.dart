import 'package:flutter/material.dart';

/// First-run tour that points at samples, a demo query, and the reference.
class OnboardingDialog extends StatelessWidget {
  const OnboardingDialog({
    super.key,
    required this.onImportSample,
    required this.onRunDemoQuery,
    required this.onOpenShortcutTrainer,
    required this.onOpenSqlReference,
  });

  final Future<void> Function(String sampleId) onImportSample;
  final VoidCallback onRunDemoQuery;
  final VoidCallback onOpenShortcutTrainer;
  final VoidCallback onOpenSqlReference;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.waving_hand_outlined),
          SizedBox(width: 8),
          Text('Getting Started'),
        ],
      ),
      content: SizedBox(
        width: 720,
        height: 560,
        child: ListView(
          children: <Widget>[
            Text(
              'Complete the import → query → export loop with the bundled '
              'sample data. Everything here works offline.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            _StepCard(
              number: 1,
              title: 'Import the sample customers',
              body:
                  'Opens the CSV import wizard with a small synthetic file. '
                  'Keep the inferred types and import into a new database.',
              actionLabel: 'Import customers',
              onPressed: () => onImportSample('customers'),
            ),
            _StepCard(
              number: 2,
              title: 'Import the sample orders',
              body: 'A second table for practicing joins on customer_id.',
              actionLabel: 'Import orders',
              onPressed: () => onImportSample('orders'),
            ),
            _StepCard(
              number: 3,
              title: 'Run a demo query',
              body:
                  'Opens a tab with a grouped query you can run and inspect '
                  'in the results grid.',
              actionLabel: 'Open demo query',
              onPressed: onRunDemoQuery,
            ),
            _StepCard(
              number: 4,
              title: 'Learn the SQL surface',
              body:
                  'Open the offline DecentDB SQL quick reference for types, '
                  'joins, writes, functions, and EXPLAIN.',
              actionLabel: 'Open SQL reference',
              onPressed: onOpenSqlReference,
            ),
            _StepCard(
              number: 5,
              title: 'Practice shortcuts',
              body:
                  'Filter the configurable shortcut list and try the grid '
                  'arrow/Home/End/Page keys.',
              actionLabel: 'Open shortcut trainer',
              onPressed: onOpenShortcutTrainer,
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
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.number,
    required this.title,
    required this.body,
    required this.actionLabel,
    required this.onPressed,
  });

  final int number;
  final String title;
  final String body;
  final String actionLabel;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        leading: CircleAvatar(child: Text('$number')),
        title: Text(title),
        subtitle: Text(body),
        trailing: FilledButton.tonal(
          onPressed: onPressed,
          child: Text(actionLabel),
        ),
      ),
    );
  }
}
