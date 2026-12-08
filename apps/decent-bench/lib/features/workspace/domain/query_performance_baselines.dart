import 'dart:convert';

/// Current on-disk schema version for [PerformanceBaselineLibrary].
///
/// Bump this when the JSON document changes in a way that is not backward
/// compatible; [PerformanceBaselineLibrary.fromJson] rejects any other version.
const int kPerformanceBaselineLibraryVersion = 1;

/// Maximum number of baselines retained in one workspace library.
///
/// Baselines are opt-in performance snapshots, so the library keeps a bounded
/// history. When the cap is exceeded, the oldest [QueryPerformanceBaseline]
/// records are evicted first.
const int kPerformanceBaselineLibraryCap = 200;

/// Default allowed slowdown before a measurement is flagged as a regression.
const double kDefaultPerformanceTolerancePercent = 25;

/// Machine and engine context captured with a performance baseline.
///
/// Timings are only comparable when the engine version, platform, and machine
/// are roughly the same, so the environment travels with the baseline instead
/// of being inferred later.
class PerformanceEnvironment {
  const PerformanceEnvironment({
    this.engineVersion = '',
    this.platform = '',
    this.machineLabel = '',
  });

  final String engineVersion;
  final String platform;
  final String machineLabel;

  bool get isEmpty =>
      engineVersion.trim().isEmpty &&
      platform.trim().isEmpty &&
      machineLabel.trim().isEmpty;

  /// Compact, human-readable label for dialogs and exports.
  String get label {
    final parts = <String>[
      if (engineVersion.trim().isNotEmpty) engineVersion.trim(),
      if (platform.trim().isNotEmpty) platform.trim(),
      if (machineLabel.trim().isNotEmpty) machineLabel.trim(),
    ];
    return parts.isEmpty ? 'Unknown environment' : parts.join(' · ');
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'engine_version': engineVersion,
      'platform': platform,
      'machine_label': machineLabel,
    };
  }

  factory PerformanceEnvironment.fromJson(Map<String, Object?> map) {
    return PerformanceEnvironment(
      engineVersion: _asString(map['engine_version']),
      platform: _asString(map['platform']),
      machineLabel: _asString(map['machine_label']),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PerformanceEnvironment &&
        other.engineVersion == engineVersion &&
        other.platform == platform &&
        other.machineLabel == machineLabel;
  }

  @override
  int get hashCode => Object.hash(engineVersion, platform, machineLabel);
}

/// One saved performance snapshot for a query.
///
/// A baseline stores only timing metadata: SQL text, the parameter JSON used
/// for the measurement, the median duration, and environment context. It never
/// stores result rows. See `design/FUTURE_WINS.md` item 30 for the scoped
/// feature description.
class QueryPerformanceBaseline {
  const QueryPerformanceBaseline({
    required this.id,
    required this.name,
    required this.sql,
    this.parameterJson = '',
    required this.medianMs,
    this.sampleCount = 1,
    this.tolerancePercent = kDefaultPerformanceTolerancePercent,
    this.environment = const PerformanceEnvironment(),
    this.datasetSignature = '',
    required this.recordedAt,
  });

  final String id;
  final String name;
  final String sql;
  final String parameterJson;

  /// Recorded median wall-clock duration in milliseconds.
  final double medianMs;

  /// Number of measurements folded into [medianMs].
  final int sampleCount;

  /// Allowed percentage slowdown before [compareToBaseline] reports a
  /// regression. Improvements beyond the same band are reported as
  /// improvements.
  final double tolerancePercent;

  final PerformanceEnvironment environment;

  /// Caller-supplied fingerprint for the dataset the query ran against (for
  /// example row counts plus schema). An empty value means "not recorded".
  final String datasetSignature;

  final DateTime recordedAt;

  /// Stable lookup key used by [PerformanceBaselineLibrary.findByQuery].
  String get key => baselineKey(sql, parameterJson);

