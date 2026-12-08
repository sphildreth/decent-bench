import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'schema_models.dart';

/// A named, persisted snapshot of a database schema (BEN-65).
///
/// Versions are the baseline for [SchemaEvolutionService] migration plans. The
/// embedded [snapshot] is serialized with the same key names that
/// [SchemaSnapshot.fromMap] expects, so a version can be decoded without the
/// bridge and still drive every schema consumer.
class SchemaVersion {
  const SchemaVersion({
    required this.id,
    required this.label,
    required this.recordedAt,
    required this.fingerprint,
    required this.snapshot,
  });

  /// Stable identifier used by [SchemaVersionLibrary.byId].
  final String id;

  /// Human-readable label such as `v1 - before order totals`.
  final String label;

  /// Wall-clock time at which the snapshot was recorded.
  final DateTime recordedAt;

  /// Structural fingerprint from [schemaFingerprint].
  ///
  /// The fingerprint deliberately ignores `loadedAt`, row counts, index
  /// freshness, and cached DDL, so re-recording an unchanged schema produces
  /// the same value.
  final String fingerprint;

  final SchemaSnapshot snapshot;

  /// Records [snapshot] under [id] and [label], computing the fingerprint.
  ///
  /// [recordedAt] defaults to the current UTC time. This is the convenience
  /// path for the workspace when the user records the live schema.
  factory SchemaVersion.record({
    required String id,
    required String label,
    required SchemaSnapshot snapshot,
    DateTime? recordedAt,
  }) {
    return SchemaVersion(
      id: id,
      label: label,
      recordedAt: recordedAt ?? DateTime.now().toUtc(),
      fingerprint: schemaFingerprint(snapshot),
      snapshot: snapshot,
    );
  }

  /// Short fingerprint suitable for a badge in the dialog.
  String get shortFingerprint =>
      fingerprint.length <= 12 ? fingerprint : fingerprint.substring(0, 12);

  /// Decodes a version written by [toJson].
  ///
  /// Throws [FormatException] when the id or snapshot is missing. A missing
  /// fingerprint is recomputed from the snapshot so hand-written fixtures stay
  /// usable.
  factory SchemaVersion.fromJson(Map<String, Object?> map) {
    final id = map['id'] as String?;
    if (id == null || id.trim().isEmpty) {
      throw const FormatException('Schema version is missing id.');
    }
    final snapshotMap = _stringMapOrNull(map['snapshot']);
    if (snapshotMap == null) {
      throw const FormatException('Schema version is missing snapshot.');
    }
    final recordedAt = DateTime.tryParse(map['recordedAt'] as String? ?? '');
    if (recordedAt == null) {
      throw const FormatException('Schema version is missing recordedAt.');
    }
    final snapshot = SchemaSnapshot.fromMap(snapshotMap);
    final encodedFingerprint = (map['fingerprint'] as String? ?? '').trim();
    return SchemaVersion(
      id: id,
      label: map['label'] as String? ?? id,
      recordedAt: recordedAt,
      fingerprint: encodedFingerprint.isEmpty
          ? schemaFingerprint(snapshot)
          : encodedFingerprint,
      snapshot: snapshot,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'label': label,
      'recordedAt': recordedAt.toIso8601String(),
      'fingerprint': fingerprint,
      'snapshot': schemaSnapshotToMap(snapshot),
    };
  }
}

/// An ordered, bounded collection of [SchemaVersion] values (BEN-65).
///
/// The library is intentionally mutable because the workspace owns a single
/// instance and the dialog records into it. [versions] is returned in newest
/// first order and is capped at [maxVersions] entries; older entries are
/// discarded on [add].
class SchemaVersionLibrary {
  SchemaVersionLibrary({List<SchemaVersion> versions = const <SchemaVersion>[]})
    : _versions = List<SchemaVersion>.of(versions) {
    if (_versions.length > maxVersions) {
      _versions.removeRange(maxVersions, _versions.length);
    }
  }

  /// Maximum number of retained versions.
  static const int maxVersions = 50;

  /// Current JSON document format.
  static const int currentFormatVersion = 1;

  final List<SchemaVersion> _versions;

  /// Recorded versions, newest first. The returned list is unmodifiable.
  List<SchemaVersion> get versions =>
      List<SchemaVersion>.unmodifiable(_versions);

