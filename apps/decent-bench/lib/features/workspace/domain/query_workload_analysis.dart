import 'query_phase_models.dart';
import 'query_tab_models.dart';
import 'sql_vocabulary.dart';

/// A read-only workload summary derived from recent query history.
///
/// Analysis is pure: it does not touch a database, persist anything, or mutate
/// the supplied history. Every recommendation in [indexHints] is advisory and
/// is never applied automatically.
class QueryWorkloadAnalysis {
  const QueryWorkloadAnalysis({
    required this.analyzedCount,
    required this.windowStart,
    required this.windowEnd,
    required this.mostFrequent,
    required this.slowest,
    required this.failing,
    required this.unusedTables,
    required this.indexHints,
    required this.elapsedTrend,
    required this.warnings,
  });

  /// Number of history entries that fell inside the bounded analysis window.
  ///
  /// Blank SQL entries still count here, but they are skipped when grouping
  /// statistics and trigger a warning.
  final int analyzedCount;

  /// Timestamp of the oldest analyzed entry, or null when nothing was analyzed.
  final DateTime? windowStart;

  /// Timestamp of the newest analyzed entry, or null when nothing was analyzed.
  final DateTime? windowEnd;

  /// Up to ten statements ordered by run count (descending).
  final List<WorkloadQueryStat> mostFrequent;

  /// Up to ten statements ordered by average elapsed time (descending).
  final List<WorkloadQueryStat> slowest;

  /// Statements with at least one failed run, ordered by failure count.
  final List<WorkloadQueryStat> failing;

  /// Schema tables that no completed query referenced, in case-insensitive
  /// name order. When history contains no completed queries every supplied
  /// schema table is reported here and a warning explains why.
  final List<String> unusedTables;

  /// Advisory equality-column index suggestions ordered by frequency.
  ///
  /// Hints are derived from all analyzed outcomes (completed, failed, and
  /// cancelled), because a failed equality lookup can still indicate a useful
  /// index. [WorkloadIndexHint.occurrences] counts runs, not predicates.
  final List<WorkloadIndexHint> indexHints;

  /// Average elapsed time per time slice, in chronological order.
  ///
  /// At most `maxBuckets` slices are produced. Slices that contain no runs are
  /// omitted, so every bucket has a non-zero [WorkloadElapsedBucket.count].
  final List<WorkloadElapsedBucket> elapsedTrend;

  /// Human-readable caveats about the analysis window or its inputs.
  final List<String> warnings;

  bool get isEmpty => analyzedCount == 0;
}

/// Aggregated statistics for one normalized statement shape.
class WorkloadQueryStat {
  const WorkloadQueryStat({
    required this.sql,
    required this.normalizedSql,
    required this.runCount,
    required this.successCount,
    required this.failureCount,
    required this.totalElapsed,
    required this.averageElapsed,
    required this.maxElapsed,
    required this.lastRanAt,
    required this.tables,
  });

  /// SQL text from the most recent analyzed run of this statement shape.
  final String sql;

  /// Grouping key produced by [normalizeWorkloadSql].
  final String normalizedSql;

  /// Total runs across all outcomes (completed, failed, and cancelled).
  final int runCount;

  /// Runs whose outcome was completed.
  final int successCount;

  /// Runs whose outcome was failed. Cancelled runs are neither success nor
  /// failure, so they only contribute to [runCount].
  final int failureCount;

  /// Sum of elapsed times across all runs of this statement shape.
  final Duration totalElapsed;

  /// Mean elapsed time across all runs of this statement shape.
  final Duration averageElapsed;

  /// Longest elapsed time observed for this statement shape.
  final Duration maxElapsed;

  /// Timestamp of the most recent run of this statement shape.
  final DateTime lastRanAt;

  /// Schema table names referenced by this statement shape, sorted by name.
  final List<String> tables;
}

/// An advisory index suggestion derived from equality predicates.
///
/// Nothing in this model creates an index; it only records evidence that a
/// column is filtered or joined by equality often enough to be worth review.
class WorkloadIndexHint {
  const WorkloadIndexHint({
    required this.table,
    required this.columns,
    required this.reason,
    required this.occurrences,
  });

  /// Canonical schema table name that the hint applies to.
  final String table;

  /// Candidate index columns. Equality hints currently use one column.
  final List<String> columns;

  /// Short explanation suitable for display next to the hint.
  final String reason;

  /// Number of analyzed runs whose SQL contained the equality predicate.
  final int occurrences;
}

/// One chronological slice of the elapsed-time trend.
class WorkloadElapsedBucket {
  const WorkloadElapsedBucket({
    required this.start,
    required this.count,
    required this.averageElapsed,
  });

  /// Inclusive start of the time slice this bucket covers.
  final DateTime start;

  /// Number of analyzed runs that landed in this slice.
  final int count;

  /// Mean elapsed time for the runs in this slice.
  final Duration averageElapsed;
}

