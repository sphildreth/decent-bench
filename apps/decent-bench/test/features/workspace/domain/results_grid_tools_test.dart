import 'dart:typed_data';

import 'package:decent_bench/features/workspace/domain/results_grid_tools.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final rows = <Map<String, Object?>>[
    <String, Object?>{'name': 'Alice', 'score': 10, 'note': null},
    <String, Object?>{'name': 'bob', 'score': 2, 'note': 'x|y'},
    <String, Object?>{'name': 'Cara', 'score': 30, 'note': 'ok'},
    <String, Object?>{'name': 'alice', 'score': 1, 'note': 'ok'},
  ];
  const columns = <String>['name', 'score', 'note'];

  test('filters included and excluded values', () {
    final included = buildResultsPageView(
      rows: rows,
      columns: columns,
      filter: const ResultsPageFilter(column: 'name', value: 'Alice'),
    );
    expect(included.rows, hasLength(1));
    expect(included.sourceIndexes, <int>[0]);
    expect(included.filteredRows, 3);

    final excluded = buildResultsPageView(
      rows: rows,
      columns: columns,
      filter: const ResultsPageFilter(
        column: 'note',
        value: 'ok',
        exclude: true,
      ),
    );
    expect(excluded.sourceIndexes, <int>[0, 1]);
  });

  test('sorts numerically with nulls last and keeps source indexes', () {
    final view = buildResultsPageView(
      rows: rows,
      columns: columns,
      sort: const ResultsPageSort(column: 'score'),
    );
    expect(view.sourceIndexes, <int>[3, 1, 0, 2]);
  });

  test('sorts descending and compares text case-insensitively', () {
    final view = buildResultsPageView(
      rows: rows,
      columns: columns,
      sort: const ResultsPageSort(column: 'name', ascending: false),
    );
    expect(view.sourceIndexes, <int>[2, 1, 0, 3]);
  });

  test('finds matches forward, backward, and wraps', () {
    final view = buildResultsPageView(rows: rows, columns: columns);
    final first = findResultsMatch(view: view, columns: columns, query: 'ali');
    expect(first, isNotNull);
    expect(first!.displayRowIndex, 0);

    final second = findResultsMatch(
      view: view,
      columns: columns,
      query: 'ali',
      after: first,
    );
    expect(second!.displayRowIndex, 3);

    final wrapped = findResultsMatch(
      view: view,
      columns: columns,
      query: 'ali',
      after: second,
    );
    expect(wrapped!.displayRowIndex, 0);

    final previous = findResultsMatch(
      view: view,
      columns: columns,
      query: 'ali',
      after: first,
      reverse: true,
    );
    expect(previous!.displayRowIndex, 3);
  });

  test('returns null when the find query is empty or missing', () {
    final view = buildResultsPageView(rows: rows, columns: columns);
    expect(findResultsMatch(view: view, columns: columns, query: '  '), isNull);
    expect(
      findResultsMatch(view: view, columns: columns, query: 'zzz'),
      isNull,
    );
  });

  test('formats SQL literals safely', () {
    expect(resultsSqlLiteral(null), 'NULL');
    expect(resultsSqlLiteral(true), 'TRUE');
    expect(resultsSqlLiteral(12), '12');
    expect(resultsSqlLiteral("O'Brien"), "'O''Brien'");
    expect(
      resultsSqlLiteral(DateTime.utc(2026, 12, 8)),
      "'2026-12-08T00:00:00.000Z'",
    );
    expect(resultsSqlLiteral(Uint8List.fromList(<int>[1, 255])), "X'01ff'");
  });

  test('builds WHERE and INSERT statements', () {
    expect(resultsWhereClause('name', 'Alice'), '"name" = \'Alice\'');
    expect(resultsWhereClause('note', null), '"note" IS NULL');
    expect(
      resultsInsertStatement(
        table: 'people',
        columns: <String>['name', 'score'],
        row: <String, Object?>{'name': 'Alice', 'score': 10},
      ),
      'INSERT INTO "people" ("name", "score") VALUES (\'Alice\', 10);',
    );
  });

  test('builds JSON records with escape-safe conversion', () {
    final json = resultsJsonRecord(
      <String>['name', 'score'],
      <String, Object?>{'name': 'Alice', 'score': 10},
    );
    expect(json, contains('"name": "Alice"'));
    expect(json, contains('"score": 10'));
  });

  test('builds a Markdown table and escapes pipes', () {
    final markdown = resultsMarkdownTable(
      <String>['name', 'note'],
      <Map<String, Object?>>[
        <String, Object?>{'name': 'Alice', 'note': 'x|y'},
      ],
    );
    expect(markdown, contains('| name | note |'));
    expect(markdown, contains(r'x\|y'));
  });

  test('evaluates conditional formatting operators', () {
    const equals = ResultsConditionalFormat(
      column: 'name',
      comparison: ResultsConditionalOperator.equals,
      operand: 'alice',
      colorValue: 0xFFFF0000,
    );
    expect(equals.matches('Alice'), isTrue);
    expect(equals.matches('Bob'), isFalse);

    const greater = ResultsConditionalFormat(
      column: 'score',
      comparison: ResultsConditionalOperator.greaterThan,
      operand: '20',
      colorValue: 0xFF00FF00,
    );
    expect(greater.matches(30), isTrue);
    expect(greater.matches(2), isFalse);

    const isEmpty = ResultsConditionalFormat(
      column: 'note',
      comparison: ResultsConditionalOperator.isEmpty,
      operand: '',
      colorValue: 0xFF0000FF,
    );
    expect(isEmpty.matches(null), isTrue);
    expect(isEmpty.matches(''), isTrue);
    expect(isEmpty.matches('x'), isFalse);
  });

  test('round-trips conditional formatting rules', () {
    const rule = ResultsConditionalFormat(
      column: 'score',
      comparison: ResultsConditionalOperator.lessThan,
      operand: '5',
      colorValue: 0xFFFFF3CD,
    );
    final decoded = ResultsConditionalFormat.fromJson(rule.toJson());
    expect(decoded.column, 'score');
    expect(decoded.comparison, ResultsConditionalOperator.lessThan);
    expect(decoded.colorValue, 0xFFFFF3CD);
  });
}
