import 'dart:convert';
import 'dart:typed_data';

import 'native_type_models.dart';

/// A page-local filter for loaded result rows.
///
/// The filter never re-runs the query: it hides or excludes already loaded
/// rows so the user can inspect a page without losing the paging contract.
class ResultsPageFilter {
  const ResultsPageFilter({
    required this.column,
    required this.value,
    this.exclude = false,
  });

  final String column;
  final Object? value;
  final bool exclude;

  String get valueLabel => formatCellValue(value);

  String get label => exclude
      ? 'Exclude $column = $valueLabel'
      : 'Filter $column = $valueLabel';

  bool matches(Map<String, Object?> row) {
    final matchesValue = formatCellValue(row[column]) == formatCellValue(value);
    return exclude ? !matchesValue : matchesValue;
  }

  @override
  bool operator ==(Object other) {
    return other is ResultsPageFilter &&
        other.column == column &&
        other.exclude == exclude &&
        formatCellValue(other.value) == formatCellValue(value);
  }

  @override
  int get hashCode => Object.hash(column, exclude, formatCellValue(value));
}

/// Sort applied to the loaded rows, not to the query.
class ResultsPageSort {
  const ResultsPageSort({required this.column, this.ascending = true});

  final String column;
  final bool ascending;

  String get label => '$column ${ascending ? 'ASC' : 'DESC'}';

  @override
  bool operator ==(Object other) {
    return other is ResultsPageSort &&
        other.column == column &&
        other.ascending == ascending;
  }

  @override
  int get hashCode => Object.hash(column, ascending);
}

/// The rendered page after filtering and sorting.
///
/// [sourceIndexes] maps each displayed row back to its index in the tab's
/// loaded rows so selection, editing, and copy actions keep pointing at the
/// real row.
class ResultsPageView {
  const ResultsPageView({
    required this.rows,
    required this.sourceIndexes,
    required this.totalRows,
    this.filteredRows = 0,
    this.filter,
    this.sort,
  });

  final List<Map<String, Object?>> rows;
  final List<int> sourceIndexes;
  final int totalRows;
  final int filteredRows;
  final ResultsPageFilter? filter;
  final ResultsPageSort? sort;

  bool get filterActive => filter != null;

  bool get sortActive => sort != null;

  bool get isViewActive => filterActive || sortActive;

  static const ResultsPageView empty = ResultsPageView(
    rows: <Map<String, Object?>>[],
    sourceIndexes: <int>[],
    totalRows: 0,
  );
}

ResultsPageView buildResultsPageView({
  required List<Map<String, Object?>> rows,
  required List<String> columns,
  ResultsPageFilter? filter,
  ResultsPageSort? sort,
}) {
  final visible = filter == null
      ? <int>[for (var index = 0; index < rows.length; index++) index]
      : <int>[
          for (var index = 0; index < rows.length; index++)
            if (filter.matches(rows[index])) index,
        ];
  if (sort != null && columns.contains(sort.column)) {
    visible.sort((a, b) {
      final comparison = compareResultsValues(
        rows[a][sort.column],
        rows[b][sort.column],
      );
      if (comparison != 0) {
        return sort.ascending ? comparison : -comparison;
      }
      return a.compareTo(b);
    });
  }
  return ResultsPageView(
    rows: <Map<String, Object?>>[for (final index in visible) rows[index]],
    sourceIndexes: visible,
    totalRows: rows.length,
    filteredRows: filter == null ? 0 : rows.length - visible.length,
    filter: filter,
    sort: sort,
  );
}

int compareResultsValues(Object? a, Object? b) {
  if (identical(a, b)) {
    return 0;
  }
  if (a == null) {
    return 1;
  }
  if (b == null) {
    return -1;
  }
  if (a is num && b is num) {
    return a.compareTo(b);
  }
  if (a is DateTime && b is DateTime) {
    return a.compareTo(b);
  }
  if (a is bool && b is bool) {
    return a == b ? 0 : (a ? 1 : -1);
  }
  final left = formatCellValue(a).toLowerCase();
  final right = formatCellValue(b).toLowerCase();
  return left.compareTo(right);
}