/// Number of statements returned by [QueryWorkloadAnalysis.mostFrequent] and
/// [QueryWorkloadAnalysis.slowest].
const int _topQueryLimit = 10;

/// Analyzes recent [entries] into a pure, advisory workload summary.
///
/// Only the newest [maxEntries] entries are examined (after any entries later
/// than [now] are ignored). Entries are ordered by [QueryHistoryEntry.ranAt]
/// with the original list order used as a stable tie-breaker, so unordered
/// history is handled deterministically. Passing [now] discards entries whose
/// timestamp is after that instant; this keeps analysis reproducible when a
/// clock skew or future-dated row appears. [maxBuckets] caps the number of
/// chronological trend slices (values below one are treated as one).
///
/// Table detection only recognises names present in [schemaTables], matched
/// case-insensitively. Quoted identifiers keep their exact spelling for
/// grouping, while unquoted table lookup is case-insensitive. The function
/// never performs I/O and never writes to the entries or schema.
QueryWorkloadAnalysis analyzeQueryWorkload({
  required List<QueryHistoryEntry> entries,
  required Set<String> schemaTables,
  DateTime? now,
  int maxEntries = 500,
  int maxBuckets = 12,
}) {
  final warnings = <String>[];
  final lookup = _SchemaLookup(schemaTables);
  final effectiveMaxEntries = maxEntries < 0 ? 0 : maxEntries;

  var futureCount = 0;
  final timeFiltered = <_IndexedEntry>[];
  for (var index = 0; index < entries.length; index++) {
    final entry = entries[index];
    if (now != null && entry.ranAt.isAfter(now)) {
      futureCount++;
      continue;
    }
    timeFiltered.add(_IndexedEntry(index, entry));
  }
  timeFiltered.sort((left, right) {
    final byTime = left.entry.ranAt.compareTo(right.entry.ranAt);
    return byTime != 0
        ? byTime
        : left.originalIndex.compareTo(right.originalIndex);
  });

  final availableCount = timeFiltered.length;
  final wasTruncated = availableCount > effectiveMaxEntries;
  final included = wasTruncated
      ? timeFiltered.sublist(availableCount - effectiveMaxEntries)
      : timeFiltered;

  if (futureCount > 0) {
    warnings.add(
      '${_countLabel(futureCount)} timestamped after now '
      '${futureCount == 1 ? 'was' : 'were'} ignored.',
    );
  }
  if (wasTruncated) {
    warnings.add(
      'Query history was truncated to the last $effectiveMaxEntries of '
      '$availableCount entries before analysis.',
    );
  }
  if (included.isEmpty) {
    warnings.add(
      'No query history entries were available for workload analysis.',
    );
  }

  final groups = <String, _GroupBuilder>{};
  final completedTables = <String>{};
  final trendRuns = <_RunSample>[];
  var blankSqlCount = 0;

  for (final indexed in included) {
    final entry = indexed.entry;
    final tokens = _tokenize(entry.sql);
    final normalized = _renderNormalized(tokens);
    if (normalized.isEmpty) {
      blankSqlCount++;
      continue;
    }
    final structure = _analyzeStructure(tokens, lookup);
    if (entry.outcome == QueryHistoryOutcome.completed) {
      for (final table in structure.tables) {
        completedTables.add(table.toLowerCase());
      }
    }
    groups
        .putIfAbsent(normalized, () => _GroupBuilder(normalized))
        .add(entry, structure);
    trendRuns.add(_RunSample(entry.ranAt, entry.elapsed));
  }

  if (blankSqlCount > 0) {
    warnings.add(
      '${_countLabel(blankSqlCount)} with empty SQL '
      '${blankSqlCount == 1 ? 'was' : 'were'} skipped.',
    );
  }
  if (lookup.isEmpty) {
    warnings.add(
      'No schema tables were supplied; unused table detection and index '
      'hints are unavailable.',
    );
  } else if (completedTables.isEmpty) {
    warnings.add(
      'No completed queries were found; every supplied schema table is '
      'reported as unused.',
    );
  }

  final stats = <WorkloadQueryStat>[
    for (final group in groups.values) group.toStat(),
  ];
  final mostFrequent = <WorkloadQueryStat>[...stats]
    ..sort(_compareMostFrequent);
  final slowest = <WorkloadQueryStat>[...stats]..sort(_compareSlowest);
  final failing = <WorkloadQueryStat>[
    for (final stat in stats)
      if (stat.failureCount > 0) stat,
  ]..sort(_compareFailing);

  final unusedTables = <String>[];
  final seenTables = <String>{};
  for (final table in schemaTables) {
    final lower = table.toLowerCase();
    if (!seenTables.add(lower)) {
      continue;
    }
    if (!completedTables.contains(lower)) {
      unusedTables.add(table);
    }
  }
  unusedTables.sort(_compareNames);

  final hintBuilders = <String, _HintBuilder>{};
  for (final group in groups.values) {
    for (final equality in group.equalityColumns.values) {
      final key =
          '${equality.table.toLowerCase()}\u0000${equality.column.toLowerCase()}';
      final builder = hintBuilders.putIfAbsent(
        key,
        () => _HintBuilder(equality.table, equality.column),
      );
      builder.occurrences += group.runCount;
    }
  }
  final indexHints = <WorkloadIndexHint>[
    for (final builder in hintBuilders.values) builder.toHint(),
  ]..sort(_compareHints);
  if (indexHints.isNotEmpty) {
    warnings.add(
      'Index hints are advisory only; no indexes are created automatically.',
    );
  }

  final windowStart = included.isEmpty ? null : included.first.entry.ranAt;
  final windowEnd = included.isEmpty ? null : included.last.entry.ranAt;
  final elapsedTrend = windowStart == null || windowEnd == null
      ? const <WorkloadElapsedBucket>[]
      : _buildElapsedTrend(trendRuns, windowStart, windowEnd, maxBuckets);

  return QueryWorkloadAnalysis(
    analyzedCount: included.length,
    windowStart: windowStart,
    windowEnd: windowEnd,
    mostFrequent: mostFrequent.take(_topQueryLimit).toList(growable: false),
    slowest: slowest.take(_topQueryLimit).toList(growable: false),
    failing: List<WorkloadQueryStat>.unmodifiable(failing),
    unusedTables: List<String>.unmodifiable(unusedTables),
    indexHints: List<WorkloadIndexHint>.unmodifiable(indexHints),
    elapsedTrend: List<WorkloadElapsedBucket>.unmodifiable(elapsedTrend),
    warnings: List<String>.unmodifiable(warnings),
  );
}

