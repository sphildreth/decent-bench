/// Read-only schema and table-data diff models (ADR-0070).
library;

enum SchemaObjectStatus { added, removed, changed, unchanged }

enum SchemaColumnStatus { added, removed, changed }

class SchemaColumnChange {
  const SchemaColumnChange({
    required this.name,
    required this.status,
    this.before,
    this.after,
    this.details = const <String>[],
  });

  final String name;
  final SchemaColumnStatus status;

  /// Column descriptors (`SchemaColumn.descriptor`) when present.
  final String? before;
  final String? after;
  final List<String> details;
}

class SchemaObjectDiff {
  const SchemaObjectDiff({
    required this.name,
    required this.status,
    this.columnChanges = const <SchemaColumnChange>[],
    this.indexChanges = const <String>[],
    this.constraintChanges = const <String>[],
    this.beforeSql,
    this.afterSql,
  });

  final String name;
  final SchemaObjectStatus status;
  final List<SchemaColumnChange> columnChanges;
  final List<String> indexChanges;
  final List<String> constraintChanges;
  final String? beforeSql;
  final String? afterSql;

  bool get hasChanges => status != SchemaObjectStatus.unchanged;
}

class SchemaDiffResult {
  const SchemaDiffResult({
    required this.leftLabel,
    required this.rightLabel,
    required this.objects,
  });

  final String leftLabel;
  final String rightLabel;
  final List<SchemaObjectDiff> objects;

  List<SchemaObjectDiff> get changedObjects =>
      objects.where((object) => object.hasChanges).toList(growable: false);

  int get addedCount => objects
      .where((object) => object.status == SchemaObjectStatus.added)
      .length;
  int get removedCount => objects
      .where((object) => object.status == SchemaObjectStatus.removed)
      .length;
  int get changedCount => objects
      .where((object) => object.status == SchemaObjectStatus.changed)
      .length;

  bool get hasChanges => addedCount + removedCount + changedCount > 0;

  SchemaObjectDiff? objectNamed(String name) {
    for (final object in objects) {
      if (object.name == name) {
        return object;
      }
    }
    return null;
  }
}

enum TableRowChange { onlyLeft, onlyRight, changed }

class TableRowMismatch {
  const TableRowMismatch({
    required this.change,
    required this.key,
    this.left,
    this.right,
  });

  final TableRowChange change;

  /// Key values for the row, or `row #N` when the table has no primary key.
  final String key;
  final Map<String, Object?>? left;
  final Map<String, Object?>? right;
}

class TableDataDiffResult {
  const TableDataDiffResult({
    required this.leftTable,
    required this.rightTable,
    required this.leftRowCount,
    required this.rightRowCount,
    required this.matchedCount,
    required this.onlyLeftCount,
    required this.onlyRightCount,
    required this.changedCount,
    required this.comparedRows,
    required this.mismatches,
    required this.truncated,
    this.warning,
  });

  final String leftTable;
  final String rightTable;
  final int leftRowCount;
  final int rightRowCount;
  final int matchedCount;
  final int onlyLeftCount;
  final int onlyRightCount;
  final int changedCount;
  final int comparedRows;
  final List<TableRowMismatch> mismatches;
  final bool truncated;
  final String? warning;

  int get totalDifferences => onlyLeftCount + onlyRightCount + changedCount;

  bool get isEqual => totalDifferences == 0 && !truncated;
}