  /// Inserts [version] at the front, replacing any entry with the same id.
  ///
  /// When the library grows past [maxVersions], the oldest entries are removed.
  void add(SchemaVersion version) {
    _versions.removeWhere((existing) => existing.id == version.id);
    _versions.insert(0, version);
    if (_versions.length > maxVersions) {
      _versions.removeRange(maxVersions, _versions.length);
    }
  }

  /// Returns the version with [id], or null when it is not recorded.
  SchemaVersion? byId(String id) {
    for (final version in _versions) {
      if (version.id == id) {
        return version;
      }
    }
    return null;
  }

  /// Removes the version with [id]. Returns true when an entry was removed.
  bool remove(String id) {
    final before = _versions.length;
    _versions.removeWhere((version) => version.id == id);
    return _versions.length != before;
  }

  /// Decodes a library document written by [encode].
  ///
  /// An absent format version is treated as [currentFormatVersion]; a newer
  /// format version is rejected rather than silently misread.
  factory SchemaVersionLibrary.fromJson(Map<String, Object?> map) {
    final formatVersion = _asInt(map['formatVersion']) ?? currentFormatVersion;
    if (formatVersion > currentFormatVersion) {
      throw FormatException(
        'Unsupported schema version library format: $formatVersion.',
      );
    }
    final versions = <SchemaVersion>[
      for (final item in (map['versions'] as List? ?? const <Object?>[]))
        if (_stringMapOrNull(item) != null)
          SchemaVersion.fromJson(_stringMapOrNull(item)!),
    ];
    return SchemaVersionLibrary(versions: versions);
  }

  /// Decodes a JSON string written by [encode].
  factory SchemaVersionLibrary.decode(String source) {
    final decoded = jsonDecode(source);
    final map = _stringMapOrNull(decoded);
    if (map == null) {
      throw const FormatException(
        'Schema version library must be a JSON object.',
      );
    }
    return SchemaVersionLibrary.fromJson(map);
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'formatVersion': currentFormatVersion,
      'versions': <Map<String, Object?>>[
        for (final version in _versions) version.toJson(),
      ],
    };
  }

  /// Encodes the library as indented JSON for file persistence.
  String encode() {
    return const JsonEncoder.withIndent('  ').convert(toJson());
  }
}

/// A single reviewable migration statement (BEN-65).
class MigrationStatement {
  const MigrationStatement({
    required this.sql,
    required this.description,
    required this.destructive,
    required this.backwardCompatible,
  });

  /// A complete SQL statement, including its trailing semicolon.
  final String sql;

  /// Short human-readable explanation shown next to [sql].
  final String description;

  /// True when applying the statement can lose data or schema objects.
  final bool destructive;

  /// True when older clients can keep working against the migrated schema.
  final bool backwardCompatible;
}

/// A reviewed set of migration statements produced by [SchemaEvolutionService].
///
/// The plan never executes SQL. It is a value object for display, copying, and
/// opening in the SQL editor.
class MigrationPlan {
  const MigrationPlan({
    this.fromVersionId,
    this.fromVersionLabel,
    required this.statements,
    required this.warnings,
    required this.destructive,
  });

  /// Baseline version id, when the plan was generated from a recorded version.
  final String? fromVersionId;

  /// Baseline version label, when the plan was generated from a recorded
  /// version.
  final String? fromVersionLabel;

  final List<MigrationStatement> statements;

  /// Problems that need review and that no statement in this plan resolves.
  final List<String> warnings;

  /// True when any statement is destructive.
  final bool destructive;

  /// True when at least one statement was generated.
  bool get hasChanges => statements.isNotEmpty;

  /// True when every generated statement is backward compatible.
  bool get backwardCompatible =>
      statements.every((statement) => statement.backwardCompatible);

  /// All statements joined by a newline, ready for the SQL editor.
  String toSql() {
    return statements.map((statement) => statement.sql).join('\n');
  }
}

