import 'data_masking.dart';

/// Builds a masking wrapper around an export query.
///
/// Masking is performed by the database engine so existing paged export
/// paths can keep streaming: the original SQL becomes a subquery and the
/// outer projection applies the same rule vocabulary used by import masking
/// (ADR-0078). The wrapper preserves `NULL`.
String buildMaskedExportSql({
  required String sql,
  required List<String> columns,
  required MaskingRuleSet rules,
}) {
  final errors = rules.validationErrors;
  if (errors.isNotEmpty) {
    throw ArgumentError(errors.first);
  }
  final matching = <String, MaskingRule>{
    for (final column in columns)
      if (rules.byColumn(column) != null) column: rules.byColumn(column)!,
  };
  if (matching.isEmpty) {
    return sql;
  }
  final expressions = <String>[
    for (final column in columns)
      matching.containsKey(column)
          ? '${_maskExpression(column, matching[column]!)} '
                'AS ${quoteExportIdentifier(column)}'
          : quoteExportIdentifier(column),
  ];
  return 'SELECT ${expressions.join(', ')}\n'
      'FROM (\n$sql\n) AS "__decent_bench_mask_source"';
}

String quoteExportIdentifier(String value) {
  return '"${value.replaceAll('"', '""')}"';
}

String _maskExpression(String column, MaskingRule rule) {
  final identifier = quoteExportIdentifier(column);
  final text = 'CAST($identifier AS TEXT)';
  final replacement = _quoteLiteral(
    rule.options.replacement.isEmpty ? '***' : rule.options.replacement,
  );
  final salt = _quoteLiteral(rule.options.salt);
  final nullCase = 'CASE WHEN $identifier IS NULL THEN NULL ELSE ';
  switch (rule.kind) {
    case MaskingKind.redact:
      return '$nullCase$replacement END';
    case MaskingKind.hash:
      return '$nullCase'
          "CONCAT('sha256:', SHA256(CONCAT($salt, $text))) END";
    case MaskingKind.pseudonymize:
      return '$nullCase'
          "CONCAT('MASKED-', SUBSTR(SHA256(CONCAT($salt, $text)), 1, 8)) END";
    case MaskingKind.partial:
      final prefix = rule.options.keepPrefix.clamp(0, 1000);
      final suffix = rule.options.keepSuffix.clamp(0, 1000);
      final middle =
          'REPEAT(\'*\', CASE WHEN LENGTH($text) - $prefix - $suffix > 0 '
          'THEN LENGTH($text) - $prefix - $suffix ELSE 0 END)';
      final suffixExpression = suffix == 0
          ? 'SUBSTR($text, LENGTH($text) + 1)'
          : 'SUBSTR($text, LENGTH($text) - $suffix + 1)';
      return '$nullCase'
          'CONCAT(SUBSTR($text, 1, $prefix), $middle, $suffixExpression) END';
    case MaskingKind.email:
      final atPosition = "INSTR($text, '@')";
      return 'CASE WHEN $identifier IS NULL THEN NULL '
          'WHEN $atPosition > 0 THEN '
          'CONCAT(SUBSTR($text, 1, 1), \'***@\', SUBSTR($text, $atPosition + 1)) '
          'ELSE $replacement END';
    case MaskingKind.name:
      return '$nullCase'
          "CONCAT(SUBSTR($text, 1, 1), '***') END";
    case MaskingKind.phone:
      final digits = "REGEXP_REPLACE($text, '\\\\D', '', 'g')";
      return 'CASE WHEN $identifier IS NULL THEN NULL '
          'WHEN LENGTH($digits) >= 2 THEN '
          "CONCAT('***-**-', SUBSTR($digits, LENGTH($digits) - 1)) "
          'ELSE $replacement END';
  }
}

String _quoteLiteral(String value) {
  return "'${value.replaceAll("'", "''")}'";
}

/// Short, user-facing description of the rules that apply to [columns].
List<String> describeExportMasking(
  MaskingRuleSet rules,
  Iterable<String> columns,
) {
  return describeMasking(rules, columns)
      .map(
        (entry) =>
            '${entry.column} (${entry.kind.name}${entry.saltUsed ? ', salted' : ''})',
      )
      .toList(growable: false);
}
