import 'dart:convert';

/// Point-in-time profiling metrics for a single column.
///
/// Every metric is optional because a profile run can skip expensive metrics
/// (for example [distinctCount] when the distinct metric was not computed) or
/// because a column only exists in one of the compared snapshots.
class ProfilingColumnSnapshot {
  const ProfilingColumnSnapshot({
    required this.column,
    this.nullPercent,
    this.distinctCount,
    this.minValue,
    this.maxValue,
  });

  final String column;
  final double? nullPercent;
  final int? distinctCount;
  final String? minValue;
  final String? maxValue;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'column': column,
      'null_percent': nullPercent,
      'distinct_count': distinctCount,
      'min_value': minValue,
      'max_value': maxValue,
    };
  }

  factory ProfilingColumnSnapshot.fromJson(Map<String, Object?> map) {
    return ProfilingColumnSnapshot(
      column: map['column'] as String? ?? '',
      nullPercent: _asDouble(map['null_percent']),
      distinctCount: _asInt(map['distinct_count']),
      minValue: map['min_value'] as String?,
      maxValue: map['max_value'] as String?,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProfilingColumnSnapshot &&
      other.column == column &&
      other.nullPercent == nullPercent &&
      other.distinctCount == distinctCount &&
      other.minValue == minValue &&
      other.maxValue == maxValue;

  @override
  int get hashCode =>
      Object.hash(column, nullPercent, distinctCount, minValue, maxValue);
}

/// One recorded profile of one table at a point in time.
class ProfilingSnapshot {
  const ProfilingSnapshot({
    required this.id,
    required this.recordedAt,
    required this.table,
    required this.rowCount,
    required this.schemaFingerprint,
    required this.columns,
    this.duplicateGroupCount,
  });

  final String id;
  final DateTime recordedAt;
  final String table;
  final int rowCount;
  final String schemaFingerprint;
  final List<ProfilingColumnSnapshot> columns;
  final int? duplicateGroupCount;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'recorded_at': recordedAt.toUtc().toIso8601String(),
      'table': table,
      'row_count': rowCount,
      'schema_fingerprint': schemaFingerprint,
      'duplicate_group_count': duplicateGroupCount,
      'columns': <Map<String, Object?>>[
        for (final column in columns) column.toJson(),
      ],
    };
  }

  factory ProfilingSnapshot.fromJson(Map<String, Object?> map) {
    return ProfilingSnapshot(
      id: map['id'] as String? ?? '',
      recordedAt: _asDateTime(map['recorded_at']),
      table: map['table'] as String? ?? '',
      rowCount: _asInt(map['row_count']) ?? 0,
      schemaFingerprint: map['schema_fingerprint'] as String? ?? '',
      columns: _asMapList(map['columns'])
          .map(ProfilingColumnSnapshot.fromJson)
          .toList(growable: false),
      duplicateGroupCount: _asInt(map['duplicate_group_count']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ProfilingSnapshot &&
      other.id == id &&
      other.recordedAt.microsecondsSinceEpoch ==
          recordedAt.microsecondsSinceEpoch &&
      other.table == table &&
      other.rowCount == rowCount &&
      other.schemaFingerprint == schemaFingerprint &&
      other.duplicateGroupCount == duplicateGroupCount &&
      _listEquals(other.columns, columns);

  @override
  int get hashCode => Object.hash(
    id,
    recordedAt.microsecondsSinceEpoch,
    table,
    rowCount,
    schemaFingerprint,
    duplicateGroupCount,
    Object.hashAll(columns),
  );
}

/// Newest-first history of [ProfilingSnapshot]s for a workspace.
///
/// Retention is bounded so the history file stays small: at most
/// [maxSnapshots] snapshots in total and [maxSnapshotsPerTable] per table.
class ProfilingHistory {
  const ProfilingHistory({
    this.version = currentVersion,
    this.snapshots = const <ProfilingSnapshot>[],
  });

  static const int currentVersion = 1;
  static const int maxSnapshots = 200;
  static const int maxSnapshotsPerTable = 50;

  static const ProfilingHistory empty = ProfilingHistory();

  final int version;
  final List<ProfilingSnapshot> snapshots;

  /// Adds [snapshot] as the newest entry and applies retention caps.
  ///
  /// A snapshot whose id already exists is replaced rather than duplicated.
  /// The caller is responsible for passing a snapshot that is newer than the
  /// recorded ones; the list remains in insertion order.
  ProfilingHistory add(ProfilingSnapshot snapshot) {
    final next = <ProfilingSnapshot>[
      snapshot,
      for (final existing in snapshots)
        if (existing.id != snapshot.id) existing,
    ];
    final perTableCounts = <String, int>{};
    final retained = <ProfilingSnapshot>[];
    for (final item in next) {
      final count = perTableCounts[item.table] ?? 0;
      if (count >= maxSnapshotsPerTable) {
        continue;
      }
      perTableCounts[item.table] = count + 1;
      retained.add(item);
    }
    final capped = retained.length > maxSnapshots
        ? retained.sublist(0, maxSnapshots)
        : retained;
    return ProfilingHistory(
      version: version,
      snapshots: List<ProfilingSnapshot>.unmodifiable(capped),
    );
  }

  /// Snapshots for [table], newest first.
  List<ProfilingSnapshot> forTable(String table) {
    return snapshots
        .where((snapshot) => snapshot.table == table)
        .toList(growable: false);
  }

  /// Distinct table names, ordered by their newest snapshot first.
  List<String> get tables {
    final seen = <String>{};
    return <String>[
      for (final snapshot in snapshots)
        if (seen.add(snapshot.table)) snapshot.table,
    ];
  }

  /// Removes every snapshot for [table].
  ProfilingHistory removeTable(String table) {
    return ProfilingHistory(
      version: version,
      snapshots: List<ProfilingSnapshot>.unmodifiable(
        snapshots.where((snapshot) => snapshot.table != table),
      ),
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'history_version': version,
      'snapshots': <Map<String, Object?>>[
        for (final snapshot in snapshots) snapshot.toJson(),
      ],
    };
  }

  factory ProfilingHistory.fromJson(Map<String, Object?> map) {
    final version = _asInt(map['history_version']) ?? currentVersion;
    if (version != currentVersion) {
      throw FormatException('Unsupported history_version: $version.');
    }
    return ProfilingHistory(
      version: version,
      snapshots: List<ProfilingSnapshot>.unmodifiable(
        _asMapList(map['snapshots']).map(ProfilingSnapshot.fromJson),
      ),
    );
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  static ProfilingHistory decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Profiling history must be a JSON object.');
    }
    return ProfilingHistory.fromJson(decoded);
  }
}

/// Null-percentage movement for one column between two snapshots.
class ProfilingColumnTrend {
  const ProfilingColumnTrend({
    required this.column,
    required this.fromNullPercent,
    required this.toNullPercent,
    required this.deltaPercent,
  });

  final String column;
  final double? fromNullPercent;
  final double? toNullPercent;

  /// [toNullPercent] minus [fromNullPercent], or null when either side is
  /// unknown.
  final double? deltaPercent;

  @override
  bool operator ==(Object other) =>
      other is ProfilingColumnTrend &&
      other.column == column &&
      other.fromNullPercent == fromNullPercent &&
      other.toNullPercent == toNullPercent &&
      other.deltaPercent == deltaPercent;

  @override
  int get hashCode =>
      Object.hash(column, fromNullPercent, toNullPercent, deltaPercent);
}

/// Oldest-to-newest comparison of the snapshots inside a table window.
class ProfilingTrend {
  const ProfilingTrend({
    required this.table,
    required this.from,
    required this.to,
    required this.rowCountDelta,
    required this.columnTrends,
    required this.schemaDrift,
    required this.comparedSnapshotCount,
  });

  final String table;
  final ProfilingSnapshot? from;
  final ProfilingSnapshot? to;
  final int? rowCountDelta;
  final List<ProfilingColumnTrend> columnTrends;
  final bool schemaDrift;
  final int comparedSnapshotCount;

  bool get isEmpty => comparedSnapshotCount == 0;

  @override
  bool operator ==(Object other) =>
      other is ProfilingTrend &&
      other.table == table &&
      other.from == from &&
      other.to == to &&
      other.rowCountDelta == rowCountDelta &&
      other.schemaDrift == schemaDrift &&
      other.comparedSnapshotCount == comparedSnapshotCount &&
      _listEquals(other.columnTrends, columnTrends);

  @override
  int get hashCode => Object.hash(
    table,
    from,
    to,
    rowCountDelta,
    schemaDrift,
    comparedSnapshotCount,
    Object.hashAll(columnTrends),
  );
}

/// Compares the oldest and newest snapshots in the newest [maxSnapshots]
/// window for [table].
///
/// Returns an empty trend (null [ProfilingTrend.from] / [ProfilingTrend.to])
/// when the table has no recorded snapshots. A window with a single snapshot
/// has a zero row-count delta and no schema drift.
ProfilingTrend computeProfilingTrend(
  ProfilingHistory history,
  String table, {
  int maxSnapshots = 10,
}) {
  if (maxSnapshots < 1) {
    throw ArgumentError.value(
      maxSnapshots,
      'maxSnapshots',
      'must be at least 1',
    );
  }
  final window = history
      .forTable(table)
      .take(maxSnapshots)
      .toList(growable: false);
  if (window.isEmpty) {
    return ProfilingTrend(
      table: table,
      from: null,
      to: null,
      rowCountDelta: null,
      columnTrends: const <ProfilingColumnTrend>[],
      schemaDrift: false,
      comparedSnapshotCount: 0,
    );
  }
  final to = window.first;
  final from = window.last;
  final fromColumns = <String, ProfilingColumnSnapshot>{
    for (final column in from.columns) column.column: column,
  };
  final toColumns = <String, ProfilingColumnSnapshot>{
    for (final column in to.columns) column.column: column,
  };
  final columnNames = <String>{...fromColumns.keys, ...toColumns.keys}.toList()
    ..sort();
  return ProfilingTrend(
    table: table,
    from: from,
    to: to,
    rowCountDelta: to.rowCount - from.rowCount,
    columnTrends: List<ProfilingColumnTrend>.unmodifiable(
      <ProfilingColumnTrend>[
        for (final column in columnNames)
          ProfilingColumnTrend(
            column: column,
            fromNullPercent: fromColumns[column]?.nullPercent,
            toNullPercent: toColumns[column]?.nullPercent,
            deltaPercent: _nullPercentDelta(
              fromColumns[column],
              toColumns[column],
            ),
          ),
      ],
    ),
    schemaDrift: from.schemaFingerprint != to.schemaFingerprint,
    comparedSnapshotCount: window.length,
  );
}

/// Deterministic, locale-independent one-line summary of [trend].
String profilingTrendSummary(ProfilingTrend trend) {
  final from = trend.from;
  final to = trend.to;
  if (from == null || to == null) {
    return '${trend.table}: no profiling snapshots recorded yet.';
  }
  if (trend.comparedSnapshotCount <= 1) {
    return '${trend.table}: latest snapshot has ${to.rowCount} row(s); '
        'no trend yet.';
  }
  final parts = <String>[
    'rows ${_signedInt(trend.rowCountDelta ?? 0)} '
        '(${from.rowCount} -> ${to.rowCount})',
  ];
  for (final column in trend.columnTrends) {
    final delta = column.deltaPercent;
    if (delta == null) {
      continue;
    }
    parts.add('${column.column} null% ${_signedPercent(delta)}');
  }
  if (trend.schemaDrift) {
    parts.add('schema drift detected');
  }
  return '${trend.table} over ${trend.comparedSnapshotCount} snapshots: '
      '${parts.join('; ')}.';
}

double? _nullPercentDelta(
  ProfilingColumnSnapshot? from,
  ProfilingColumnSnapshot? to,
) {
  final fromPercent = from?.nullPercent;
  final toPercent = to?.nullPercent;
  if (fromPercent == null || toPercent == null) {
    return null;
  }
  return toPercent - fromPercent;
}

String _signedInt(int value) {
  if (value == 0) {
    return '0';
  }
  return value > 0 ? '+$value' : '$value';
}

String _signedPercent(double value) {
  final formatted = value.abs().toStringAsFixed(2);
  if (value == 0) {
    return '0.00pp';
  }
  return value > 0 ? '+${formatted}pp' : '-${formatted}pp';
}

DateTime _asDateTime(Object? value) {
  return DateTime.tryParse(value as String? ?? '')?.toUtc() ??
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value);
  }
  return null;
}

double? _asDouble(Object? value) {
  if (value is num) {
    return value.toDouble();
  }
  if (value is String) {
    return double.tryParse(value);
  }
  return null;
}

List<Map<String, Object?>> _asMapList(Object? value) {
  return ((value as List?) ?? const <Object?>[])
      .whereType<Map>()
      .map((map) => Map<String, Object?>.from(map))
      .toList(growable: false);
}

bool _listEquals<T>(List<T> left, List<T> right) {
  if (left.length != right.length) {
    return false;
  }
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) {
      return false;
    }
  }
  return true;
}
