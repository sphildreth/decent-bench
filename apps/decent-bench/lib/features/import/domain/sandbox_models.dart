import 'import_models.dart';

/// One table read back from the dry-run sandbox database.
class SandboxTableSnapshot {
  const SandboxTableSnapshot({
    required this.name,
    required this.rowCount,
    required this.columns,
  });

  final String name;
  final int rowCount;
  final List<SandboxColumnSnapshot> columns;

  Map<String, Object?> toMap() {
    return <String, Object?>{
      'name': name,
      'row_count': rowCount,
      'columns': <Map<String, Object?>>[
        for (final column in columns) column.toMap(),
      ],
    };
  }

  factory SandboxTableSnapshot.fromMap(Map<String, Object?> map) {
    return SandboxTableSnapshot(
      name: map['name'] as String? ?? '',
      rowCount: (map['row_count'] as num?)?.toInt() ?? 0,
      columns: ((map['columns'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map(
            (column) => SandboxColumnSnapshot.fromMap(
              column.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .toList(growable: false),
    );
  }
}

class SandboxColumnSnapshot {
  const SandboxColumnSnapshot({
    required this.name,
    required this.type,
    required this.notNull,
  });

  final String name;
  final String type;
  final bool notNull;

  Map<String, Object?> toMap() {
    return <String, Object?>{'name': name, 'type': type, 'not_null': notNull};
  }

  factory SandboxColumnSnapshot.fromMap(Map<String, Object?> map) {
    return SandboxColumnSnapshot(
      name: map['name'] as String? ?? '',
      type: map['type'] as String? ?? '',
      notNull: map['not_null'] as bool? ?? false,
    );
  }
}

/// A planned sandbox table that collides with an existing database table.
class ImportSandboxConflict {
  const ImportSandboxConflict({
    required this.tableName,
    required this.existingColumns,
    required this.plannedColumns,
  });

  final String tableName;
  final List<String> existingColumns;
  final List<String> plannedColumns;
}

/// Result of importing into a throwaway database (ADR-0071).
class ImportSandboxPreview {
  const ImportSandboxPreview({
    required this.sandboxPath,
    required this.tables,
    required this.conflicts,
    required this.warnings,
    required this.rolledBack,
    required this.elapsed,
  });

  final String sandboxPath;
  final List<SandboxTableSnapshot> tables;
  final List<ImportSandboxConflict> conflicts;
  final List<String> warnings;
  final bool rolledBack;
  final Duration elapsed;

  int get totalRows =>
      tables.fold<int>(0, (sum, table) => sum + table.rowCount);

  List<String> get tableNames =>
      tables.map((table) => table.name).toList(growable: false);

  bool get hasConflicts => conflicts.isNotEmpty;

  bool get canApply => !rolledBack && tables.isNotEmpty && !hasConflicts;
}

/// Executes a request against a sandbox target and reads the result back.
abstract class ImportSandboxExecutor {
  Future<GenericImportSummary> run(
    GenericImportRequest request, {
    required Duration timeout,
  });

  Future<void> cancel(String jobId);

  Future<List<SandboxTableSnapshot>> readTables(String sandboxPath);
}