/// Produces the grouping key used by [analyzeQueryWorkload].
///
/// The chosen normalization is deliberately conservative:
///
/// * whitespace runs collapse to a single space and comments are removed;
/// * known SQL keywords are uppercased, while identifier spelling is kept;
/// * trailing semicolons are dropped, so `SELECT 1;` groups with `SELECT 1`;
/// * string literals, numeric literals, parameters, and quoted identifiers are
///   preserved verbatim.
///
/// Because literals are preserved, `WHERE id = 1` and `WHERE id = 2` remain
/// separate groups. That avoids merging statements whose literal differences
/// can change meaning, at the cost of fewer cross-literal groupings. Quoted
/// identifiers are also preserved because SQL treats them as case-sensitive.
String normalizeWorkloadSql(String sql) {
  return _renderNormalized(_tokenize(sql));
}

enum _TokenKind {
  word,
  quotedIdentifier,
  stringLiteral,
  number,
  parameter,
  punctuation,
}

class _Token {
  const _Token(this.kind, this.text, {this.upper = '', this.value = ''});

  final _TokenKind kind;

  /// Exact source text, including quotes for quoted tokens.
  final String text;

  /// Uppercased form for word tokens; empty for other kinds.
  final String upper;

  /// Identifier content without quotes, or the source text for words.
  final String value;

  bool get isName =>
      kind == _TokenKind.word || kind == _TokenKind.quotedIdentifier;

  bool get isValue =>
      kind == _TokenKind.stringLiteral ||
      kind == _TokenKind.number ||
      kind == _TokenKind.parameter;
}

class _IndexedEntry {
  const _IndexedEntry(this.originalIndex, this.entry);

  final int originalIndex;
  final QueryHistoryEntry entry;
}

class _RunSample {
  const _RunSample(this.ranAt, this.elapsed);

  final DateTime ranAt;
  final Duration elapsed;
}

class _GroupBuilder {
  _GroupBuilder(this.normalizedSql)
    : sql = normalizedSql,
      lastRanAt = DateTime.fromMillisecondsSinceEpoch(0);

  String sql;
  final String normalizedSql;
  int runCount = 0;
  int successCount = 0;
  int failureCount = 0;
  Duration totalElapsed = Duration.zero;
  Duration maxElapsed = Duration.zero;
  DateTime lastRanAt;
  final Set<String> tables = <String>{};
  final Map<String, _EqualityColumn> equalityColumns =
      <String, _EqualityColumn>{};

  void add(QueryHistoryEntry entry, _SqlStructure structure) {
    // Entries arrive in chronological order, so the last assignment is the
    // most recent SQL text for this shape.
    sql = entry.sql;
    lastRanAt = entry.ranAt;
    runCount++;
    switch (entry.outcome) {
      case QueryHistoryOutcome.completed:
        successCount++;
      case QueryHistoryOutcome.failed:
        failureCount++;
      case QueryHistoryOutcome.cancelled:
        break;
    }
    totalElapsed += entry.elapsed;
    if (entry.elapsed > maxElapsed) {
      maxElapsed = entry.elapsed;
    }
    tables.addAll(structure.tables);
    for (final equality in structure.equalityColumns.values) {
      final key =
          '${equality.table.toLowerCase()}\u0000${equality.column.toLowerCase()}';
      equalityColumns.putIfAbsent(key, () => equality);
    }
  }

