/// Advisory SQL linting and static analysis for the query editor.
///
/// The linter is intentionally dependency-free and single-pass: it tokenizes
/// the buffer once, splits the token stream into top-level statements, and then
/// runs a small set of stable, advisory rules over each statement. It never
/// throws on malformed SQL and never executes or mutates anything.
///
/// Offsets on [SqlLintIssue] are UTF-16 code-unit offsets into the exact string
/// that was passed to [lintSql], so they can be fed straight into Flutter's
/// `TextSelection`, `TextSpan`, or editor gutter APIs.
library;

/// How much attention a [SqlLintIssue] deserves.
enum SqlLintSeverity {
  /// An advisory finding; the editor may render it as a hint or squiggle.
  info,

  /// A likely destructive or otherwise risky statement; the editor may render
  /// it more prominently.
  warning,
}

/// Stable rule identifiers emitted by [lintSql].
///
/// These strings are part of the public contract: tests, settings, and UI
/// suppression lists may key off them. Do not rename an existing id; add a new
/// one instead.
abstract final class SqlLintRuleIds {
  /// `UPDATE` or `DELETE` without a top-level `WHERE`.
  static const String missingWhere = 'missing-where';

  /// `SELECT *` or `t.*` in a select list (excluding `COUNT(*)`).
  static const String selectStar = 'select-star';

  /// `SELECT` from a table with no `WHERE`, `JOIN`, or `LIMIT`.
  static const String selectWithoutWhere = 'select-without-where';

  /// Quoted numeric/date literal compared with an unquoted operand.
  static const String implicitCoercion = 'implicit-coercion';

  /// Join equality where a side has no known index.
  static const String unindexedJoin = 'unindexed-join';

  /// All rule ids, in release order.
  static const List<String> all = <String>[
    missingWhere,
    selectStar,
    selectWithoutWhere,
    implicitCoercion,
    unindexedJoin,
  ];
}

/// A single advisory finding produced by [lintSql].
class SqlLintIssue {
  const SqlLintIssue({
    required this.ruleId,
    required this.message,
    required this.severity,
    required this.offset,
    required this.length,
    this.suggestion,
  });

  /// One of [SqlLintRuleIds].
  final String ruleId;

  /// Human-readable explanation shown in the UI.
  final String message;

  /// Severity used for styling and for [SqlLintResult.hasWarnings].
  final SqlLintSeverity severity;

  /// UTF-16 code-unit offset into the linted SQL string.
  final int offset;

  /// Length of the highlighted span in UTF-16 code units.
  final int length;

  /// Optional remediation hint.
  final String? suggestion;

  /// Exclusive end offset of the highlighted span.
  int get endOffset => offset + length;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'ruleId': ruleId,
      'message': message,
      'severity': severity.name,
      'offset': offset,
      'length': length,
      if (suggestion != null) 'suggestion': suggestion,
    };
  }

  factory SqlLintIssue.fromJson(Map<String, Object?> json) {
    final severityName = json['severity'] as String?;
    return SqlLintIssue(
      ruleId: json['ruleId'] as String? ?? '',
      message: json['message'] as String? ?? '',
      severity: SqlLintSeverity.values.firstWhere(
        (value) => value.name == severityName,
        orElse: () => SqlLintSeverity.info,
      ),
      offset: (json['offset'] as num?)?.toInt() ?? 0,
      length: (json['length'] as num?)?.toInt() ?? 0,
      suggestion: json['suggestion'] as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is SqlLintIssue &&
        other.ruleId == ruleId &&
        other.message == message &&
        other.severity == severity &&
        other.offset == offset &&
        other.length == length &&
        other.suggestion == suggestion;
  }

  @override
  int get hashCode {
    return Object.hash(ruleId, message, severity, offset, length, suggestion);
  }

  @override
  String toString() {
    return 'SqlLintIssue($ruleId, ${severity.name}, $offset:$length) '
        '$message';
  }
}

/// The full result of linting a SQL buffer.
class SqlLintResult {
  const SqlLintResult({required this.issues});

  /// An empty result, useful as a const default.
  static const SqlLintResult empty = SqlLintResult(issues: <SqlLintIssue>[]);

  /// Findings ordered by offset, then rule id, then span length.
  final List<SqlLintIssue> issues;

  bool get hasIssues => issues.isNotEmpty;

  /// True when at least one issue is a [SqlLintSeverity.warning].
  bool get hasWarnings {
    return issues.any((issue) => issue.severity == SqlLintSeverity.warning);
  }

  /// All issues for one [ruleId], in result order.
  List<SqlLintIssue> issuesForRule(String ruleId) {
    return issues.where((issue) => issue.ruleId == ruleId).toList();
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'issues': <Map<String, Object?>>[
        for (final issue in issues) issue.toJson(),
      ],
    };
  }

  factory SqlLintResult.fromJson(Map<String, Object?> json) {
    final rawIssues = json['issues'];
    return SqlLintResult(
      issues: <SqlLintIssue>[
        if (rawIssues is List)
          for (final entry in rawIssues)
            if (entry is Map)
              SqlLintIssue.fromJson(
                entry.map((key, value) => MapEntry('$key', value)),
              ),
      ],
    );
  }
}

/// Optional schema knowledge that enables context-aware rules.
///
/// All values are matched case-insensitively.
class SqlLintContext {
  const SqlLintContext({this.indexedColumns, this.knownTables});

  /// Indexed columns as `table.column` strings (for example `users.id`).
  ///
  /// When null, [SqlLintRuleIds.unindexedJoin] is disabled; it cannot make a
  /// claim about indexes it does not know about. When non-null, a join equality
  /// is reported only if at least one side is missing from this set.
  final Set<String>? indexedColumns;

  /// Tables known to exist in the active database.
  ///
  /// When non-null, a join whose table cannot be found here is treated as
  /// unknown and is not reported. It is also available for future unused-table
  /// or unknown-table rules.
  final Set<String>? knownTables;
}