/// Serializes [snapshot] using the key names expected by
/// [SchemaSnapshot.fromMap].
///
/// This is the persistence half of the schema model pair; it is public so
/// callers can store raw snapshots without wrapping them in a version.
Map<String, Object?> schemaSnapshotToMap(SchemaSnapshot snapshot) {
  return <String, Object?>{
    'objects': <Map<String, Object?>>[
      for (final object in snapshot.objects) _objectToMap(object),
    ],
    'indexes': <Map<String, Object?>>[
      for (final index in snapshot.indexes) _indexToMap(index),
    ],
    'triggers': <Map<String, Object?>>[
      for (final trigger in snapshot.triggers) _triggerToMap(trigger),
    ],
    'loadedAt': snapshot.loadedAt.toIso8601String(),
  };
}

/// Computes a deterministic structural fingerprint for [snapshot].
///
/// Row counts, load timestamps, DDL caches, and index freshness flags are
/// excluded so that re-opening the same database yields the same fingerprint.
String schemaFingerprint(SchemaSnapshot snapshot) {
  final canonical = <String, Object?>{
    'objects': <Map<String, Object?>>[
      for (final object in _sortedObjects(snapshot.objects))
        _canonicalObjectMap(object),
    ],
    'indexes': <Map<String, Object?>>[
      for (final index in _sortedIndexes(snapshot.indexes))
        _canonicalIndexMap(index),
    ],
    'triggers': <Map<String, Object?>>[
      for (final trigger in _sortedTriggers(snapshot.triggers))
        _canonicalTriggerMap(trigger),
    ],
  };
  return sha256.convert(utf8.encode(jsonEncode(canonical))).toString();
}

Map<String, Object?> _objectToMap(SchemaObjectSummary object) {
  return <String, Object?>{
    'name': object.name,
    'kind': object.kind.name,
    'temporary': object.temporary,
    'ddl': object.ddl,
    'rowCount': object.rowCount,
    'primaryKeyColumns': object.primaryKeyColumns,
    'foreignKeys': <Map<String, Object?>>[
      for (final foreignKey in object.foreignKeys)
        <String, Object?>{
          'name': foreignKey.name,
          'columns': foreignKey.columns,
          'referencedTable': foreignKey.referencedTable,
          'referencedColumns': foreignKey.referencedColumns,
          'onDelete': foreignKey.onDelete,
          'onUpdate': foreignKey.onUpdate,
        },
    ],
    'columns': <Map<String, Object?>>[
      for (final column in object.columns) _columnToMap(column),
    ],
    'checks': <Map<String, Object?>>[
      for (final check in object.checks)
        <String, Object?>{'name': check.name, 'exprSql': check.exprSql},
    ],
    'sqlText': object.sqlText,
    'viewDependencies': object.viewDependencies,
  };
}

Map<String, Object?> _columnToMap(SchemaColumn column) {
  return <String, Object?>{
    'name': column.name,
    'type': column.type,
    'notNull': column.notNull,
    'unique': column.unique,
    'primaryKey': column.primaryKey,
    'defaultExpr': column.defaultExpr,
    'generatedExpr': column.generatedExpr,
    'generatedStored': column.generatedStored,
    'autoIncrement': column.autoIncrement,
    'refTable': column.refTable,
    'refColumn': column.refColumn,
    'refOnDelete': column.refOnDelete,
    'refOnUpdate': column.refOnUpdate,
  };
}

Map<String, Object?> _indexToMap(IndexSummary index) {
  return <String, Object?>{
    'name': index.name,
    'table': index.table,
    'columns': index.columns,
    'includeColumns': index.includeColumns,
    'unique': index.unique,
    'kind': index.kind,
    'temporary': index.temporary,
    'predicateSql': index.predicateSql,
    'ddl': index.ddl,
    'fresh': index.fresh,
  };
}

Map<String, Object?> _triggerToMap(TriggerSummary trigger) {
  return <String, Object?>{
    'name': trigger.name,
    'targetName': trigger.targetName,
    'targetKind': trigger.targetKind,
    'timing': trigger.timing,
    'events': trigger.events,
    'eventsMask': trigger.eventsMask,
    'forEachRow': trigger.forEachRow,
    'temporary': trigger.temporary,
    'actionSql': trigger.actionSql,
    'ddl': trigger.ddl,
  };
}