  WorkloadQueryStat toStat() {
    final average = runCount == 0
        ? Duration.zero
        : Duration(microseconds: totalElapsed.inMicroseconds ~/ runCount);
    final sortedTables = tables.toList()..sort(_compareNames);
    return WorkloadQueryStat(
      sql: sql,
      normalizedSql: normalizedSql,
      runCount: runCount,
      successCount: successCount,
      failureCount: failureCount,
      totalElapsed: totalElapsed,
      averageElapsed: average,
      maxElapsed: maxElapsed,
      lastRanAt: lastRanAt,
      tables: List<String>.unmodifiable(sortedTables),
    );
  }
}

class _SchemaLookup {
  _SchemaLookup(Set<String> tables)
    : _byLower = <String, String>{
        for (final table in tables) table.toLowerCase(): table,
      };

  final Map<String, String> _byLower;

  bool get isEmpty => _byLower.isEmpty;

  String? canonical(String name) => _byLower[name.toLowerCase()];
}

class _SqlStructure {
  final Set<String> tables = <String>{};
  final Map<String, String> aliasToTable = <String, String>{};
  final Map<String, _EqualityColumn> equalityColumns =
      <String, _EqualityColumn>{};
}

class _ColumnRef {
  const _ColumnRef({required this.qualifier, required this.column});

  final String? qualifier;
  final String column;
}

class _EqualityColumn {
  const _EqualityColumn(this.table, this.column);

  final String table;
  final String column;
}

class _HintBuilder {
  _HintBuilder(this.table, this.column);

  final String table;
  final String column;
  int occurrences = 0;

  WorkloadIndexHint toHint() {
    return WorkloadIndexHint(
      table: table,
      columns: List<String>.unmodifiable(<String>[column]),
      reason:
          'Equality predicate on $table.$column appeared in '
          '${_countLabel(occurrences)}; review whether an index would help '
          '(advisory only).',
      occurrences: occurrences,
    );
  }
}

String _countLabel(int count) => count == 1 ? '1 entry' : '$count entries';

int _compareNames(String left, String right) {
  final byLower = left.toLowerCase().compareTo(right.toLowerCase());
  return byLower != 0 ? byLower : left.compareTo(right);
}

int _compareMostFrequent(WorkloadQueryStat left, WorkloadQueryStat right) {
  final byRuns = right.runCount.compareTo(left.runCount);
  if (byRuns != 0) {
    return byRuns;
  }
  final byAverage = right.averageElapsed.compareTo(left.averageElapsed);
  if (byAverage != 0) {
    return byAverage;
  }
  return left.normalizedSql.compareTo(right.normalizedSql);
}

int _compareSlowest(WorkloadQueryStat left, WorkloadQueryStat right) {
  final byAverage = right.averageElapsed.compareTo(left.averageElapsed);
  if (byAverage != 0) {
    return byAverage;
  }
  final byRuns = right.runCount.compareTo(left.runCount);
  if (byRuns != 0) {
    return byRuns;
  }
  return left.normalizedSql.compareTo(right.normalizedSql);
}

int _compareFailing(WorkloadQueryStat left, WorkloadQueryStat right) {
  final byFailures = right.failureCount.compareTo(left.failureCount);
  if (byFailures != 0) {
    return byFailures;
  }
  final byMax = right.maxElapsed.compareTo(left.maxElapsed);
  if (byMax != 0) {
    return byMax;
  }
  return left.normalizedSql.compareTo(right.normalizedSql);
}

int _compareHints(WorkloadIndexHint left, WorkloadIndexHint right) {
  final byOccurrences = right.occurrences.compareTo(left.occurrences);
  if (byOccurrences != 0) {
    return byOccurrences;
  }
  final byTable = _compareNames(left.table, right.table);
  if (byTable != 0) {
    return byTable;
  }
  return _compareNames(left.columns.join(','), right.columns.join(','));
}

List<WorkloadElapsedBucket> _buildElapsedTrend(
  List<_RunSample> runs,
  DateTime start,
  DateTime end,
  int maxBuckets,
) {
  if (runs.isEmpty) {
    return const <WorkloadElapsedBucket>[];
  }
  final effectiveMaxBuckets = maxBuckets < 1 ? 1 : maxBuckets;
  final sliceCount = runs.length < effectiveMaxBuckets
      ? runs.length
      : effectiveMaxBuckets;
  final spanMicros = end.difference(start).inMicroseconds;
  if (spanMicros <= 0) {
    var total = Duration.zero;
    for (final run in runs) {
      total += run.elapsed;
    }
    return <WorkloadElapsedBucket>[
      WorkloadElapsedBucket(
        start: start,
        count: runs.length,
        averageElapsed: Duration(
          microseconds: total.inMicroseconds ~/ runs.length,
        ),
      ),
    ];
  }

  final totals = List<Duration>.filled(sliceCount, Duration.zero);
  final counts = List<int>.filled(sliceCount, 0);
  for (final run in runs) {
    var offset = run.ranAt.difference(start).inMicroseconds;
    if (offset < 0) {
      offset = 0;
    } else if (offset > spanMicros) {
      offset = spanMicros;
    }
    var sliceIndex = (offset * sliceCount) ~/ spanMicros;
    if (sliceIndex >= sliceCount) {
      sliceIndex = sliceCount - 1;
    }
    totals[sliceIndex] += run.elapsed;
    counts[sliceIndex]++;
  }

  final buckets = <WorkloadElapsedBucket>[];
  for (var index = 0; index < sliceCount; index++) {
    if (counts[index] == 0) {
      continue;
    }
    buckets.add(
      WorkloadElapsedBucket(
        start: start.add(
          Duration(microseconds: (spanMicros * index) ~/ sliceCount),
        ),
        count: counts[index],
        averageElapsed: Duration(
          microseconds: totals[index].inMicroseconds ~/ counts[index],
        ),
      ),
    );
  }
  return buckets;
}

