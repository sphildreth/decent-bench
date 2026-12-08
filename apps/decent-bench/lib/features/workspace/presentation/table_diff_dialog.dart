import 'package:flutter/material.dart';

import '../application/diff_service.dart';
import '../domain/diff_models.dart';
import '../domain/schema_models.dart';

/// Read-only table comparison: schema deltas and a streamed data diff.
///
/// Backed by [TableDataDiffService], which pages both sides in lockstep, so the
/// dialog never materializes a table (ADR-0070).
class TableDiffDialog extends StatefulWidget {
  const TableDiffDialog({
    super.key,
    required this.schema,
    required this.diffService,
  });

  final SchemaSnapshot schema;
  final TableDataDiffService diffService;

  @override
  State<TableDiffDialog> createState() => _TableDiffDialogState();
}

class _TableDiffDialogState extends State<TableDiffDialog> {
  late final List<SchemaObjectSummary> _tables = widget.schema.tables;
  String? _leftTable;
  String? _rightTable;
  bool _isComparing = false;
  String? _error;
  SchemaObjectDiff? _schemaDiff;
  TableDataDiffResult? _dataDiff;

  @override
  void initState() {
    super.initState();
    if (_tables.isNotEmpty) {
      _leftTable = _tables.first.name;
      _rightTable = _tables.length > 1 ? _tables[1].name : null;
    }
  }

