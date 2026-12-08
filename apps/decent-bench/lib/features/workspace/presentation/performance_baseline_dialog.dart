import 'dart:io';

import 'package:flutter/material.dart';

import '../domain/query_performance_baselines.dart';

/// Shows saved query performance baselines and compares the active query
/// against them.
///
/// The dialog is deliberately read-only apart from recording, comparing, and
/// deleting: it holds no controller, database, or executor reference. The
/// expensive work is delegated to the injected [onMeasure] callback so the
/// caller can run the query off the UI thread and return a median duration.
/// Persistence is delegated to [onSave] and [onDelete].
class PerformanceBaselineDialog extends StatefulWidget {
  const PerformanceBaselineDialog({
    super.key,
    required this.library,
    required this.visibleBaselines,
    required this.activeSql,
    required this.activeParameterJson,
    required this.onMeasure,
    required this.onSave,
    required this.onDelete,
    this.environment,
    this.datasetSignature = '',
  });

  /// Full baseline library. Used for the "saved baseline" summary; the rows
  /// rendered are [visibleBaselines].
  final PerformanceBaselineLibrary library;

  /// Baselines to show, typically filtered to the active query by the caller.
  final List<QueryPerformanceBaseline> visibleBaselines;

  final String activeSql;
  final String activeParameterJson;

  /// Executes [sql] with [parameterJson] and returns a median duration in
  /// milliseconds. The caller owns isolation and cancellation.
  final Future<double> Function(String sql, String parameterJson) onMeasure;

  final Future<void> Function(QueryPerformanceBaseline baseline) onSave;
  final Future<void> Function(String id) onDelete;

  /// Environment stamped onto newly recorded baselines. When omitted the
  /// dialog records a best-effort desktop environment with an unknown engine
  /// version.
  final PerformanceEnvironment? environment;

  /// Dataset fingerprint stamped onto newly recorded baselines.
  final String datasetSignature;

  @override
  State<PerformanceBaselineDialog> createState() =>
      _PerformanceBaselineDialogState();
}

class _PerformanceBaselineDialogState extends State<PerformanceBaselineDialog> {
  late List<QueryPerformanceBaseline> _baselines;
  final Map<String, BaselineComparison> _comparisons =
      <String, BaselineComparison>{};
  bool _busy = false;
  String? _error;
  String? _status;
  int _idCounter = 0;

  @override
  void initState() {
    super.initState();
    _baselines = List<QueryPerformanceBaseline>.of(widget.visibleBaselines);
  }