// ---------------------------------------------------------------------------
// SQL tokenizer and structural scan
// ---------------------------------------------------------------------------

List<_Token> _tokenize(String sql) {
  final tokens = <_Token>[];
  var index = 0;
  while (index < sql.length) {
    final current = sql[index];

    if (_isWhitespace(current)) {
      index++;
      continue;
    }
    if (sql.startsWith('--', index)) {
      index += 2;
      while (index < sql.length) {
        final char = sql[index];
        if (char == '\n' || char == '\r') {
          break;
        }
        index++;
      }
      continue;
    }
    if (sql.startsWith('/*', index)) {
      final end = sql.indexOf('*/', index + 2);
      index = end == -1 ? sql.length : end + 2;
      continue;
    }
    if (current == "'") {
      final read = _consumeQuoted(sql, index, "'");
      tokens.add(_Token(_TokenKind.stringLiteral, read.text));
      index = read.nextIndex;
      continue;
    }
    if (current == '"') {
      final read = _consumeQuoted(sql, index, '"');
      tokens.add(
        _Token(
          _TokenKind.quotedIdentifier,
          read.text,
          upper: read.value.toUpperCase(),
          value: read.value,
        ),
      );
      index = read.nextIndex;
      continue;
    }
    if (current == '`') {
      final read = _consumeQuoted(sql, index, '`');
      tokens.add(
        _Token(
          _TokenKind.quotedIdentifier,
          read.text,
          upper: read.value.toUpperCase(),
          value: read.value,
        ),
      );
      index = read.nextIndex;
      continue;
    }
    if (current == '[') {
      final start = index;
      index++;
      final content = StringBuffer();
      while (index < sql.length) {
        if (sql[index] == ']') {
          if (index + 1 < sql.length && sql[index + 1] == ']') {
            content.write(']');
            index += 2;
            continue;
          }
          index++;
          break;
        }
        content.write(sql[index]);
        index++;
      }
      tokens.add(
        _Token(
          _TokenKind.quotedIdentifier,
          sql.substring(start, index),
          upper: content.toString().toUpperCase(),
          value: content.toString(),
        ),
      );
      continue;
    }
    if (_isDigit(current) ||
        (current == '.' &&
            index + 1 < sql.length &&
            _isDigit(sql[index + 1]))) {
      final start = index;
      index = _consumeNumber(sql, index);
      tokens.add(_Token(_TokenKind.number, sql.substring(start, index)));
      continue;
    }
    if (_isWordStart(current)) {
      final start = index;
      while (index < sql.length && _isWordPart(sql[index])) {
        index++;
      }
      final text = sql.substring(start, index);
      tokens.add(
        _Token(_TokenKind.word, text, upper: text.toUpperCase(), value: text),
      );
      continue;
    }

    final threeChar = index + 3 <= sql.length
        ? sql.substring(index, index + 3)
        : '';
    if (threeChar == '->>' || threeChar == '#>>') {
      tokens.add(_Token(_TokenKind.punctuation, threeChar));
      index += 3;
      continue;
    }
    final twoChar = index + 2 <= sql.length
        ? sql.substring(index, index + 2)
        : '';
    if (_twoCharOperators.contains(twoChar)) {
      tokens.add(_Token(_TokenKind.punctuation, twoChar));
      index += 2;
      continue;
    }

    if (current == '?' || current == ':' || current == '@' || current == r'$') {
      final read = _consumeParameter(sql, index);
      if (read != null) {
        tokens.add(_Token(_TokenKind.parameter, read.text));
        index = read.nextIndex;
        continue;
      }
    }

    tokens.add(_Token(_TokenKind.punctuation, current));
    index++;
  }
  return tokens;
}

const Set<String> _twoCharOperators = <String>{
  '<=',
  '>=',
  '<>',
  '!=',
  '==',
  '||',
  '::',
  '->',
  '=>',
  ':=',
};

class _QuotedRead {
  const _QuotedRead(this.text, this.value, this.nextIndex);