/// Lints [sql] and returns advisory issues with offsets into [sql].
///
/// The function is safe to call on every keystroke: tokenization is a single
/// pass, statement analysis is linear in the token count for typical queries,
/// and malformed or partial SQL never throws.
SqlLintResult lintSql(
  String sql, {
  SqlLintContext context = const SqlLintContext(),
}) {
  if (sql.trim().isEmpty) {
    return SqlLintResult.empty;
  }

  final tokens = _SqlTokenizer(sql).tokenize();
  final issues = <SqlLintIssue>[];
  for (final statement in _splitStatements(tokens)) {
    if (statement.isEmpty) {
      continue;
    }
    try {
      _lintStatement(statement, context, issues);
    } catch (_) {
      // Linting is advisory and runs on every keystroke. A malformed or
      // partially typed statement must never escape as an exception.
      continue;
    }
  }

  issues.sort(_compareIssues);
  return SqlLintResult(issues: _dedupeIssues(issues));
}

int _compareIssues(SqlLintIssue a, SqlLintIssue b) {
  final byOffset = a.offset.compareTo(b.offset);
  if (byOffset != 0) {
    return byOffset;
  }
  final byRule = a.ruleId.compareTo(b.ruleId);
  if (byRule != 0) {
    return byRule;
  }
  return a.length.compareTo(b.length);
}

List<SqlLintIssue> _dedupeIssues(List<SqlLintIssue> issues) {
  final seen = <String>{};
  final result = <SqlLintIssue>[];
  for (final issue in issues) {
    final key = '${issue.ruleId}@${issue.offset}:${issue.length}';
    if (seen.add(key)) {
      result.add(issue);
    }
  }
  return result;
}

void _lintStatement(
  List<_Token> tokens,
  SqlLintContext context,
  List<SqlLintIssue> issues,
) {
  final depths = _computeDepths(tokens);
  final cteNames = _cteNames(tokens);
  _checkMissingWhere(tokens, depths, issues);
  _checkSelectStar(tokens, depths, issues);
  _checkSelectWithoutWhere(tokens, depths, cteNames, issues);
  _checkImplicitCoercion(tokens, depths, issues);
  _checkUnindexedJoins(tokens, depths, context, issues);
}

// ---------------------------------------------------------------------------
// Rule: missing-where
// ---------------------------------------------------------------------------

void _checkMissingWhere(
  List<_Token> tokens,
  List<int> depths,
  List<SqlLintIssue> issues,
) {
  final mainIndex = _mainStatementIndex(tokens);
  if (mainIndex >= tokens.length) {
    return;
  }
  final main = tokens[mainIndex];
  final isUpdate = _isKeyword(main, 'UPDATE');
  final isDelete = _isKeyword(main, 'DELETE');
  if (!isUpdate && !isDelete) {
    return;
  }

  final depth = depths[mainIndex];
  for (var i = mainIndex + 1; i < tokens.length; i++) {
    if (depths[i] == depth && _isKeyword(tokens[i], 'WHERE')) {
      return;
    }
  }

  issues.add(
    SqlLintIssue(
      ruleId: SqlLintRuleIds.missingWhere,
      message: isUpdate
          ? 'UPDATE without a top-level WHERE clause affects every row.'
          : 'DELETE without a top-level WHERE clause removes every row.',
      severity: SqlLintSeverity.warning,
      offset: main.start,
      length: main.end - main.start,
      suggestion:
          'Add a WHERE clause to scope the rows, or use TRUNCATE if you '
          'intend to clear the table.',
    ),
  );
}

// ---------------------------------------------------------------------------
// Rule: select-star
// ---------------------------------------------------------------------------

void _checkSelectStar(
  List<_Token> tokens,
  List<int> depths,
  List<SqlLintIssue> issues,
) {
  for (var i = 0; i < tokens.length; i++) {
    if (!_isKeyword(tokens[i], 'SELECT')) {
      continue;
    }
    final depth = depths[i];
    var k = i + 1;
    if (_isKeywordAt(tokens, k, 'DISTINCT')) {
      k++;
      if (_isKeywordAt(tokens, k, 'ON') && _isPunctAt(tokens, k + 1, '(')) {
        k = _matchingParenEnd(tokens, k + 1) + 1;
      }
    }
    if (_isKeywordAt(tokens, k, 'ALL')) {
      k++;
    }

    var expectItem = true;
    while (k < tokens.length) {
      if (depths[k] < depth) {
        break;
      }
      if (depths[k] > depth) {
        k++;
        continue;
      }
      final token = tokens[k];
      if (_isPunct(token, ';')) {
        break;
      }
      if (_isKeyword(token, 'FROM') ||
          _isKeyword(token, 'UNION') ||
          _isKeyword(token, 'EXCEPT') ||
          _isKeyword(token, 'INTERSECT')) {
        break;
      }
      if (_isPunct(token, ',')) {
        expectItem = true;
        k++;
        continue;
      }
      if (_isPunct(token, '*')) {
        final previous = k > i + 1 ? tokens[k - 1] : null;
        final qualifiedStar = previous != null && _isPunct(previous, '.');
        if (expectItem || qualifiedStar) {
          issues.add(
            SqlLintIssue(
              ruleId: SqlLintRuleIds.selectStar,
              message:
                  'SELECT * returns every column; list only the columns you '
                  'need.',
              severity: SqlLintSeverity.info,
              offset: token.start,
              length: token.end - token.start,
              suggestion: 'Replace * with an explicit column list.',
            ),
          );
          expectItem = false;
        }
        k++;
        continue;
      }
      expectItem = false;
      k++;
    }
  }
}

// ---------------------------------------------------------------------------
// Rule: select-without-where
// ---------------------------------------------------------------------------