/// A match found by the results find bar.
class ResultsFindMatch {
  const ResultsFindMatch({
    required this.displayRowIndex,
    required this.sourceRowIndex,
    required this.column,
  });

  final int displayRowIndex;
  final int sourceRowIndex;
  final String column;
}

ResultsFindMatch? findResultsMatch({
  required ResultsPageView view,
  required List<String> columns,
  required String query,
  ResultsFindMatch? after,
  bool reverse = false,
}) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty || view.rows.isEmpty || columns.isEmpty) {
    return null;
  }
  final positions = <({int row, int column})>[
    for (var row = 0; row < view.rows.length; row++)
      for (var column = 0; column < columns.length; column++)
        (row: row, column: column),
  ];
  var startIndex = 0;
  if (after != null) {
    final current = positions.indexWhere(
      (position) =>
          position.row == after.displayRowIndex &&
          columns[position.column] == after.column,
    );
    if (current >= 0) {
      startIndex = current + (reverse ? -1 : 1);
    }
  }
  for (var step = 0; step < positions.length; step++) {
    final offset = startIndex + (reverse ? -step : step);
    final index =
        ((offset % positions.length) + positions.length) % positions.length;
    final position = positions[index];
    final value = formatCellValue(
      view.rows[position.row][columns[position.column]],
    ).toLowerCase();
    if (value.contains(needle)) {
      return ResultsFindMatch(
        displayRowIndex: position.row,
        sourceRowIndex: view.sourceIndexes[position.row],
        column: columns[position.column],
      );
    }
  }
  return null;
}

/// Conditional formatting applied to rendered cells only.
enum ResultsConditionalOperator {
  equals,
  notEquals,
  contains,
  greaterThan,
  lessThan,
  isEmpty,
  isNotEmpty,
}

class ResultsConditionalFormat {
  const ResultsConditionalFormat({
    required this.column,
    required this.comparison,
    required this.operand,
    required this.colorValue,
  });

  final String column;
  final ResultsConditionalOperator comparison;
  final String operand;

  /// ARGB color stored without a Flutter dependency so the rule can be tested
  /// and, later, persisted as part of the workspace state.
  final int colorValue;

  bool matches(Object? value) {
    final text = formatCellValue(value);
    final needle = operand.trim();
    switch (comparison) {
      case ResultsConditionalOperator.equals:
        return text.toLowerCase() == needle.toLowerCase();
      case ResultsConditionalOperator.notEquals:
        return text.toLowerCase() != needle.toLowerCase();
      case ResultsConditionalOperator.contains:
        return text.toLowerCase().contains(needle.toLowerCase());
      case ResultsConditionalOperator.greaterThan:
        return _compareNumericOrText(value, needle, (result) => result > 0);
      case ResultsConditionalOperator.lessThan:
        return _compareNumericOrText(value, needle, (result) => result < 0);
      case ResultsConditionalOperator.isEmpty:
        return value == null || text.isEmpty;
      case ResultsConditionalOperator.isNotEmpty:
        return value != null && text.isNotEmpty;
    }
  }

  bool _compareNumericOrText(
    Object? value,
    String operand,
    bool Function(int comparison) test,
  ) {
    final left = value is num
        ? value.toDouble()
        : double.tryParse(formatCellValue(value));
    final right = double.tryParse(operand);
    if (left != null && right != null) {
      return test(left.compareTo(right));
    }
    return test(
      formatCellValue(value).toLowerCase().compareTo(operand.toLowerCase()),
    );
  }

  String get label {
    return switch (comparison) {
      ResultsConditionalOperator.equals => '$column = $operand',
      ResultsConditionalOperator.notEquals => '$column != $operand',
      ResultsConditionalOperator.contains => '$column contains $operand',
      ResultsConditionalOperator.greaterThan => '$column > $operand',
      ResultsConditionalOperator.lessThan => '$column < $operand',
      ResultsConditionalOperator.isEmpty => '$column is empty',
      ResultsConditionalOperator.isNotEmpty => '$column is not empty',
    };
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'column': column,
      'operator': comparison.name,
      'operand': operand,
      'color': colorValue,
    };
  }

  factory ResultsConditionalFormat.fromJson(Map<String, Object?> map) {
    final name = map['operator'] as String? ?? '';
    final comparison = ResultsConditionalOperator.values.firstWhere(
      (value) => value.name == name,
      orElse: () => ResultsConditionalOperator.equals,
    );
    return ResultsConditionalFormat(
      column: map['column'] as String? ?? '',
      comparison: comparison,
      operand: map['operand'] as String? ?? '',
      colorValue: (map['color'] as num?)?.toInt() ?? 0xFFFFF3CD,
    );
  }
}