  final String text;
  final String value;
  final int nextIndex;
}

_QuotedRead _consumeQuoted(String sql, int start, String quote) {
  final content = StringBuffer();
  var index = start + 1;
  while (index < sql.length) {
    if (sql[index] == quote) {
      if (index + 1 < sql.length && sql[index + 1] == quote) {
        content.write(quote);
        index += 2;
        continue;
      }
      index++;
      break;
    }
    content.write(sql[index]);
    index++;
  }
  return _QuotedRead(sql.substring(start, index), content.toString(), index);
}

class _ParameterRead {
  const _ParameterRead(this.text, this.nextIndex);

  final String text;
  final int nextIndex;
}

_ParameterRead? _consumeParameter(String sql, int start) {
  final current = sql[start];
  if (current == '?') {
    var index = start + 1;
    while (index < sql.length && _isDigit(sql[index])) {
      index++;
    }
    return _ParameterRead(sql.substring(start, index), index);
  }
  if (current == ':') {
    if (start + 1 < sql.length && sql[start + 1] == ':') {
      return null;
    }
    if (start + 1 >= sql.length || !_isWordStart(sql[start + 1])) {
      return null;
    }
    var index = start + 1;
    while (index < sql.length && _isWordPart(sql[index])) {
      index++;
    }
    return _ParameterRead(sql.substring(start, index), index);
  }
  if (start + 1 >= sql.length || !_isWordStart(sql[start + 1])) {
    return null;
  }
  var index = start + 1;
  while (index < sql.length && _isWordPart(sql[index])) {
    index++;
  }
  return _ParameterRead(sql.substring(start, index), index);
}

int _consumeNumber(String sql, int start) {
  var index = start;
  if (sql[index] == '0' &&
      index + 1 < sql.length &&
      (sql[index + 1] == 'x' || sql[index + 1] == 'X')) {
    index += 2;
    while (index < sql.length && _isHexDigit(sql[index])) {
      index++;
    }
    return index;
  }
  while (index < sql.length && (_isDigit(sql[index]) || sql[index] == '.')) {
    index++;
  }
  if (index < sql.length && (sql[index] == 'e' || sql[index] == 'E')) {
    var exponent = index + 1;
    if (exponent < sql.length &&
        (sql[exponent] == '+' || sql[exponent] == '-')) {
      exponent++;
    }
    if (exponent < sql.length && _isDigit(sql[exponent])) {
      index = exponent;
      while (index < sql.length && _isDigit(sql[index])) {
        index++;
      }
    }
  }
  return index;
}

bool _isWhitespace(String char) {
  return char == ' ' ||
      char == '\t' ||
      char == '\n' ||
      char == '\r' ||
      char == '\f' ||
      char == '\v';
}

bool _isDigit(String char) {
  final code = char.codeUnitAt(0);
  return code >= 48 && code <= 57;
}

bool _isHexDigit(String char) {
  final code = char.codeUnitAt(0);
  return (code >= 48 && code <= 57) ||
      (code >= 65 && code <= 70) ||
      (code >= 97 && code <= 102);
}

bool _isWordStart(String char) {
  final code = char.codeUnitAt(0);
  return (code >= 65 && code <= 90) ||
      (code >= 97 && code <= 122) ||
      code == 95;
}

bool _isWordPart(String char) {
  return _isWordStart(char) || _isDigit(char) || char == r'$';
}

String _renderNormalized(List<_Token> tokens) {
  var end = tokens.length;
  while (end > 0 && tokens[end - 1].text == ';') {
    end--;
  }
  final buffer = StringBuffer();
  _Token? previous;
  for (var index = 0; index < end; index++) {
    final token = tokens[index];
    if (previous != null && _needsSpace(previous, token)) {
      buffer.write(' ');
    }
    buffer.write(
      token.kind == _TokenKind.word && _isKeyword(token.upper)
          ? token.upper
          : token.text,
    );
    previous = token;
  }
  return buffer.toString().trim();
}

bool _needsSpace(_Token previous, _Token current) {
  if (current.kind == _TokenKind.punctuation) {
    final text = current.text;
    if (text == ',' || text == ')' || text == ';' || text == '.') {
      return false;
    }
    if (text == '(') {
      if (previous.kind == _TokenKind.word && !_isKeyword(previous.upper)) {
        return false;
      }
      if (previous.kind == _TokenKind.quotedIdentifier) {
        return false;
      }
      if (previous.text == ')') {
        return false;
      }
      return true;
    }
  }
  if (previous.kind == _TokenKind.punctuation) {
    final text = previous.text;
    if (text == '(' || text == '.') {
      return false;
    }
    if (text == ';') {
      return true;
    }
  }
  return true;
}

bool _isKeyword(String upper) => decentDbSqlKeywords.contains(upper);