void _checkSelectWithoutWhere(
  List<_Token> tokens,
  List<int> depths,
  Set<String> cteNames,
  List<SqlLintIssue> issues,
) {
  for (var i = 0; i < tokens.length; i++) {
    if (!_isKeyword(tokens[i], 'SELECT')) {
      continue;
    }
    final depth = depths[i];

    var fromIndex = -1;
    for (var k = i + 1; k < tokens.length; k++) {
      if (depths[k] < depth) {
        break;
      }
      if (depths[k] > depth) {
        continue;
      }
      final token = tokens[k];
      if (_isPunct(token, ';')) {
        break;
      }
      if (_isKeyword(token, 'FROM')) {
        fromIndex = k;
        break;
      }
      if (_isKeyword(token, 'UNION') ||
          _isKeyword(token, 'EXCEPT') ||
          _isKeyword(token, 'INTERSECT')) {
        break;
      }
    }
    if (fromIndex < 0) {
      continue;
    }

    final sourceIndex = fromIndex + 1;
    if (sourceIndex >= tokens.length || depths[sourceIndex] != depth) {
      continue;
    }
    if (_isPunct(tokens[sourceIndex], '(')) {
      // Derived table; its own SELECT is analyzed separately.
      continue;
    }
    if (!_isTableNameToken(tokens[sourceIndex])) {
      continue;
    }
    final tableIndex = _lastNameInChain(tokens, depths, sourceIndex, depth);
    final source = tokens[tableIndex];
    if (_isPunctAt(tokens, tableIndex + 1, '(')) {
      // Table-valued function such as generate_series(...), not a scan.
      continue;
    }
    if (cteNames.contains(source.text.toLowerCase())) {
      // A CTE reference is not a base-table scan.
      continue;
    }

    var filtered = false;
    for (var k = sourceIndex; k < tokens.length; k++) {
      if (depths[k] < depth) {
        break;
      }
      if (depths[k] > depth) {
        continue;
      }
      final token = tokens[k];
      if (_isPunct(token, ';')) {
        break;
      }
      if (_isKeyword(token, 'WHERE') ||
          _isKeyword(token, 'JOIN') ||
          _isKeyword(token, 'LIMIT')) {
        filtered = true;
        break;
      }
      if (_isKeyword(token, 'UNION') ||
          _isKeyword(token, 'EXCEPT') ||
          _isKeyword(token, 'INTERSECT')) {
        break;
      }
    }
    if (filtered) {
      continue;
    }

    issues.add(
      SqlLintIssue(
        ruleId: SqlLintRuleIds.selectWithoutWhere,
        message:
            'SELECT from "${source.text}" has no WHERE, JOIN, or LIMIT and '
            'may scan every row.',
        severity: SqlLintSeverity.info,
        offset: source.start,
        length: source.end - source.start,
        suggestion: 'Add a WHERE clause or LIMIT to bound the scan.',
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Rule: implicit-coercion
// ---------------------------------------------------------------------------

final RegExp _numericLiteralPattern = RegExp(
  r'^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$',
);
final RegExp _dateLiteralPattern = RegExp(
  r'^\d{4}[-/]\d{1,2}[-/]\d{1,2}'
  r'(?:[ T]\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?)?$',
);
final RegExp _timeLiteralPattern = RegExp(
  r'^\d{1,2}:\d{2}(?::\d{2}(?:\.\d+)?)?$',
);

const Set<String> _comparisonOperators = <String>{
  '=',
  '<>',
  '!=',
  '<',
  '>',
  '<=',
  '>=',
};

const Set<String> _setClauseTerminators = <String>{
  'WHERE',
  'RETURNING',
  'LIMIT',
  'ORDER',
  'GROUP',
  'HAVING',
  'WINDOW',
  'FROM',
};

const Set<String> _typedLiteralPrefixes = <String>{
  'DATE',
  'TIME',
  'TIMESTAMP',
  'TIMESTAMPTZ',
  'DATETIME',
  'INTERVAL',
  'UUID',
};

const Set<String> _literalKeywords = <String>{
  'NULL',
  'TRUE',
  'FALSE',
  'DEFAULT',
  'CURRENT_DATE',
  'CURRENT_TIME',
  'CURRENT_TIMESTAMP',
};

void _checkImplicitCoercion(
  List<_Token> tokens,
  List<int> depths,
  List<SqlLintIssue> issues,
) {
  final assignmentOperators = _collectAssignmentOperators(tokens, depths);
  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    final isSymbolComparison =
        token.kind == _TokenKind.punctuation &&
        _comparisonOperators.contains(token.text);
    final isLike = _isKeyword(token, 'LIKE');
    if (!isSymbolComparison && !isLike) {
      continue;
    }
    if (assignmentOperators.contains(i)) {
      continue;
    }

    final left = _operandBefore(tokens, i);
    final right = _operandAfter(tokens, i);
    if (left == null || right == null) {
      continue;
    }

    _Operand? stringOperand;
    _Operand? otherOperand;
    if (left.kind == _OperandKind.stringLiteral &&
        right.kind == _OperandKind.stringLiteral) {
      // Two quoted literals cannot coerce against each other.
      continue;
    }
    if (left.kind == _OperandKind.stringLiteral) {
      stringOperand = left;
      otherOperand = right;
    } else if (right.kind == _OperandKind.stringLiteral) {
      stringOperand = right;
      otherOperand = left;
    }
    if (stringOperand == null || otherOperand == null) {
      continue;
    }

    final shaped = _looksLikeNumericOrDate(stringOperand.token.text);
    if (!shaped && otherOperand.kind != _OperandKind.numberLiteral) {
      continue;
    }
    if (_isTypedLiteral(tokens, stringOperand.index)) {
      // DATE '2024-01-01' and friends are explicit, not implicit.
      continue;
    }
    if (_isPunctAt(tokens, stringOperand.index + 1, '::')) {
      // A postfix cast such as '2024-01-01'::date is explicit too.
      continue;
    }

    issues.add(
      SqlLintIssue(
        ruleId: SqlLintRuleIds.implicitCoercion,
        message:
            'Comparison mixes a quoted literal with an unquoted operand, so '
            'SQL has to coerce the types implicitly.',
        severity: SqlLintSeverity.info,
        offset: stringOperand.token.start,
        length: stringOperand.token.end - stringOperand.token.start,
        suggestion:
            'Match the value type: quote text literals and leave numeric or '
            'date literals unquoted (or use a typed literal such as '
            "DATE '2024-01-01').",
      ),
    );
  }
}

/// `UPDATE ... SET col = value` assignments are not comparisons.
Set<int> _collectAssignmentOperators(List<_Token> tokens, List<int> depths) {
  final result = <int>{};
  var setDepth = -1;
  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    final depth = depths[i];
    if (setDepth >= 0 && depth < setDepth) {
      setDepth = -1;
    }
    if (_isKeyword(token, 'SET')) {
      setDepth = depth;
      continue;
    }
    if (setDepth < 0 || depth != setDepth) {
      continue;
    }
    if (_isPunct(token, ';') ||
        (token.kind == _TokenKind.word &&
            _setClauseTerminators.contains(token.upper))) {
      setDepth = -1;
      continue;
    }
    if (_isPunct(token, '=') && _isAssignmentTarget(tokens, i)) {
      result.add(i);
    }
  }
  return result;
}

bool _isAssignmentTarget(List<_Token> tokens, int operatorIndex) {
  var index = operatorIndex - 1;
  if (index < 0 || !_isColumnToken(tokens[index])) {
    return false;
  }
  while (index >= 2 &&
      _isPunct(tokens[index - 1], '.') &&
      _isColumnToken(tokens[index - 2])) {
    index -= 2;
  }
  if (index >= 1 && _isKeyword(tokens[index - 1], 'SET')) {
    return true;
  }
  return index >= 1 && _isPunct(tokens[index - 1], ',');
}

bool _isTypedLiteral(List<_Token> tokens, int stringIndex) {
  if (stringIndex <= 0) {
    return false;
  }
  final previous = tokens[stringIndex - 1];
  if (previous.kind != _TokenKind.word) {
    return false;
  }
  if (_typedLiteralPrefixes.contains(previous.upper)) {
    return true;
  }
  if (previous.upper == 'X' || previous.upper == 'B') {
    return previous.end == tokens[stringIndex].start;
  }
  return false;
}

bool _looksLikeNumericOrDate(String literal) {
  final trimmed = literal.trim();
  if (trimmed.isEmpty) {
    return false;
  }
  return _numericLiteralPattern.hasMatch(trimmed) ||
      _dateLiteralPattern.hasMatch(trimmed) ||
      _timeLiteralPattern.hasMatch(trimmed);
}

enum _OperandKind { stringLiteral, numberLiteral, identifier, other }

class _Operand {
  const _Operand(this.kind, this.token, this.index);

  final _OperandKind kind;
  final _Token token;
  final int index;
}

_Operand? _operandBefore(List<_Token> tokens, int operatorIndex) {
  final index = operatorIndex - 1;
  if (index < 0) {
    return null;
  }
  final token = tokens[index];
  if (token.kind == _TokenKind.punctuation) {
    return _Operand(_OperandKind.other, token, index);
  }
  if (token.kind == _TokenKind.string) {
    return _Operand(_OperandKind.stringLiteral, token, index);
  }
  if (token.kind == _TokenKind.number) {
    return _Operand(_OperandKind.numberLiteral, token, index);
  }
  if (token.kind == _TokenKind.quotedIdentifier) {
    return _Operand(_OperandKind.identifier, token, index);
  }
  if (token.kind == _TokenKind.word) {
    if (_literalKeywords.contains(token.upper)) {
      return _Operand(_OperandKind.other, token, index);
    }
    return _Operand(_OperandKind.identifier, token, index);
  }
  return _Operand(_OperandKind.other, token, index);
}

_Operand? _operandAfter(List<_Token> tokens, int operatorIndex) {
  final index = operatorIndex + 1;
  if (index >= tokens.length) {
    return null;
  }
  final token = tokens[index];
  if (token.kind == _TokenKind.punctuation) {
    return _Operand(_OperandKind.other, token, index);
  }
  if (token.kind == _TokenKind.string) {
    return _Operand(_OperandKind.stringLiteral, token, index);
  }
  if (token.kind == _TokenKind.number) {
    return _Operand(_OperandKind.numberLiteral, token, index);
  }
  if (token.kind == _TokenKind.quotedIdentifier) {
    return _Operand(_OperandKind.identifier, token, index);
  }
  if (token.kind == _TokenKind.word) {
    if (_literalKeywords.contains(token.upper)) {
      return _Operand(_OperandKind.other, token, index);
    }
    if (_isPunctAt(tokens, index + 1, '(')) {
      // A function call is an expression, not a bare column reference.
      return _Operand(_OperandKind.other, token, index);
    }
    return _Operand(_OperandKind.identifier, token, index);
  }
  return _Operand(_OperandKind.other, token, index);
}

// ---------------------------------------------------------------------------
// Rule: unindexed-join
// ---------------------------------------------------------------------------

const Set<String> _joinOnTerminators = <String>{
  'JOIN',
  'LEFT',
  'RIGHT',
  'FULL',
  'INNER',
  'OUTER',
  'CROSS',
  'NATURAL',
  'WHERE',
  'GROUP',
  'ORDER',
  'HAVING',
  'LIMIT',
  'OFFSET',
  'UNION',
  'EXCEPT',
  'INTERSECT',
  'RETURNING',
  'ON',
  'USING',
  'WINDOW',
};

class _ColumnReference {
  const _ColumnReference({
    required this.qualifier,
    required this.column,
    required this.token,
  });

  final String? qualifier;
  final String column;
  final _Token token;

  String get label => qualifier == null ? column : '$qualifier.$column';
}

class _JoinScope {
  final Map<String, String> _aliases = <String, String>{};
  int _sourceCount = 0;
  String? _soleTable;
  bool _hasUnknownSource = false;

  bool pendingJoin = false;

  void addSource({String? alias, String? table}) {
    _sourceCount++;
    if (table == null || table.isEmpty) {
      _hasUnknownSource = true;
      if (alias != null) {
        _aliases[alias.toLowerCase()] = '';
      }
      _soleTable = null;
      return;
    }
    final normalized = table.toLowerCase();
    _aliases[normalized] = normalized;
    if (alias != null && alias.isNotEmpty) {
      _aliases[alias.toLowerCase()] = normalized;
    }
    _soleTable = _sourceCount == 1 ? normalized : null;
  }

  String? resolve(_ColumnReference reference) {
    if (reference.qualifier != null) {
      final resolved = _aliases[reference.qualifier!.toLowerCase()];
      return resolved == null || resolved.isEmpty ? null : resolved;
    }
    if (_hasUnknownSource) {
      return null;
    }
    return _soleTable;
  }
}

void _checkUnindexedJoins(
  List<_Token> tokens,
  List<int> depths,
  SqlLintContext context,
  List<SqlLintIssue> issues,
) {
  final rawIndexed = context.indexedColumns;
  if (rawIndexed == null) {
    return;
  }
  final indexed = <String>{
    for (final entry in rawIndexed) entry.trim().toLowerCase(),
  };
  final rawKnown = context.knownTables;
  final knownTables = rawKnown == null
      ? null
      : <String>{for (final entry in rawKnown) entry.trim().toLowerCase()};

  final scopes = <int, _JoinScope>{};
  var i = 0;
  while (i < tokens.length) {
    final token = tokens[i];
    final depth = depths[i];
    if (_isPunct(token, ')')) {
      scopes.removeWhere((key, _) => key > depth);
      i++;
      continue;
    }
    final scope = scopes.putIfAbsent(depth, _JoinScope.new);
    if (_isKeyword(token, 'FROM')) {
      scope.pendingJoin = false;
      _registerFromSources(tokens, depths, i, depth, scope);
      i++;
      continue;
    }
    if (_isKeyword(token, 'JOIN')) {
      final last = _registerSourceAt(tokens, depths, i + 1, depth, scope);
      scope.pendingJoin = last >= 0;
      i++;
      continue;
    }
    if (_isKeyword(token, 'ON')) {
      if (!scope.pendingJoin) {
        i++;
        continue;
      }
      scope.pendingJoin = false;
      if (!_isKeywordAt(tokens, i + 1, 'CONFLICT')) {
        _checkJoinOn(
          tokens,
          depths,
          i,
          depth,
          scope,
          indexed,
          knownTables,
          issues,
        );
      }
      i++;
      continue;
    }
    if (token.kind == _TokenKind.word &&
        _joinOnTerminators.contains(token.upper)) {
      scope.pendingJoin = false;
    }
    i++;
  }
}

void _registerFromSources(
  List<_Token> tokens,
  List<int> depths,
  int fromIndex,
  int depth,
  _JoinScope scope,
) {
  var index = fromIndex + 1;
  while (index < tokens.length) {
    final last = _registerSourceAt(tokens, depths, index, depth, scope);
    if (last < 0) {
      return;
    }
    index = last + 1;
    if (index < tokens.length &&
        depths[index] == depth &&
        _isPunct(tokens[index], ',')) {
      index++;
      continue;
    }
    return;
  }
}

/// Parses one table reference (and optional alias) starting at [index].
///
/// Returns the index of the last consumed token, or -1 when [index] does not
/// start a table reference at [depth].
int _registerSourceAt(
  List<_Token> tokens,
  List<int> depths,
  int index,
  int depth,
  _JoinScope scope,
) {
  if (index >= tokens.length || depths[index] != depth) {
    return -1;
  }
  final token = tokens[index];
  if (_isPunct(token, '(')) {
    final end = _matchingParenEnd(tokens, index);
    var next = end + 1;
    String? alias;
    if (next < tokens.length && depths[next] == depth) {
      if (_isKeyword(tokens[next], 'AS')) {
        next++;
      }
      if (next < tokens.length &&
          depths[next] == depth &&
          _isIdentifierToken(tokens[next])) {
        alias = tokens[next].text;
        next++;
      }
    }
    scope.addSource(alias: alias);
    return next - 1;
  }
  if (!_isTableNameToken(token)) {
    return -1;
  }

  var table = token.text;
  var next = index + 1;
  while (next + 1 < tokens.length &&
      depths[next] == depth &&
      _isPunct(tokens[next], '.') &&
      depths[next + 1] == depth &&
      _isIdentifierToken(tokens[next + 1])) {
    table = tokens[next + 1].text;
    next += 2;
  }

  String? alias;
  if (next < tokens.length && depths[next] == depth) {
    if (_isKeyword(tokens[next], 'AS')) {
      next++;
      if (next < tokens.length &&
          depths[next] == depth &&
          _isIdentifierToken(tokens[next])) {
        alias = tokens[next].text;
        next++;
      }
    } else if (_isIdentifierToken(tokens[next])) {
      alias = tokens[next].text;
      next++;
    }
  }

  scope.addSource(alias: alias, table: table);
  return next - 1;
}

void _checkJoinOn(
  List<_Token> tokens,
  List<int> depths,
  int onIndex,
  int depth,
  _JoinScope scope,
  Set<String> indexed,
  Set<String>? knownTables,
  List<SqlLintIssue> issues,
) {
  for (var k = onIndex + 1; k < tokens.length; k++) {
    if (depths[k] < depth) {
      break;
    }
    final token = tokens[k];
    if (depths[k] == depth &&
        token.kind == _TokenKind.word &&
        _joinOnTerminators.contains(token.upper)) {
      break;
    }
    if (!_isPunct(token, '=')) {
      continue;
    }
    final left = _columnReferenceBefore(tokens, k);
    final right = _columnReferenceAfter(tokens, k);
    if (left == null || right == null) {
      continue;
    }
    final leftTable = scope.resolve(left);
    final rightTable = scope.resolve(right);
    if (leftTable == null || rightTable == null) {
      continue;
    }
    if (knownTables != null) {
      if (!knownTables.contains(leftTable) ||
          !knownTables.contains(rightTable)) {
        continue;
      }
    }

    final leftKey = '$leftTable.${left.column.toLowerCase()}';
    final rightKey = '$rightTable.${right.column.toLowerCase()}';
    final leftIndexed = indexed.contains(leftKey);
    final rightIndexed = indexed.contains(rightKey);
    if (leftIndexed && rightIndexed) {
      continue;
    }

    final missing = leftIndexed ? right : left;
    final missingKey = leftIndexed ? rightKey : leftKey;
    issues.add(
      SqlLintIssue(
        ruleId: SqlLintRuleIds.unindexedJoin,
        message:
            'Join condition ${left.label} = ${right.label} has no known '
            'index on $missingKey.',
        severity: SqlLintSeverity.info,
        offset: missing.token.start,
        length: missing.token.end - missing.token.start,
        suggestion:
            'Add an index on $missingKey if this join is on a hot path.',
      ),
    );
  }
}

_ColumnReference? _columnReferenceBefore(
  List<_Token> tokens,
  int operatorIndex,
) {
  final columnIndex = operatorIndex - 1;
  if (columnIndex < 0) {
    return null;
  }
  final column = tokens[columnIndex];
  if (!_isColumnToken(column)) {
    return null;
  }
  if (columnIndex >= 1 && _isPunct(tokens[columnIndex - 1], '::')) {
    return null;
  }
  if (columnIndex >= 2 &&
      _isPunct(tokens[columnIndex - 1], '.') &&
      _isColumnToken(tokens[columnIndex - 2])) {
    return _ColumnReference(
      qualifier: tokens[columnIndex - 2].text,
      column: column.text,
      token: column,
    );
  }
  return _ColumnReference(qualifier: null, column: column.text, token: column);
}

_ColumnReference? _columnReferenceAfter(
  List<_Token> tokens,
  int operatorIndex,
) {
  final columnIndex = operatorIndex + 1;
  if (columnIndex >= tokens.length) {
    return null;
  }
  final column = tokens[columnIndex];
  if (!_isColumnToken(column)) {
    return null;
  }
  if (_isPunctAt(tokens, columnIndex + 1, '(')) {
    return null;
  }
  if (_isPunctAt(tokens, columnIndex + 1, '::')) {
    return null;
  }
  if (_isPunctAt(tokens, columnIndex + 1, '.') &&
      _isColumnTokenAt(tokens, columnIndex + 2)) {
    return _ColumnReference(
      qualifier: column.text,
      column: tokens[columnIndex + 2].text,
      token: tokens[columnIndex + 2],
    );
  }
  return _ColumnReference(qualifier: null, column: column.text, token: column);
}

// ---------------------------------------------------------------------------
// Statement structure helpers
// ---------------------------------------------------------------------------

const Set<String> _structuralKeywords = <String>{
  'ALL',
  'AND',
  'AS',
  'ASC',
  'BETWEEN',
  'BY',
  'CASE',
  'CAST',
  'COLLATE',
  'CONFLICT',
  'CROSS',
  'CURRENT_DATE',
  'CURRENT_TIME',
  'CURRENT_TIMESTAMP',
  'DEFAULT',
  'DELETE',
  'DESC',
  'DISTINCT',
  'DO',
  'DROP',
  'ELSE',
  'END',
  'ESCAPE',
  'EXCEPT',
  'EXISTS',
  'FALSE',
  'FROM',
  'FULL',
  'GLOB',
  'GROUP',
  'HAVING',
  'IN',
  'INDEX',
  'INNER',
  'INSERT',
  'INTERSECT',
  'INTO',
  'IS',
  'JOIN',
  'LEFT',
  'LIKE',
  'LIMIT',
  'MATERIALIZED',
  'NATURAL',
  'NOT',
  'NULL',
  'OFFSET',
  'ON',
  'ONLY',
  'OR',
  'ORDER',
  'OUTER',
  'OVER',
  'PARTITION',
  'PRIMARY',
  'RECURSIVE',
  'REGEXP',
  'RETURNING',
  'RIGHT',
  'SELECT',
  'SET',
  'TABLE',
  'TEMP',
  'TEMPORARY',
  'THEN',
  'TRUE',
  'UNION',
  'UPDATE',
  'USING',
  'VALUES',
  'WHEN',
  'WHERE',
  'WINDOW',
  'WITH',
};

bool _isTableNameToken(_Token token) {
  return _isIdentifierToken(token);
}

bool _isColumnToken(_Token token) {
  return _isIdentifierToken(token);
}

bool _isIdentifierToken(_Token token) {
  if (token.kind == _TokenKind.quotedIdentifier) {
    return true;
  }
  return token.kind == _TokenKind.word &&
      !_structuralKeywords.contains(token.upper);
}

int _mainStatementIndex(List<_Token> tokens) {
  if (tokens.isEmpty || !_isKeyword(tokens.first, 'WITH')) {
    return 0;
  }
  var i = 1;
  if (_isKeywordAt(tokens, i, 'RECURSIVE')) {
    i++;
  }
  while (i < tokens.length) {
    if (!_isIdentifierToken(tokens[i])) {
      return i;
    }
    i++;
    if (_isPunctAt(tokens, i, '(')) {
      i = _matchingParenEnd(tokens, i) + 1;
    }
    if (!_isKeywordAt(tokens, i, 'AS')) {
      return i;
    }
    i++;
    if (_isKeywordAt(tokens, i, 'NOT')) {
      i++;
    }
    if (_isKeywordAt(tokens, i, 'MATERIALIZED')) {
      i++;
    }
    if (!_isPunctAt(tokens, i, '(')) {
      return i;
    }
    i = _matchingParenEnd(tokens, i) + 1;
    if (_isPunctAt(tokens, i, ',')) {
      i++;
      continue;
    }
    break;
  }
  return i;
}

Set<String> _cteNames(List<_Token> tokens) {
  final names = <String>{};
  if (tokens.isEmpty || !_isKeyword(tokens.first, 'WITH')) {
    return names;
  }
  var i = 1;
  if (_isKeywordAt(tokens, i, 'RECURSIVE')) {
    i++;
  }
  while (i < tokens.length) {
    if (!_isIdentifierToken(tokens[i])) {
      break;
    }
    names.add(tokens[i].text.toLowerCase());
    i++;
    if (_isPunctAt(tokens, i, '(')) {
      i = _matchingParenEnd(tokens, i) + 1;
    }
    if (!_isKeywordAt(tokens, i, 'AS')) {
      break;
    }
    i++;
    if (_isKeywordAt(tokens, i, 'NOT')) {
      i++;
    }
    if (_isKeywordAt(tokens, i, 'MATERIALIZED')) {
      i++;
    }
    if (!_isPunctAt(tokens, i, '(')) {
      break;
    }
    i = _matchingParenEnd(tokens, i) + 1;
    if (_isPunctAt(tokens, i, ',')) {
      i++;
      continue;
    }
    break;
  }
  return names;
}

List<List<_Token>> _splitStatements(List<_Token> tokens) {
  final result = <List<_Token>>[];
  var current = <_Token>[];
  var depth = 0;
  for (final token in tokens) {
    if (depth == 0 && _isPunct(token, ';')) {
      if (current.isNotEmpty) {
        result.add(current);
      }
      current = <_Token>[];
      continue;
    }
    if (_isPunct(token, '(')) {
      depth++;
    } else if (_isPunct(token, ')')) {
      depth = depth > 0 ? depth - 1 : 0;
    }
    current.add(token);
  }
  if (current.isNotEmpty) {
    result.add(current);
  }
  return result;
}

List<int> _computeDepths(List<_Token> tokens) {
  final depths = List<int>.filled(tokens.length, 0);
  var depth = 0;
  for (var i = 0; i < tokens.length; i++) {
    final token = tokens[i];
    if (_isPunct(token, ')')) {
      depth = depth > 0 ? depth - 1 : 0;
    }
    depths[i] = depth;
    if (_isPunct(token, '(')) {
      depth++;
    }
  }
  return depths;
}

/// Returns the index of the final identifier in a `schema.table` chain.
int _lastNameInChain(
  List<_Token> tokens,
  List<int> depths,
  int startIndex,
  int depth,
) {
  var last = startIndex;
  while (last + 2 < tokens.length &&
      depths[last + 1] == depth &&
      _isPunct(tokens[last + 1], '.') &&
      depths[last + 2] == depth &&
      _isIdentifierToken(tokens[last + 2])) {
    last += 2;
  }
  return last;
}

int _matchingParenEnd(List<_Token> tokens, int openIndex) {
  var balance = 0;
  for (var i = openIndex; i < tokens.length; i++) {
    if (_isPunct(tokens[i], '(')) {
      balance++;
    } else if (_isPunct(tokens[i], ')')) {
      balance--;
      if (balance <= 0) {
        return i;
      }
    }
  }
  return tokens.length - 1;
}

bool _isKeyword(_Token token, String upper) {
  return token.kind == _TokenKind.word && token.upper == upper;
}

bool _isKeywordAt(List<_Token> tokens, int index, String upper) {
  return index >= 0 &&
      index < tokens.length &&
      _isKeyword(tokens[index], upper);
}

bool _isPunct(_Token token, String text) {
  return token.kind == _TokenKind.punctuation && token.text == text;
}

bool _isPunctAt(List<_Token> tokens, int index, String text) {
  return index >= 0 && index < tokens.length && _isPunct(tokens[index], text);
}

bool _isColumnTokenAt(List<_Token> tokens, int index) {
  return index >= 0 && index < tokens.length && _isColumnToken(tokens[index]);
}

// ---------------------------------------------------------------------------
// Tokenizer
// ---------------------------------------------------------------------------

enum _TokenKind { word, number, string, quotedIdentifier, punctuation }

class _Token {
  _Token(this.kind, this.text, this.start, this.end);

  final _TokenKind kind;
  final String text;
  final int start;
  final int end;
  late final String upper = kind == _TokenKind.word ? text.toUpperCase() : '';
}

const int _tab = 0x09;
const int _lineFeed = 0x0A;
const int _formFeed = 0x0C;
const int _carriageReturn = 0x0D;
const int _space = 0x20;
const int _doubleQuote = 0x22;
const int _dollar = 0x24;
const int _singleQuote = 0x27;
const int _star = 0x2A;
const int _dash = 0x2D;
const int _dot = 0x2E;
const int _slash = 0x2F;
const int _digitZero = 0x30;
const int _digitNine = 0x39;
const int _upperA = 0x41;
const int _upperZ = 0x5A;
const int _underscore = 0x5F;
const int _backtick = 0x60;
const int _lowerA = 0x61;
const int _lowerZ = 0x7A;

bool _isWhitespace(int code) {
  return code == _space ||
      code == _tab ||
      code == _lineFeed ||
      code == _carriageReturn ||
      code == _formFeed;
}

bool _isDigit(int code) {
  return code >= _digitZero && code <= _digitNine;
}

bool _isIdentifierStart(int code) {
  return code == _underscore ||
      (code >= _upperA && code <= _upperZ) ||
      (code >= _lowerA && code <= _lowerZ);
}

bool _isIdentifierPart(int code) {
  return _isIdentifierStart(code) || _isDigit(code) || code == _dollar;
}

/// Dollar-quote tags allow letters, digits, and underscores (no `$`).
bool _isDollarTagPart(int code) {
  return _isIdentifierStart(code) || _isDigit(code);
}

bool _isHexDigit(int code) {
  return _isDigit(code) ||
      (code >= 0x41 && code <= 0x46) ||
      (code >= 0x61 && code <= 0x66);
}

const List<String> _multiCharOperators = <String>[
  '->>',
  '<>',
  '!=',
  '<=',
  '>=',
  '||',
  '::',
  '->',
  '<<',
  '>>',
];

class _SqlTokenizer {
  _SqlTokenizer(this.sql);

  final String sql;
  final List<_Token> _tokens = <_Token>[];
  int _index = 0;

  List<_Token> tokenize() {
    while (_index < sql.length) {
      final code = sql.codeUnitAt(_index);
      if (_isWhitespace(code)) {
        _index++;
        continue;
      }
      if (code == _dash && _peek(1) == _dash) {
        _skipLineComment();
        continue;
      }
      if (code == _slash && _peek(1) == _star) {
        _skipBlockComment();
        continue;
      }
      if (code == _singleQuote) {
        _readQuoted(_singleQuote, _TokenKind.string);
        continue;
      }
      if (code == _doubleQuote) {
        _readQuoted(_doubleQuote, _TokenKind.quotedIdentifier);
        continue;
      }
      if (code == _backtick) {
        _readQuoted(_backtick, _TokenKind.quotedIdentifier);
        continue;
      }
      if (code == _dollar && _tryReadDollarQuoted()) {
        continue;
      }
      if (_isDigit(code) || (code == _dot && _isDigit(_peek(1)))) {
        _readNumber();
        continue;
      }
      if (_isIdentifierStart(code)) {
        _readWord();
        continue;
      }
      _readPunctuation();
    }
    return _tokens;
  }

  int _peek(int ahead) {
    final position = _index + ahead;
    return position < sql.length ? sql.codeUnitAt(position) : -1;
  }

  void _skipLineComment() {
    _index += 2;
    while (_index < sql.length) {
      final code = sql.codeUnitAt(_index);
      if (code == _lineFeed || code == _carriageReturn) {
        return;
      }
      _index++;
    }
  }

  void _skipBlockComment() {
    _index += 2;
    while (_index < sql.length) {
      if (sql.codeUnitAt(_index) == _star && _peek(1) == _slash) {
        _index += 2;
        return;
      }
      _index++;
    }
  }

  void _readQuoted(int quote, _TokenKind kind) {
    final start = _index;
    _index++;
    final buffer = StringBuffer();
    while (_index < sql.length) {
      final code = sql.codeUnitAt(_index);
      if (code == quote) {
        if (_peek(1) == quote) {
          buffer.writeCharCode(quote);
          _index += 2;
          continue;
        }
        _index++;
        _tokens.add(_Token(kind, buffer.toString(), start, _index));
        return;
      }
      buffer.writeCharCode(code);
      _index++;
    }
    // Unterminated literal: consume the rest of the buffer as one token.
    _tokens.add(_Token(kind, buffer.toString(), start, _index));
  }

  bool _tryReadDollarQuoted() {
    final start = _index;
    var cursor = _index + 1;
    if (cursor >= sql.length) {
      return false;
    }
    if (sql.codeUnitAt(cursor) != _dollar) {
      if (!_isIdentifierStart(sql.codeUnitAt(cursor))) {
        return false;
      }
      cursor++;
      while (cursor < sql.length && _isDollarTagPart(sql.codeUnitAt(cursor))) {
        cursor++;
      }
      if (cursor >= sql.length || sql.codeUnitAt(cursor) != _dollar) {
        return false;
      }
    }
    final tag = sql.substring(start, cursor + 1);
    final closing = sql.indexOf(tag, cursor + 1);
    if (closing < 0) {
      _tokens.add(
        _Token(_TokenKind.string, sql.substring(cursor + 1), start, sql.length),
      );
      _index = sql.length;
      return true;
    }
    _tokens.add(
      _Token(
        _TokenKind.string,
        sql.substring(cursor + 1, closing),
        start,
        closing + tag.length,
      ),
    );
    _index = closing + tag.length;
    return true;
  }

  void _readNumber() {
    final start = _index;
    if (sql.codeUnitAt(_index) == _digitZero &&
        (_peek(1) == 0x78 || _peek(1) == 0x58)) {
      _index += 2;
      while (_index < sql.length && _isHexDigit(sql.codeUnitAt(_index))) {
        _index++;
      }
      _tokens.add(
        _Token(_TokenKind.number, sql.substring(start, _index), start, _index),
      );
      return;
    }
    while (_index < sql.length && _isDigit(sql.codeUnitAt(_index))) {
      _index++;
    }
    if (_index < sql.length && sql.codeUnitAt(_index) == _dot) {
      _index++;
      while (_index < sql.length && _isDigit(sql.codeUnitAt(_index))) {
        _index++;
      }
    }
    if (_index < sql.length) {
      final code = sql.codeUnitAt(_index);
      if (code == 0x65 || code == 0x45) {
        _index++;
        if (_index < sql.length) {
          final sign = sql.codeUnitAt(_index);
          if (sign == 0x2B || sign == _dash) {
            _index++;
          }
        }
        while (_index < sql.length && _isDigit(sql.codeUnitAt(_index))) {
          _index++;
        }
      }
    }
    _tokens.add(
      _Token(_TokenKind.number, sql.substring(start, _index), start, _index),
    );
  }

  void _readWord() {
    final start = _index;
    while (_index < sql.length && _isIdentifierPart(sql.codeUnitAt(_index))) {
      _index++;
    }
    _tokens.add(
      _Token(_TokenKind.word, sql.substring(start, _index), start, _index),
    );
  }

  void _readPunctuation() {
    final start = _index;
    for (final operator in _multiCharOperators) {
      if (sql.startsWith(operator, _index)) {
        _index += operator.length;
        _tokens.add(
          _Token(
            _TokenKind.punctuation,
            sql.substring(start, _index),
            start,
            _index,
          ),
        );
        return;
      }
    }
    _index++;
    _tokens.add(
      _Token(
        _TokenKind.punctuation,
        sql.substring(start, _index),
        start,
        _index,
      ),
    );
  }
}
