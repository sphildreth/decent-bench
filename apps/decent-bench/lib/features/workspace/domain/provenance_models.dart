import 'dart:convert';

import 'query_tab_models.dart';
import 'saved_query_models.dart';

/// Kinds of events retained in the provenance log.
enum ProvenanceEventKind { import, export, mutation }

class ProvenanceTableRecord {
  const ProvenanceTableRecord({required this.name, this.rowCount});

  final String name;
  final int? rowCount;

  Map<String, Object?> toJson() {
    return <String, Object?>{'name': name, 'row_count': rowCount};
  }

  factory ProvenanceTableRecord.fromJson(Map<String, Object?> map) {
    return ProvenanceTableRecord(
      name: (map['name'] as String?)?.trim() ?? '',
      rowCount: (map['row_count'] as num?)?.toInt(),
    );
  }
}

/// One durable provenance/audit entry.
///
/// Records are local-only, bounded by [ProvenanceLog.maxRecords], and pruned
/// oldest-first. See ADR-0075.
class ProvenanceRecord {
  const ProvenanceRecord({
    required this.id,
    required this.kind,
    required this.occurredAt,
    required this.databasePath,
    required this.summary,
    this.sourcePath,
    this.sourceSizeBytes,
    this.sourceHeaderSha256,
    this.formatLabel,
    this.profileName,
    this.tables = const <ProvenanceTableRecord>[],
    this.warnings = const <String>[],
    this.transforms = const <String>[],
    this.masking = const <String>[],
    this.sql,
    this.rowsAffected,
  });

  final String id;
  final ProvenanceEventKind kind;
  final DateTime occurredAt;
  final String databasePath;
  final String summary;
  final String? sourcePath;
  final int? sourceSizeBytes;
  final String? sourceHeaderSha256;
  final String? formatLabel;
  final String? profileName;
  final List<ProvenanceTableRecord> tables;
  final List<String> warnings;
  final List<String> transforms;
  final List<String> masking;
  final String? sql;
  final int? rowsAffected;