_SqlStructure _analyzeStructure(List<_Token> tokens, _SchemaLookup lookup) {
  final structure = _SqlStructure();
  var index = 0;
  while (index < tokens.length) {
    final token = tokens[index];
    if (token.kind == _TokenKind.word) {
      final upper = token.upper;
      if (upper == 'FROM' ||
          upper == 'JOIN' ||
          upper == 'UPDATE' ||
          upper == 'INTO') {
        index = _readTableList(
          tokens,
          index + 1,
          lookup,
          structure,
          commaSeparated: upper == 'FROM',
        );
        continue;
      }
    }
    index++;
  }
  _collectEqualityColumns(tokens, lookup, structure);
  return structure;
}

int _readTableList(
  List<_Token> tokens,
  int start,
  _SchemaLookup lookup,
  _SqlStructure structure, {
  required bool commaSeparated,
}) {
  var index = start;
  while (index < tokens.length) {
    if (tokens[index].text == '(') {
      return index;
    }
    if (tokens[index].kind == _TokenKind.word &&
        tokens[index].upper == 'ONLY') {
      index++;
      continue;
    }
    final read = _readObjectName(tokens, index);
    if (read == null) {
      return index;
    }
    final canonical = lookup.canonical(read.name);
    if (canonical != null) {
      structure.tables.add(canonical);
      structure.aliasToTable[canonical.toLowerCase()] = canonical;
      structure.aliasToTable[read.name.toLowerCase()] = canonical;
    }
    index = read.nextIndex;

    var aliasIndex = index;
    if (aliasIndex < tokens.length &&
        tokens[aliasIndex].kind == _TokenKind.word &&
        tokens[aliasIndex].upper == 'AS') {
      aliasIndex++;
    }
    if (aliasIndex < tokens.length &&
        tokens[aliasIndex].isName &&
        !_isAliasStop(tokens[aliasIndex])) {
      if (canonical != null) {
        structure.aliasToTable[tokens[aliasIndex].value.toLowerCase()] =
            canonical;
      }
      index = aliasIndex + 1;
    }

    if (!commaSeparated) {
      return index;
    }
    if (index < tokens.length && tokens[index].text == ',') {
      index++;
      continue;
    }
    return index;
  }
  return index;
}

class _ObjectNameRead {
  const _ObjectNameRead(this.name, this.nextIndex);

  final String name;
  final int nextIndex;
}

_ObjectNameRead? _readObjectName(List<_Token> tokens, int start) {
  if (start >= tokens.length || !tokens[start].isName) {
    return null;
  }
  var name = tokens[start].value;
  var nextIndex = start + 1;
  if (nextIndex + 1 < tokens.length &&
      tokens[nextIndex].text == '.' &&
      tokens[nextIndex + 1].isName) {
    name = tokens[nextIndex + 1].value;
    nextIndex += 2;
  }
  return _ObjectNameRead(name, nextIndex);
}

bool _isAliasStop(_Token token) {
  if (token.kind == _TokenKind.quotedIdentifier) {
    return false;
  }
  return _aliasStopKeywords.contains(token.upper);
}

const Set<String> _aliasStopKeywords = <String>{
  'WHERE',
  'GROUP',
  'ORDER',
  'HAVING',
  'LIMIT',
  'OFFSET',
  'JOIN',
  'INNER',
  'LEFT',
  'RIGHT',
  'FULL',
  'CROSS',
  'NATURAL',
  'ON',
  'USING',
  'SET',
  'VALUES',
  'RETURNING',
  'UNION',
  'EXCEPT',
  'INTERSECT',
  'WINDOW',
  'WHEN',
  'THEN',
  'ELSE',
  'END',
};

const Set<String> _valueKeywords = <String>{
  'NULL',
  'TRUE',
  'FALSE',
  'CURRENT_DATE',
  'CURRENT_TIME',
  'CURRENT_TIMESTAMP',
  'DEFAULT',
};