List<SchemaObjectSummary> _sortedObjects(List<SchemaObjectSummary> objects) {
  final sorted = List<SchemaObjectSummary>.of(objects)
    ..sort((left, right) {
      final byName = left.name.compareTo(right.name);
      return byName != 0 ? byName : left.kind.name.compareTo(right.kind.name);
    });
  return sorted;
}

List<IndexSummary> _sortedIndexes(List<IndexSummary> indexes) {
  final sorted = List<IndexSummary>.of(indexes)
    ..sort((left, right) {
      final byTable = left.table.compareTo(right.table);
      return byTable != 0 ? byTable : left.name.compareTo(right.name);
    });
  return sorted;
}

List<TriggerSummary> _sortedTriggers(List<TriggerSummary> triggers) {
  final sorted = List<TriggerSummary>.of(triggers)
    ..sort((left, right) {
      final byTarget = left.targetName.compareTo(right.targetName);
      return byTarget != 0 ? byTarget : left.name.compareTo(right.name);
    });
  return sorted;
}

Map<String, Object?> _canonicalColumnMap(SchemaColumn column) {
  return <String, Object?>{
    'name': column.name,
    'type': column.type,
    'notNull': column.notNull,
    'unique': column.unique,
    'primaryKey': column.primaryKey,
    'defaultExpr': column.defaultExpr,
    'generatedExpr': column.generatedExpr,
    'generatedStored': column.generatedStored,
    'autoIncrement': column.autoIncrement,
    'refTable': column.refTable,
    'refColumn': column.refColumn,
    'refOnDelete': column.refOnDelete,
    'refOnUpdate': column.refOnUpdate,
  };
}

Map<String, Object?> _canonicalObjectMap(SchemaObjectSummary object) {
  final foreignKeys = List<SchemaForeignKey>.of(object.foreignKeys)
    ..sort((left, right) {
      final byName = (left.name ?? '').compareTo(right.name ?? '');
      return byName != 0
          ? byName
          : left.columns.join(',').compareTo(right.columns.join(','));
    });
  final checks = List<SchemaCheckConstraint>.of(object.checks)
    ..sort((left, right) {
      final byName = left.name.compareTo(right.name);
      return byName != 0 ? byName : left.exprSql.compareTo(right.exprSql);
    });
  final dependencies = List<String>.of(object.viewDependencies)..sort();
  return <String, Object?>{
    'name': object.name,
    'kind': object.kind.name,
    'temporary': object.temporary,
    'primaryKeyColumns': object.primaryKeyColumns,
    'foreignKeys': <Map<String, Object?>>[
      for (final foreignKey in foreignKeys)
        <String, Object?>{
          'name': foreignKey.name,
          'columns': foreignKey.columns,
          'referencedTable': foreignKey.referencedTable,
          'referencedColumns': foreignKey.referencedColumns,
          'onDelete': foreignKey.onDelete,
          'onUpdate': foreignKey.onUpdate,
        },
    ],
    'columns': <Map<String, Object?>>[
      for (final column in object.columns) _canonicalColumnMap(column),
    ],
    'checks': <Map<String, Object?>>[
      for (final check in checks)
        <String, Object?>{'name': check.name, 'exprSql': check.exprSql},
    ],
    'sqlText': object.sqlText,
    'viewDependencies': dependencies,
  };
}

Map<String, Object?> _canonicalIndexMap(IndexSummary index) {
  return <String, Object?>{
    'name': index.name,
    'table': index.table,
    'columns': index.columns,
    'includeColumns': index.includeColumns,
    'unique': index.unique,
    'kind': index.kind.toLowerCase(),
    'temporary': index.temporary,
    'predicateSql': index.predicateSql,
  };
}

Map<String, Object?> _canonicalTriggerMap(TriggerSummary trigger) {
  final events = List<String>.of(trigger.events)..sort();
  return <String, Object?>{
    'name': trigger.name,
    'targetName': trigger.targetName,
    'targetKind': trigger.targetKind,
    'timing': trigger.timing,
    'events': events,
    'forEachRow': trigger.forEachRow,
    'temporary': trigger.temporary,
    'actionSql': trigger.actionSql,
  };
}

Map<String, Object?>? _stringMapOrNull(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map<Object?, Object?>) {
    return value.map((key, item) => MapEntry(key.toString(), item));
  }
  return null;
}

int? _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return null;
}