  bool mentionsTable(String table) {
    final needle = table.toLowerCase();
    return tables.any((target) => target.name.toLowerCase() == needle);
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'kind': kind.name,
      'occurred_at': occurredAt.toUtc().toIso8601String(),
      'database_path': databasePath,
      'summary': summary,
      'source_path': sourcePath,
      'source_size_bytes': sourceSizeBytes,
      'source_header_sha256': sourceHeaderSha256,
      'format_label': formatLabel,
      'profile_name': profileName,
      'tables': <Map<String, Object?>>[
        for (final table in tables) table.toJson(),
      ],
      'warnings': warnings,
      'transforms': transforms,
      'masking': masking,
      'sql': sql,
      'rows_affected': rowsAffected,
    };
  }

  factory ProvenanceRecord.fromJson(Map<String, Object?> map) {
    final kindName = map['kind'] as String? ?? '';
    final kind = ProvenanceEventKind.values.firstWhere(
      (value) => value.name == kindName,
      orElse: () => ProvenanceEventKind.import,
    );
    return ProvenanceRecord(
      id: (map['id'] as String?)?.trim() ?? '',
      kind: kind,
      occurredAt:
          DateTime.tryParse(map['occurred_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      databasePath: map['database_path'] as String? ?? '',
      summary: map['summary'] as String? ?? '',
      sourcePath: map['source_path'] as String?,
      sourceSizeBytes: (map['source_size_bytes'] as num?)?.toInt(),
      sourceHeaderSha256: map['source_header_sha256'] as String?,
      formatLabel: map['format_label'] as String?,
      profileName: map['profile_name'] as String?,
      tables: ((map['tables'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map(
            (table) => ProvenanceTableRecord.fromJson(
              table.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where((table) => table.name.isNotEmpty)
          .toList(growable: false),
      warnings: ((map['warnings'] as List?) ?? const <Object?>[])
          .cast<String>(),
      transforms: ((map['transforms'] as List?) ?? const <Object?>[])
          .cast<String>(),
      masking: ((map['masking'] as List?) ?? const <Object?>[]).cast<String>(),
      sql: map['sql'] as String?,
      rowsAffected: (map['rows_affected'] as num?)?.toInt(),
    );
  }
}

/// Bounded, file-backed provenance history for one workspace.
class ProvenanceLog {
  const ProvenanceLog({this.records = const <ProvenanceRecord>[]});

  static const int currentVersion = 1;
  static const int maxRecords = 500;

  static const ProvenanceLog empty = ProvenanceLog();

  final List<ProvenanceRecord> records;

  ProvenanceLog add(ProvenanceRecord record) {
    final next = <ProvenanceRecord>[
      record,
      ...records.where((existing) => existing.id != record.id),
    ];
    if (next.length > maxRecords) {
      next.removeRange(maxRecords, next.length);
    }
    return ProvenanceLog(records: next);
  }

  ProvenanceLog clear() => const ProvenanceLog();

  List<ProvenanceRecord> forTable(String table) {
    return records
        .where((record) => record.mentionsTable(table))
        .toList(growable: false);
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'log_version': currentVersion,
      'records': <Map<String, Object?>>[
        for (final record in records) record.toJson(),
      ],
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory ProvenanceLog.fromJson(Map<String, Object?> map) {
    final version = (map['log_version'] as num?)?.toInt() ?? 1;
    if (version != currentVersion) {
      throw FormatException('Unsupported log_version: $version.');
    }
    return ProvenanceLog(
      records: ((map['records'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map(
            (record) => ProvenanceRecord.fromJson(
              record.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .toList(growable: false),
    );
  }

  static ProvenanceLog decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Provenance log must be a JSON object.');
    }
    return ProvenanceLog.fromJson(decoded);
  }
}

/// What touched a table: provenance records plus the queries that reference it.
class ProvenanceImpact {
  const ProvenanceImpact({
    required this.table,
    required this.records,
    required this.savedQueries,
    required this.openTabs,
  });

  final String table;
  final List<ProvenanceRecord> records;
  final List<SavedQuery> savedQueries;
  final List<QueryTabState> openTabs;

  bool get isEmpty =>
      records.isEmpty && savedQueries.isEmpty && openTabs.isEmpty;
}

ProvenanceImpact buildProvenanceImpact({
  required String table,
  required ProvenanceLog log,
  required List<SavedQuery> savedQueries,
  required List<QueryTabState> openTabs,
}) {
  return ProvenanceImpact(
    table: table,
    records: log.forTable(table),
    savedQueries: savedQueries
        .where((query) => sqlReferencesTable(query.sql, table))
        .toList(growable: false),
    openTabs: openTabs
        .where(
          (tab) =>
              sqlReferencesTable(tab.sql, table) ||
              (tab.lastSql != null && sqlReferencesTable(tab.lastSql!, table)),
        )
        .toList(growable: false),
  );
}

/// Case-insensitive whole-identifier table reference check.
bool sqlReferencesTable(String sql, String table) {
  final name = table.trim();
  if (name.isEmpty) {
    return false;
  }
  final pattern = RegExp(
    '(?<![A-Za-z0-9_])${RegExp.escape(name)}(?![A-Za-z0-9_])',
    caseSensitive: false,
  );
  return pattern.hasMatch(sql);
}

/// Extracts target tables from common mutating/DDL statements.
List<String> tablesTouchedBySql(String sql) {
  final patterns = <RegExp>[
    RegExp(
      r'\bINSERT\s+INTO\s+([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bREPLACE\s+INTO\s+([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bUPDATE\s+([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bDELETE\s+FROM\s+([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bMERGE\s+INTO\s+([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bCREATE\s+(?:TEMP\s+|TEMPORARY\s+)?TABLE\s+(?:IF\s+NOT\s+EXISTS\s+)?([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bALTER\s+TABLE\s+([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bDROP\s+TABLE\s+(?:IF\s+EXISTS\s+)?([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
    RegExp(
      r'\bTRUNCATE\s+TABLE\s+([A-Za-z_"\[][A-Za-z0-9_."\[\]]*)',
      caseSensitive: false,
    ),
  ];
  final names = <String>{};
  for (final pattern in patterns) {
    for (final match in pattern.allMatches(sql)) {
      final raw = match.group(1) ?? '';
      final name = raw
          .split('.')
          .last
          .replaceAll(RegExp(r'["\[\]]'), '')
          .trim();
      if (name.isNotEmpty) {
        names.add(name);
      }
    }
  }
  return names.toList(growable: false)..sort();
}