void _collectEqualityColumns(
  List<_Token> tokens,
  _SchemaLookup lookup,
  _SqlStructure structure,
) {
  // Only WHERE and JOIN ... ON predicates describe indexable equality
  // filters. Tracking the nearest clause keyword (per parenthesis depth)
  // keeps UPDATE ... SET assignments, SELECT expressions, HAVING aggregates,
  // and ON CONFLICT actions from producing misleading hints.
  final contextStack = <String>[];
  var context = '';
  var sawJoin = false;
  for (var index = 0; index < tokens.length; index++) {
    final token = tokens[index];
    if (token.kind == _TokenKind.punctuation && token.text == '(') {
      contextStack.add(context);
      continue;
    }
    if (token.kind == _TokenKind.punctuation && token.text == ')') {
      if (contextStack.isNotEmpty) {
        context = contextStack.removeLast();
      }
      continue;
    }
    if (token.kind == _TokenKind.word) {
      switch (token.upper) {
        case 'JOIN':
          sawJoin = true;
          context = 'FROM';
        case 'WHERE':
        case 'HAVING':
        case 'SET':
        case 'FROM':
        case 'SELECT':
        case 'VALUES':
        case 'GROUP':
        case 'ORDER':
        case 'LIMIT':
        case 'OFFSET':
        case 'RETURNING':
        case 'UNION':
        case 'EXCEPT':
        case 'INTERSECT':
          context = token.upper;
        case 'ON':
          final next = index + 1 < tokens.length ? tokens[index + 1] : null;
          final nextUpper = next != null && next.kind == _TokenKind.word
              ? next.upper
              : '';
          final isJoinOn =
              sawJoin &&
              nextUpper != 'CONFLICT' &&
              nextUpper != 'DELETE' &&
              nextUpper != 'UPDATE';
          context = isJoinOn ? 'ON' : '';
      }
      continue;
    }
    if (token.kind != _TokenKind.punctuation || token.text != '=') {
      continue;
    }
    if (context != 'WHERE' && context != 'ON') {
      continue;
    }
    final left = _readColumnRefBackward(tokens, index - 1);
    final right = _readColumnRefForward(tokens, index + 1);
    if (left != null && right != null) {
      _addEqualityColumn(structure, lookup, left);
      _addEqualityColumn(structure, lookup, right);
      continue;
    }
    if (left != null && _isValueOperandStart(tokens, index + 1)) {
      _addEqualityColumn(structure, lookup, left);
      continue;
    }
    if (right != null && _isValueOperandEnd(tokens, index - 1)) {
      _addEqualityColumn(structure, lookup, right);
    }
  }
}

_ColumnRef? _readColumnRefForward(List<_Token> tokens, int start) {
  if (start >= tokens.length) {
    return null;
  }
  final first = tokens[start];
  if (!_isColumnNameToken(first)) {
    return null;
  }
  if (start + 1 < tokens.length && tokens[start + 1].text == '(') {
    return null;
  }
  if (start + 4 < tokens.length &&
      tokens[start + 1].text == '.' &&
      tokens[start + 3].text == '.' &&
      _isColumnNameToken(tokens[start + 2]) &&
      _isColumnNameToken(tokens[start + 4])) {
    return _ColumnRef(
      qualifier: tokens[start + 2].value,
      column: tokens[start + 4].value,
    );
  }
  if (start + 2 < tokens.length &&
      tokens[start + 1].text == '.' &&
      _isColumnNameToken(tokens[start + 2])) {
    return _ColumnRef(qualifier: first.value, column: tokens[start + 2].value);
  }
  return _ColumnRef(qualifier: null, column: first.value);
}

_ColumnRef? _readColumnRefBackward(List<_Token> tokens, int end) {
  if (end < 0) {
    return null;
  }
  final last = tokens[end];
  if (!_isColumnNameToken(last)) {
    return null;
  }
  if (end >= 2 &&
      tokens[end - 1].text == '.' &&
      _isColumnNameToken(tokens[end - 2])) {
    return _ColumnRef(qualifier: tokens[end - 2].value, column: last.value);
  }
  return _ColumnRef(qualifier: null, column: last.value);
}

bool _isColumnNameToken(_Token token) {
  if (token.kind == _TokenKind.quotedIdentifier) {
    return true;
  }
  if (token.kind != _TokenKind.word) {
    return false;
  }
  return !_valueKeywords.contains(token.upper);
}

bool _isValueOperandStart(List<_Token> tokens, int start) {
  if (start >= tokens.length) {
    return false;
  }
  final token = tokens[start];
  if (token.isValue) {
    return true;
  }
  if (token.kind == _TokenKind.punctuation &&
      (token.text == '-' || token.text == '+') &&
      start + 1 < tokens.length &&
      tokens[start + 1].kind == _TokenKind.number) {
    return true;
  }
  if (token.kind == _TokenKind.word) {
    if (_valueKeywords.contains(token.upper)) {
      return true;
    }
    if (start + 1 < tokens.length && tokens[start + 1].text == '(') {
      return true;
    }
  }
  return false;
}

bool _isValueOperandEnd(List<_Token> tokens, int end) {
  if (end < 0) {
    return false;
  }
  final token = tokens[end];
  if (token.isValue) {
    return true;
  }
  if (token.kind == _TokenKind.punctuation && token.text == ')') {
    return true;
  }
  if (token.kind == _TokenKind.word && _valueKeywords.contains(token.upper)) {
    return true;
  }
  return false;
}

void _addEqualityColumn(
  _SqlStructure structure,
  _SchemaLookup lookup,
  _ColumnRef ref,
) {
  String? table;
  final qualifier = ref.qualifier;
  if (qualifier != null) {
    table =
        structure.aliasToTable[qualifier.toLowerCase()] ??
        lookup.canonical(qualifier);
  } else if (structure.tables.length == 1) {
    table = structure.tables.first;
  }
  if (table == null || ref.column.isEmpty) {
    return;
  }
  final key = '${table.toLowerCase()}\u0000${ref.column.toLowerCase()}';
  structure.equalityColumns.putIfAbsent(
    key,
    () => _EqualityColumn(table!, ref.column),
  );
}