  QueryPerformanceBaseline copyWith({
    String? id,
    String? name,
    String? sql,
    String? parameterJson,
    double? medianMs,
    int? sampleCount,
    double? tolerancePercent,
    PerformanceEnvironment? environment,
    String? datasetSignature,
    DateTime? recordedAt,
  }) {
    return QueryPerformanceBaseline(
      id: id ?? this.id,
      name: name ?? this.name,
      sql: sql ?? this.sql,
      parameterJson: parameterJson ?? this.parameterJson,
      medianMs: medianMs ?? this.medianMs,
      sampleCount: sampleCount ?? this.sampleCount,
      tolerancePercent: tolerancePercent ?? this.tolerancePercent,
      environment: environment ?? this.environment,
      datasetSignature: datasetSignature ?? this.datasetSignature,
      recordedAt: recordedAt ?? this.recordedAt,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'name': name,
      'sql': sql,
      'parameter_json': parameterJson,
      'median_ms': medianMs,
      'sample_count': sampleCount,
      'tolerance_percent': tolerancePercent,
      'environment': environment.toJson(),
      'dataset_signature': datasetSignature,
      'recorded_at': recordedAt.toUtc().toIso8601String(),
    };
  }

  factory QueryPerformanceBaseline.fromJson(Map<String, Object?> map) {
    final id = _asString(map['id']);
    final rawName = _asString(map['name']);
    final environmentRaw = map['environment'];
    return QueryPerformanceBaseline(
      id: id,
      name: rawName.trim().isEmpty ? id : rawName,
      sql: _asString(map['sql']),
      parameterJson: _asString(map['parameter_json']),
      medianMs: _asDouble(map['median_ms']),
      sampleCount: _asInt(map['sample_count'], fallback: 1),
      tolerancePercent: _asDouble(
        map['tolerance_percent'],
        fallback: kDefaultPerformanceTolerancePercent,
      ),
      environment: environmentRaw is Map
          ? PerformanceEnvironment.fromJson(_stringMap(environmentRaw))
          : const PerformanceEnvironment(),
      datasetSignature: _asString(map['dataset_signature']),
      recordedAt:
          DateTime.tryParse(_asString(map['recorded_at'])) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

/// Versioned, bounded collection of performance baselines for one workspace.
class PerformanceBaselineLibrary {
  const PerformanceBaselineLibrary({
    this.version = kPerformanceBaselineLibraryVersion,
    this.baselines = const <QueryPerformanceBaseline>[],
  });

  static const PerformanceBaselineLibrary empty = PerformanceBaselineLibrary();

  /// On-disk schema version written by [encode].
  static const int currentVersion = kPerformanceBaselineLibraryVersion;

  /// Maximum number of baselines retained in one library.
  static const int cap = kPerformanceBaselineLibraryCap;

  final int version;
  final List<QueryPerformanceBaseline> baselines;

  /// Returns the baseline with [id], or `null` when it is not stored.
  QueryPerformanceBaseline? byId(String id) {
    for (final baseline in baselines) {
      if (baseline.id == id) {
        return baseline;
      }
    }
    return null;
  }

  /// Returns the most recently recorded baseline for [sql] and
  /// [parameterJson], matching on [baselineKey].
  ///
  /// Whitespace and case differences outside string literals are ignored, and
  /// parameter JSON is canonicalized, so callers do not need to format either
  /// value identically to the recording.
  QueryPerformanceBaseline? findByQuery(String sql, String parameterJson) {
    final key = baselineKey(sql, parameterJson);
    QueryPerformanceBaseline? match;
    for (final baseline in baselines) {
      if (baseline.key != key) {
        continue;
      }
      if (match == null || baseline.recordedAt.isAfter(match.recordedAt)) {
        match = baseline;
      }
    }
    return match;
  }

  /// Replaces the baseline with the same id, or appends it.
  ///
  /// The collection is kept sorted by name so pickers stay stable. When the
  /// result exceeds [kPerformanceBaselineLibraryCap], the oldest records are
  /// evicted.
  PerformanceBaselineLibrary upsert(QueryPerformanceBaseline baseline) {
    final updated = <QueryPerformanceBaseline>[
      for (final existing in baselines)
        if (existing.id != baseline.id) existing,
      baseline,
    ];
    if (updated.length > cap) {
      updated.sort(_compareByRecordedAtDescending);
      updated.removeRange(cap, updated.length);
    }
    updated.sort(_compareForDisplay);
    return PerformanceBaselineLibrary(
      version: version,
      baselines: List<QueryPerformanceBaseline>.unmodifiable(updated),
    );
  }

  /// Removes the baseline with [id]; removing an unknown id is a no-op.
  PerformanceBaselineLibrary remove(String id) {
    return PerformanceBaselineLibrary(
      version: version,
      baselines: List<QueryPerformanceBaseline>.unmodifiable(
        baselines.where((baseline) => baseline.id != id),
      ),
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'library_version': version,
      'baselines': <Map<String, Object?>>[
        for (final baseline in baselines) baseline.toJson(),
      ],
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory PerformanceBaselineLibrary.fromJson(Map<String, Object?> map) {
    final rawVersion = map['library_version'];
    final version = rawVersion is num ? rawVersion.toInt() : 1;
    if (version != kPerformanceBaselineLibraryVersion) {
      throw FormatException(
        'Unsupported performance baseline library_version: $version '
        '(supported: $kPerformanceBaselineLibraryVersion).',
      );
    }

    final rawBaselines = map['baselines'];
    final parsed = <QueryPerformanceBaseline>[];
    if (rawBaselines != null) {
      if (rawBaselines is! List) {
        throw const FormatException(
          'Performance baseline `baselines` must be a JSON array.',
        );
      }
      for (var index = 0; index < rawBaselines.length; index++) {
        final item = rawBaselines[index];
        if (item is! Map) {
          throw FormatException(
            'Performance baseline baselines[$index] must be a JSON object.',
          );
        }
        parsed.add(QueryPerformanceBaseline.fromJson(_stringMap(item)));
      }
    }
    if (parsed.length > cap) {
      parsed.sort(_compareByRecordedAtDescending);
      parsed.removeRange(cap, parsed.length);
      parsed.sort(_compareForDisplay);
    }

    return PerformanceBaselineLibrary(version: version, baselines: parsed);
  }

  static PerformanceBaselineLibrary decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'Performance baseline library must be a JSON object.',
      );
    }
    return PerformanceBaselineLibrary.fromJson(decoded);
  }
}

/// Outcome of comparing one current measurement with a saved baseline.
enum BaselineComparisonStatus {
  /// No usable baseline timing exists (for example a zero or invalid median),
  /// so the measurement cannot be classified.
  newBaseline,

  /// The current duration is inside the baseline's tolerance band.
  withinTolerance,

  /// The current duration is slower than the tolerated band.
  regression,

  /// The current duration is faster than the tolerated band.
  improvement;

  bool get isRegression => this == BaselineComparisonStatus.regression;

  bool get isImprovement => this == BaselineComparisonStatus.improvement;

  /// True when a comparison against a usable baseline produced a verdict.
  bool get isComparable => this != BaselineComparisonStatus.newBaseline;
}

/// Result of [compareToBaseline].
class BaselineComparison {
  const BaselineComparison({
    required this.status,
    required this.baselineMs,
    required this.currentMs,
    required this.deltaPercent,
    required this.message,
  });

  final BaselineComparisonStatus status;

  /// Median duration recorded in the baseline, in milliseconds.
  final double baselineMs;

  /// Median duration measured now, in milliseconds.
  final double currentMs;

  /// Percentage change relative to [baselineMs]. Positive means slower;
  /// negative means faster. Zero when no comparison was possible.
  final double deltaPercent;

  final String message;

  bool get isRegression => status.isRegression;

  bool get isImprovement => status.isImprovement;

  bool get isComparable => status.isComparable;
}

/// Compares [currentMs] with [baseline] using its tolerance band.
///
/// A value exactly on the tolerance boundary counts as [withinTolerance]; only
/// measurements strictly outside the band are classified as a regression or an
/// improvement.
///
/// Baselines with a non-positive or non-finite median cannot produce a
/// percentage comparison. They yield [BaselineComparisonStatus.newBaseline]
/// with a zero delta and a message asking for a fresh recording. A
/// non-finite/negative current measurement is treated the same way.
BaselineComparison compareToBaseline({
  required QueryPerformanceBaseline baseline,
  required double currentMs,
}) {
  final baselineMs = baseline.medianMs;
  final tolerance = baseline.tolerancePercent.isFinite
      ? baseline.tolerancePercent.abs()
      : kDefaultPerformanceTolerancePercent;

  if (!baselineMs.isFinite || baselineMs <= 0) {
    return BaselineComparison(
      status: BaselineComparisonStatus.newBaseline,
      baselineMs: baselineMs,
      currentMs: currentMs,
      deltaPercent: 0,
      message:
          'No usable baseline median (${_formatMs(baselineMs)}); record a '
          'fresh baseline for this query before comparing.',
    );
  }

  if (!currentMs.isFinite || currentMs < 0) {
    return BaselineComparison(
      status: BaselineComparisonStatus.newBaseline,
      baselineMs: baselineMs,
      currentMs: currentMs,
      deltaPercent: 0,
      message:
          'The current measurement (${_formatMs(currentMs)}) is not usable; '
          're-run the query and compare again.',
    );
  }

  final deltaPercent = ((currentMs - baselineMs) / baselineMs) * 100;
  final toleranceText = _formatPercentValue(tolerance);
  final deltaText = _formatSignedPercent(deltaPercent);

  if (deltaPercent < -tolerance) {
    return BaselineComparison(
      status: BaselineComparisonStatus.improvement,
      baselineMs: baselineMs,
      currentMs: currentMs,
      deltaPercent: deltaPercent,
      message:
          'Improvement: ${_formatMs(currentMs)} is $deltaText versus the '
          '${_formatMs(baselineMs)} baseline, faster than the '
          '±$toleranceText% tolerance.',
    );
  }

  if (deltaPercent > tolerance) {
    return BaselineComparison(
      status: BaselineComparisonStatus.regression,
      baselineMs: baselineMs,
      currentMs: currentMs,
      deltaPercent: deltaPercent,
      message:
          'Regression: ${_formatMs(currentMs)} is $deltaText versus the '
          '${_formatMs(baselineMs)} baseline, outside the '
          '±$toleranceText% tolerance.',
    );
  }

  return BaselineComparison(
    status: BaselineComparisonStatus.withinTolerance,
    baselineMs: baselineMs,
    currentMs: currentMs,
    deltaPercent: deltaPercent,
    message:
        'Within tolerance: ${_formatMs(currentMs)} is $deltaText versus the '
        '${_formatMs(baselineMs)} baseline (tolerance ±$toleranceText%).',
  );
}

/// Returns the median of [samples] in milliseconds.
///
/// Non-finite and negative samples are ignored. An empty or fully invalid list
/// returns `0`, which callers can treat as "no usable measurement"; the
/// comparison API does exactly that. Even-length lists average the two middle
/// values.
double medianMs(List<double> samples) {
  final valid = <double>[
    for (final sample in samples)
      if (sample.isFinite && sample >= 0) sample,
  ]..sort();
  if (valid.isEmpty) {
    return 0;
  }
  final middle = valid.length ~/ 2;
  if (valid.length.isOdd) {
    return valid[middle];
  }
  return (valid[middle - 1] + valid[middle]) / 2;
}

/// Stable identity for a query plus parameter values.
///
/// SQL whitespace is collapsed and keywords are lowercased outside quoted
/// literals/identifiers; string literals keep their exact case and spacing.
/// Parameter JSON is parsed and re-encoded with sorted object keys when it is
/// valid JSON, so formatting differences do not create duplicate baselines.
///
/// The result is an opaque lookup key, not display text.
String baselineKey(String sql, String parameterJson) {
  return '${_normalizeSqlForKey(sql)}\u0000'
      '${_normalizeParameterJsonForKey(parameterJson)}';
}

String _normalizeSqlForKey(String sql) {
  final buffer = StringBuffer();
  final pending = StringBuffer();
  var pendingSpace = false;

  void flushPending() {
    if (pending.isEmpty) {
      return;
    }
    buffer.write(pending.toString().toLowerCase());
    pending.clear();
  }

  void writeLiteral(String literal) {
    flushPending();
    if (pendingSpace && buffer.isNotEmpty) {
      buffer.write(' ');
    }
    pendingSpace = false;
    buffer.write(literal);
  }

  var index = 0;
  while (index < sql.length) {
    final char = sql[index];
    if (char.trim().isEmpty) {
      flushPending();
      if (buffer.isNotEmpty) {
        pendingSpace = true;
      }
      index++;
      continue;
    }
    if (pendingSpace) {
      buffer.write(' ');
      pendingSpace = false;
    }
    if (char == "'" || char == '"' || char == '`') {
      final start = index;
      final quote = char;
      index++;
      while (index < sql.length) {
        final inner = sql[index];
        if (inner == '\\' && index + 1 < sql.length) {
          index += 2;
          continue;
        }
        if (inner == quote) {
          if (index + 1 < sql.length && sql[index + 1] == quote) {
            index += 2;
            continue;
          }
          index++;
          break;
        }
        index++;
      }
      writeLiteral(sql.substring(start, index));
      continue;
    }
    if (char == '[') {
      final end = sql.indexOf(']', index + 1);
      if (end < 0) {
        writeLiteral(sql.substring(index));
        index = sql.length;
      } else {
        writeLiteral(sql.substring(index, end + 1));
        index = end + 1;
      }
      continue;
    }
    pending.write(char.toLowerCase());
    index++;
  }
  flushPending();
  return buffer.toString().trim();
}

String _normalizeParameterJsonForKey(String parameterJson) {
  final trimmed = parameterJson.trim();
  if (trimmed.isEmpty) {
    return '';
  }
  try {
    return jsonEncode(_canonicalizeJson(jsonDecode(trimmed)));
  } on FormatException {
    return trimmed;
  }
}

Object? _canonicalizeJson(Object? value) {
  if (value is Map) {
    final keys = <String>[for (final key in value.keys) '$key']..sort();
    return <String, Object?>{
      for (final key in keys) key: _canonicalizeJson(value[key]),
    };
  }
  if (value is List) {
    return <Object?>[for (final item in value) _canonicalizeJson(item)];
  }
  return value;
}

int _compareForDisplay(
  QueryPerformanceBaseline left,
  QueryPerformanceBaseline right,
) {
  final byName = left.name.toLowerCase().compareTo(right.name.toLowerCase());
  if (byName != 0) {
    return byName;
  }
  final byRecorded = right.recordedAt.compareTo(left.recordedAt);
  if (byRecorded != 0) {
    return byRecorded;
  }
  return left.id.compareTo(right.id);
}

int _compareByRecordedAtDescending(
  QueryPerformanceBaseline left,
  QueryPerformanceBaseline right,
) {
  final byRecorded = right.recordedAt.compareTo(left.recordedAt);
  if (byRecorded != 0) {
    return byRecorded;
  }
  return left.id.compareTo(right.id);
}

String _formatMs(double value) {
  if (!value.isFinite) {
    return '$value ms';
  }
  return '${_formatPercentValue(value)} ms';
}

String _formatPercentValue(double value) {
  if (!value.isFinite) {
    return '$value';
  }
  if (value == value.roundToDouble()) {
    return '${value.toInt()}';
  }
  return value.toStringAsFixed(1);
}

String _formatSignedPercent(double value) {
  final prefix = value >= 0 ? '+' : '';
  return '$prefix${value.toStringAsFixed(1)}%';
}

Map<String, Object?> _stringMap(Map<Object?, Object?> map) {
  return <String, Object?>{
    for (final entry in map.entries) '${entry.key}': entry.value,
  };
}

String _asString(Object? value) => value is String ? value : '';

double _asDouble(Object? value, {double fallback = 0}) {
  if (value is num) {
    return value.toDouble();
  }
  if (value is String) {
    return double.tryParse(value) ?? fallback;
  }
  return fallback;
}

int _asInt(Object? value, {int fallback = 0}) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value) ?? fallback;
  }
  return fallback;
}