  @override
  void didUpdateWidget(covariant PerformanceBaselineDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.visibleBaselines, widget.visibleBaselines)) {
      _baselines = List<QueryPerformanceBaseline>.of(widget.visibleBaselines);
    }
  }

  Future<void> _recordCurrentQuery() async {
    final sql = widget.activeSql;
    if (sql.trim().isEmpty) {
      setState(
        () => _error = 'The active query has no SQL to record as a baseline.',
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });

    try {
      final measured = await widget.onMeasure(sql, widget.activeParameterJson);
      if (!mounted) {
        return;
      }
      if (!measured.isFinite || measured < 0) {
        setState(() {
          _busy = false;
          _error =
              'The measurement returned an unusable duration '
              '($measured ms); no baseline was saved.';
        });
        return;
      }

      final baseline = QueryPerformanceBaseline(
        id: _nextId(),
        name: _suggestBaselineName(sql),
        sql: sql,
        parameterJson: widget.activeParameterJson,
        medianMs: measured,
        sampleCount: 1,
        environment: widget.environment ?? _detectEnvironment(),
        datasetSignature: widget.datasetSignature,
        recordedAt: DateTime.now().toUtc(),
      );
      await widget.onSave(baseline);
      if (!mounted) {
        return;
      }
      setState(() {
        _baselines = <QueryPerformanceBaseline>[
          baseline,
          for (final existing in _baselines)
            if (existing.id != baseline.id) existing,
        ];
        _busy = false;
        _status =
            'Recorded "${baseline.name}" at ${_formatMs(baseline.medianMs)}.';
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'Could not record the baseline: $error';
      });
    }
  }

  Future<void> _compare(QueryPerformanceBaseline baseline) async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });

    try {
      final current = await widget.onMeasure(
        baseline.sql,
        baseline.parameterJson,
      );
      if (!mounted) {
        return;
      }
      setState(() {
        _comparisons[baseline.id] = compareToBaseline(
          baseline: baseline,
          currentMs: current,
        );
        _busy = false;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'Could not compare "${baseline.name}": $error';
      });
    }
  }

  Future<void> _delete(QueryPerformanceBaseline baseline) async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });

    try {
      await widget.onDelete(baseline.id);
      if (!mounted) {
        return;
      }
      setState(() {
        _baselines = _baselines
            .where((existing) => existing.id != baseline.id)
            .toList(growable: false);
        _comparisons.remove(baseline.id);
        _busy = false;
        _status = 'Deleted "${baseline.name}".';
      });
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _busy = false;
        _error = 'Could not delete "${baseline.name}": $error';
      });
    }
  }

  String _nextId() {
    _idCounter++;
    return 'baseline-${DateTime.now().microsecondsSinceEpoch}-$_idCounter';
  }

  String _suggestBaselineName(String sql) {
    final firstLine = sql
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => 'Current query');
    final compact = firstLine.replaceAll(RegExp(r'\s+'), ' ');
    if (compact.length <= 80) {
      return compact;
    }
    return '${compact.substring(0, 77)}...';
  }

  PerformanceEnvironment _detectEnvironment() {
    try {
      return PerformanceEnvironment(
        engineVersion: 'unknown',
        platform: Platform.operatingSystem,
        machineLabel: Platform.localHostname,
      );
    } on Exception {
      return const PerformanceEnvironment(engineVersion: 'unknown');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shown = _baselines.length;
    final stored = widget.library.baselines.length;
    final total = stored > shown ? stored : shown;

    return AlertDialog(
      title: const Row(
        children: <Widget>[
          Icon(Icons.speed_outlined),
          SizedBox(width: 8),
          Text('Query performance baselines'),
        ],
      ),
      content: SizedBox(
        width: 760,
        height: 500,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              total == 0
                  ? 'No baselines recorded yet.'
                  : shown == total
                  ? '$total saved baseline${total == 1 ? '' : 's'}.'
                  : 'Showing $shown of $total saved '
                        'baseline${total == 1 ? '' : 's'}.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (_error != null)
              _Banner(
                key: const ValueKey<String>('performanceBaseline.error'),
                message: _error!,
                color: theme.colorScheme.errorContainer,
                onColor: theme.colorScheme.onErrorContainer,
                onDismiss: () => setState(() => _error = null),
              ),
            if (_status != null)
              _Banner(
                key: const ValueKey<String>('performanceBaseline.status'),
                message: _status!,
                color: theme.colorScheme.secondaryContainer,
                onColor: theme.colorScheme.onSecondaryContainer,
                onDismiss: () => setState(() => _status = null),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: _baselines.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          stored == 0
                              ? 'No performance baselines recorded yet.\n'
                                    'Record the active query to create one.'
                              : 'No performance baselines match the active '
                                    'query.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _baselines.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) =>
                          _buildBaselineTile(_baselines[index]),
                    ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        FilledButton.tonalIcon(
          key: const ValueKey<String>('performanceBaseline.record'),
          onPressed: _busy ? null : _recordCurrentQuery,
          icon: const Icon(Icons.timer_outlined, size: 18),
          label: const Text('Record current query'),
        ),
        TextButton(
          key: const ValueKey<String>('performanceBaseline.close'),
          onPressed: () => Navigator.of(context).maybePop(),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _buildBaselineTile(QueryPerformanceBaseline baseline) {
    final theme = Theme.of(context);
    final comparison = _comparisons[baseline.id];
    final subtitleStyle = theme.textTheme.bodySmall;
    return ListTile(
      key: ValueKey<String>('performanceBaseline.item.${baseline.id}'),
      leading: const Icon(Icons.speed, size: 20),
      title: Text(baseline.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Median ${_formatMs(baseline.medianMs)} · '
            '±${_formatPercent(baseline.tolerancePercent)}% tolerance · '
            '${baseline.sampleCount} sample'
            '${baseline.sampleCount == 1 ? '' : 's'}',
          ),
          Text(baseline.environment.label, style: subtitleStyle),
          if (baseline.datasetSignature.trim().isNotEmpty)
            Text(
              'Dataset: ${baseline.datasetSignature.trim()}',
              style: subtitleStyle,
            ),
          if (comparison != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                comparison.message,
                key: ValueKey<String>(
                  'performanceBaseline.comparison.${baseline.id}',
                ),
                style: TextStyle(
                  color: _comparisonColor(theme.colorScheme, comparison.status),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
      isThreeLine: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextButton(
            key: ValueKey<String>('performanceBaseline.compare.${baseline.id}'),
            onPressed: _busy ? null : () => _compare(baseline),
            child: const Text('Compare now'),
          ),
          IconButton(
            key: ValueKey<String>('performanceBaseline.delete.${baseline.id}'),
            tooltip: 'Delete baseline',
            onPressed: _busy ? null : () => _delete(baseline),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }
}

Color _comparisonColor(ColorScheme colors, BaselineComparisonStatus status) {
  return switch (status) {
    BaselineComparisonStatus.regression => colors.error,
    BaselineComparisonStatus.improvement => Colors.green.shade700,
    BaselineComparisonStatus.withinTolerance => colors.onSurfaceVariant,
    BaselineComparisonStatus.newBaseline => colors.onSurfaceVariant,
  };
}

String _formatMs(double value) {
  if (!value.isFinite) {
    return '$value ms';
  }
  final text = value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(1);
  return '$text ms';
}

String _formatPercent(double value) {
  if (!value.isFinite) {
    return '$value';
  }
  return value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toStringAsFixed(1);
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.message,
    required this.color,
    required this.onColor,
    required this.onDismiss,
  });

  final String message;
  final Color color;
  final Color onColor;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(message, style: TextStyle(color: onColor)),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: Icon(Icons.close, size: 18, color: onColor),
            tooltip: 'Dismiss',
          ),
        ],
      ),
    );
  }
}