  Future<void> _compare() async {
    final leftName = _leftTable;
    final rightName = _rightTable;
    if (leftName == null || rightName == null) {
      setState(() {
        _error = 'Choose two tables to compare.';
      });
      return;
    }
    if (leftName == rightName) {
      setState(() {
        _error = 'Choose two different tables.';
      });
      return;
    }
    final left = widget.schema.objectNamed(leftName);
    final right = widget.schema.objectNamed(rightName);
    if (left == null || right == null) {
      setState(() {
        _error = 'The selected table is no longer in the schema.';
      });
      return;
    }
    setState(() {
      _isComparing = true;
      _error = null;
      _schemaDiff = null;
      _dataDiff = null;
    });
    try {
      final schemaDiff = const SchemaDiffService().diffObjects(
        left,
        right,
        leftIndexes: widget.schema.indexesForObject(leftName),
        rightIndexes: widget.schema.indexesForObject(rightName),
      );
      final primaryKey = left.primaryKeyColumns;
      final rightPrimaryKey = right.primaryKeyColumns;
      final sameKey =
          primaryKey.length == rightPrimaryKey.length &&
          List<bool>.generate(
            primaryKey.length,
            (index) => primaryKey[index] == rightPrimaryKey[index],
          ).every((matches) => matches);
      final dataDiff = await widget.diffService.diffTables(
        leftTable: leftName,
        rightTable: rightName,
        primaryKeyColumns: sameKey ? primaryKey : const <String>[],
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _schemaDiff = schemaDiff;
        _dataDiff = dataDiff;
        _isComparing = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = error.toString();
        _isComparing = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Compare Tables'),
      content: SizedBox(
        width: 880,
        height: 620,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: _tableDropdown(
                    label: 'Left table',
                    value: _leftTable,
                    onChanged: (value) => setState(() => _leftTable = value),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _tableDropdown(
                    label: 'Right table',
                    value: _rightTable,
                    onChanged: (value) => setState(() => _rightTable = value),
                  ),
                ),
                const SizedBox(width: 16),
                FilledButton.icon(
                  onPressed: _isComparing ? null : _compare,
                  icon: const Icon(Icons.compare_arrows_outlined),
                  label: const Text('Compare'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_isComparing) const LinearProgressIndicator(),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            Expanded(child: _buildResults(context)),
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

  Widget _tableDropdown({
    required String label,
    required String? value,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      initialValue: value,
      decoration: InputDecoration(labelText: label, isDense: true),
      items: <DropdownMenuItem<String>>[
        for (final table in _tables)
          DropdownMenuItem<String>(value: table.name, child: Text(table.name)),
      ],
      onChanged: _isComparing ? null : onChanged,
    );
  }

  Widget _buildResults(BuildContext context) {
    final schemaDiff = _schemaDiff;
    final dataDiff = _dataDiff;
    if (schemaDiff == null && dataDiff == null) {
      return Text(
        _tables.length < 2
            ? 'Open a database with at least two tables to compare.'
            : 'Choose two tables and select Compare.',
      );
    }
    final sections = <Widget>[];
    if (schemaDiff != null) {
      sections.add(_sectionTitle(context, 'Schema'));
      sections.add(_schemaSection(context, schemaDiff));
    }
    if (dataDiff != null) {
      sections.add(const SizedBox(height: 16));
      sections.add(_sectionTitle(context, 'Data'));
      sections.add(_dataSection(context, dataDiff));
    }
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: sections,
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(title, style: Theme.of(context).textTheme.titleMedium),
    );
  }

  Widget _schemaSection(BuildContext context, SchemaObjectDiff diff) {
    if (!diff.hasChanges) {
      return const Text('Schemas match.');
    }
    final children = <Widget>[];
    for (final column in diff.columnChanges) {
      children.add(
        ListTile(
          dense: true,
          leading: Icon(switch (column.status) {
            SchemaColumnStatus.added => Icons.add_circle_outline,
            SchemaColumnStatus.removed => Icons.remove_circle_outline,
            SchemaColumnStatus.changed => Icons.change_circle_outlined,
          }, size: 18),
          title: Text('${column.name} (${column.status.name})'),
          subtitle: Text(
            column.status == SchemaColumnStatus.changed
                ? (column.details.isEmpty
                      ? '${column.before} -> ${column.after}'
                      : column.details.join('\n'))
                : (column.before ?? column.after ?? ''),
          ),
        ),
      );
    }
    for (final change in <String>[
      ...diff.indexChanges,
      ...diff.constraintChanges,
    ]) {
      children.add(
        ListTile(
          dense: true,
          leading: const Icon(Icons.data_object, size: 18),
          title: Text(change),
        ),
      );
    }
    if (diff.beforeSql != null || diff.afterSql != null) {
      children.add(
        ListTile(
          dense: true,
          leading: const Icon(Icons.code, size: 18),
          title: const Text('View definition changed'),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _dataSection(BuildContext context, TableDataDiffResult diff) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          '${diff.leftTable}: ${diff.leftRowCount} rows, '
          '${diff.rightTable}: ${diff.rightRowCount} rows',
        ),
        const SizedBox(height: 6),
        Text(
          diff.isEqual
              ? 'Data matches.'
              : '${diff.changedCount} changed, '
                    '${diff.onlyLeftCount} only in ${diff.leftTable}, '
                    '${diff.onlyRightCount} only in ${diff.rightTable}',
        ),
        if (diff.warning != null) ...<Widget>[
          const SizedBox(height: 6),
          Text(diff.warning!),
        ],
        const SizedBox(height: 8),
        for (final mismatch in diff.mismatches)
          ListTile(
            dense: true,
            leading: Icon(switch (mismatch.change) {
              TableRowChange.changed => Icons.change_circle_outlined,
              TableRowChange.onlyLeft => Icons.arrow_back,
              TableRowChange.onlyRight => Icons.arrow_forward,
            }, size: 18),
            title: Text(mismatch.key),
            subtitle: Text(
              mismatch.change == TableRowChange.changed
                  ? '${mismatch.left} -> ${mismatch.right}'
                  : (mismatch.left ?? mismatch.right ?? '').toString(),
            ),
          ),
        if (diff.totalDifferences > diff.mismatches.length)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Showing ${diff.mismatches.length} of '
              '${diff.totalDifferences} differences.',
            ),
          ),
      ],
    );
  }
}