/// Formats a value as a SQL literal for copy-as-WHERE/INSERT.
///
/// [typeName] comes from the query result contract when available so enum
/// labels and date values render correctly.
String resultsSqlLiteral(Object? value, {String? typeName}) {
  if (value == null) {
    return 'NULL';
  }
  if (value is bool) {
    return value ? 'TRUE' : 'FALSE';
  }
  if (value is num) {
    return value.toString();
  }
  final descriptor = describeNativeType(typeName: typeName);
  if (value is NativeEnumCellValue) {
    final label = descriptor.enumLabelForId(value.labelId);
    if (label != null) {
      return _quoteSqlString(label);
    }
    return _quoteSqlString(formatCellValue(value));
  }
  if (value is NativeIntervalCellValue) {
    return _quoteSqlString(value.displayString());
  }
  if (value is DateTime) {
    return _quoteSqlString(formatTypedCellValue(value, typeName: typeName));
  }
  if (value is Uint8List) {
    return "X'${value.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join()}'";
  }
  if (value is List || value is Map) {
    return _quoteSqlString(jsonEncode(value));
  }
  return _quoteSqlString(value.toString());
}

String _quoteSqlString(String value) => "'${value.replaceAll("'", "''")}'";

String resultsWhereClause(String column, Object? value, {String? typeName}) {
  if (value == null) {
    return '${_quoteSqlIdentifier(column)} IS NULL';
  }
  return '${_quoteSqlIdentifier(column)} = '
      '${resultsSqlLiteral(value, typeName: typeName)}';
}

String resultsInsertStatement({
  required String table,
  required List<String> columns,
  required Map<String, Object?> row,
  Map<String, String?> typeNames = const <String, String?>{},
}) {
  final values = <String>[
    for (final column in columns)
      resultsSqlLiteral(row[column], typeName: typeNames[column]),
  ];
  return 'INSERT INTO ${_quoteSqlIdentifier(table)} '
      '(${columns.map(_quoteSqlIdentifier).join(', ')}) '
      'VALUES (${values.join(', ')});';
}

Object? resultsJsonValue(Object? value, {String? typeName}) {
  if (value == null || value is num || value is bool || value is String) {
    return value;
  }
  final descriptor = describeNativeType(typeName: typeName);
  if (value is NativeEnumCellValue) {
    return descriptor.enumLabelForId(value.labelId) ?? formatCellValue(value);
  }
  if (value is NativeIntervalCellValue) {
    return value.displayString();
  }
  if (value is DateTime) {
    return formatTypedCellValue(value, typeName: typeName);
  }
  if (value is Uint8List) {
    return base64Encode(value);
  }
  return value.toString();
}

String resultsJsonRecord(
  List<String> columns,
  Map<String, Object?> row, {
  Map<String, String?> typeNames = const <String, String?>{},
}) {
  return const JsonEncoder.withIndent('  ').convert(<String, Object?>{
    for (final column in columns)
      column: resultsJsonValue(row[column], typeName: typeNames[column]),
  });
}

String resultsMarkdownTable(
  List<String> columns,
  List<Map<String, Object?>> rows,
) {
  final buffer = StringBuffer()
    ..writeln('| ${columns.join(' | ')} |')
    ..writeln('| ${columns.map((_) => '---').join(' | ')} |');
  for (final row in rows) {
    buffer.writeln(
      '| ${columns.map((column) => _escapeMarkdownCell(formatCellValue(row[column]))).join(' | ')} |',
    );
  }
  return buffer.toString().trimRight();
}

String _escapeMarkdownCell(String value) {
  return value.replaceAll('|', r'\|').replaceAll('\n', ' ');
}

String _quoteSqlIdentifier(String value) {
  return '"${value.replaceAll('"', '""')}"';
}
