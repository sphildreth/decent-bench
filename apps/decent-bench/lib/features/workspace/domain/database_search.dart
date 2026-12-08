import 'dart:async';

import 'native_type_models.dart';
import 'schema_models.dart';

/// One column considered for a global value search.
class DatabaseSearchColumn {
  const DatabaseSearchColumn({required this.name, required this.type});

  final String name;
  final String type;

  bool get searchable {
    final family = nativeTypeFamily(baseTypeName(type));
    return family != NativeTypeFamily.binary &&
        family != NativeTypeFamily.spatial &&
        family != NativeTypeFamily.unknown;
  }

  factory DatabaseSearchColumn.fromSchema(SchemaColumn column) {
    return DatabaseSearchColumn(name: column.name, type: column.type);
  }
}

/// One table or view selected for a search.
class DatabaseSearchTable {
  const DatabaseSearchTable({
    required this.name,
    required this.columns,
    required this.isView,
    this.primaryKeyColumns = const <String>[],
  });

  final String name;
  final List<DatabaseSearchColumn> columns;
  final bool isView;
  final List<String> primaryKeyColumns;

  List<DatabaseSearchColumn> get searchableColumns =>
      columns.where((column) => column.searchable).toList(growable: false);

  factory DatabaseSearchTable.fromSchema(SchemaObjectSummary object) {
    return DatabaseSearchTable(
      name: object.name,
      columns: object.columns
          .map(DatabaseSearchColumn.fromSchema)
          .toList(growable: false),
      isView: object.kind == SchemaObjectKind.view,
      primaryKeyColumns: object.primaryKeyColumns,
    );
  }
}

class DatabaseSearchHit {
  const DatabaseSearchHit({
    required this.table,
    required this.rowId,
    required this.matchedColumn,
    required this.values,
  });

  final String table;
  final int? rowId;
  final String matchedColumn;
  final Map<String, Object?> values;
}

class DatabaseSearchUpdate {
  const DatabaseSearchUpdate({
    this.hits = const <DatabaseSearchHit>[],
    this.scannedTables = 0,
    this.totalTables = 0,
    this.done = false,
    this.cancelled = false,
    this.truncated = false,
    this.messages = const <String>[],
  });

  final List<DatabaseSearchHit> hits;
  final int scannedTables;
  final int totalTables;
  final bool done;
  final bool cancelled;
  final bool truncated;
  final List<String> messages;
}

/// Builds one bounded, parameterized search query for a table or view.
///
/// No user text is interpolated: the search term is always `$1`.
String buildDatabaseSearchSql(DatabaseSearchTable table, {required int limit}) {
  final searchable = table.searchableColumns;
  if (searchable.isEmpty) {
    throw ArgumentError('Table ${table.name} has no searchable columns.');
  }
  final conditions = <String>[
    for (final column in searchable)
      'LOWER(CAST(${quoteSearchSqlIdentifier(column.name)} AS TEXT)) LIKE \$1',
  ];
  final projection = <String>[
    if (!table.isView) 'rowid AS __rowid',
    for (final column in table.columns) quoteSearchSqlIdentifier(column.name),
  ];
  return 'SELECT ${projection.join(', ')} '
      'FROM ${quoteSearchSqlIdentifier(table.name)} '
      'WHERE ${conditions.join(' OR ')} '
      'LIMIT $limit';
}

String quoteSearchSqlIdentifier(String value) {
  return '"${value.replaceAll('"', '""')}"';
}

/// Narrow query boundary used by the search service so the domain does not
/// depend on the full workspace gateway.
abstract class DatabaseSearchGateway {
  Future<List<Map<String, Object?>>> runSearchQuery({
    required String sql,
    required List<Object?> params,
    required int limit,
  });
}

/// Searches loaded tables/views in bounded pages and streams progress.
///
/// The service never scans a table without a LIMIT, checks cancellation
/// between tables, and reports per-table failures as messages instead of
/// aborting the whole search. See ADR-0076.
class DatabaseSearchService {
  DatabaseSearchService({
    required this.gateway,
    this.pageSize = 100,
    this.maxHits = 500,
  });

  final DatabaseSearchGateway gateway;
  final int pageSize;
  final int maxHits;

  Stream<DatabaseSearchUpdate> search({
    required String term,
    required List<DatabaseSearchTable> tables,
    bool Function()? isCancelled,
  }) async* {
    final needle = term.trim().toLowerCase();
    final targets = tables
        .where((table) => table.searchableColumns.isNotEmpty)
        .toList(growable: false);
    if (needle.isEmpty || targets.isEmpty) {
      yield DatabaseSearchUpdate(totalTables: targets.length, done: true);
      return;
    }
    final allHits = <DatabaseSearchHit>[];
    final messages = <String>[];
    var scanned = 0;
    var truncated = false;
    yield DatabaseSearchUpdate(totalTables: targets.length);
    for (final table in targets) {
      if (isCancelled?.call() ?? false) {
        yield DatabaseSearchUpdate(
          scannedTables: scanned,
          totalTables: targets.length,
          done: true,
          cancelled: true,
          messages: messages,
        );
        return;
      }
      final limit = pageSize;
      try {
        final rows = await gateway.runSearchQuery(
          sql: buildDatabaseSearchSql(table, limit: limit),
          params: <Object?>['%$needle%'],
          limit: limit,
        );
        final hits = <DatabaseSearchHit>[];
        for (final row in rows) {
          final rowId = row['__rowid'];
          hits.add(
            DatabaseSearchHit(
              table: table.name,
              rowId: rowId is int ? rowId : null,
              matchedColumn: _matchedColumn(row, table, needle),
              values: row,
            ),
          );
        }
        if (hits.length >= limit) {
          truncated = true;
        }
        allHits.addAll(hits);
        final reachedMax = allHits.length >= maxHits;
        if (reachedMax) {
          truncated = true;
        }
        scanned++;
        yield DatabaseSearchUpdate(
          hits: hits,
          scannedTables: scanned,
          totalTables: targets.length,
          truncated: truncated,
          messages: messages,
        );
        if (reachedMax) {
          break;
        }
      } on Object catch (error) {
        scanned++;
        messages.add('Could not search ${table.name}: $error');
        yield DatabaseSearchUpdate(
          scannedTables: scanned,
          totalTables: targets.length,
          truncated: truncated,
          messages: messages,
        );
      }
    }
    yield DatabaseSearchUpdate(
      scannedTables: scanned,
      totalTables: targets.length,
      done: true,
      truncated: truncated || allHits.length >= maxHits,
      messages: messages,
    );
  }

  String _matchedColumn(
    Map<String, Object?> row,
    DatabaseSearchTable table,
    String needle,
  ) {
    for (final column in table.searchableColumns) {
      final value = formatCellValue(row[column.name]).toLowerCase();
      if (value.contains(needle)) {
        return column.name;
      }
    }
    return table.searchableColumns.first.name;
  }
}
