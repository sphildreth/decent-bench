import 'package:decent_bench/features/import/domain/import_expression_parser.dart';
import 'package:decent_bench/features/import/domain/import_transforms.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses bare identifiers as columns', () {
    final expression = ImportExpressionParser.parseExpression('region');
    expect(expression.kind, 'column');
    expect(expression.name, 'region');
  });

  test('parses literals', () {
    expect(ImportExpressionParser.parseExpression('"hello"').value, 'hello');
    expect(ImportExpressionParser.parseExpression("'a\\'b'").value, "a'b");
    expect(ImportExpressionParser.parseExpression('42').value, 42);
    expect(ImportExpressionParser.parseExpression('-1.5').value, -1.5);
    expect(ImportExpressionParser.parseExpression('true').value, true);
    expect(ImportExpressionParser.parseExpression('null').value, isNull);
  });

  test('parses nested function calls', () {
    final expression = ImportExpressionParser.parseExpression(
      'regexextract(email, "([a-z]+)@", 1)',
    );
    expect(expression.kind, 'call');
    expect(expression.name, 'regexextract');
    expect(expression.arguments, hasLength(3));
    expect(expression.arguments[0].kind, 'column');
    expect(expression.arguments[1].value, '([a-z]+)@');
    expect(expression.arguments[2].value, 1);
  });

  test('parses splitpart and lookup calls', () {
    final split = ImportExpressionParser.parseExpression(
      'splitpart(region, "-", 2)',
    );
    expect(split.name, 'splitpart');
    expect(split.arguments[1].value, '-');

    final lookup = ImportExpressionParser.parseExpression(
      'lookup(code, "us", "United States", "unknown")',
    );
    expect(lookup.name, 'lookup');
    expect(lookup.arguments, hasLength(4));
  });

  test('col() and literal() normalize to column/literal nodes', () {
    final column = ImportExpressionParser.parseExpression('col("name")');
    expect(column.kind, 'column');
    expect(column.name, 'name');

    final literal = ImportExpressionParser.parseExpression('literal(7)');
    expect(literal.kind, 'literal');
    expect(literal.value, 7);
  });

  test('evaluates parsed expressions against a row', () {
    final expression = ImportExpressionParser.parseExpression(
      'dateparse(created, "us")',
    );
    final value = expression.evaluate(<String, Object?>{
      'created': '12/08/2026',
    });
    expect(value, '2026-12-08T00:00:00.000Z');
  });

  test('formats expressions back to editable syntax', () {
    final expression = ImportExpressionParser.parseExpression(
      'lookup(code, "us", "United States", "unknown")',
    );
    expect(
      formatImportExpression(expression),
      'lookup(code, "us", "United States", "unknown")',
    );
    final reparsed = ImportExpressionParser.parseExpression(
      formatImportExpression(expression),
    );
    expect(reparsed.name, 'lookup');
    expect(reparsed.arguments, hasLength(4));

    expect(
      formatImportExpression(ImportExpression.column('Order ID')),
      'col("Order ID")',
    );
  });

  test('rejects malformed expressions', () {
    expect(
      () => ImportExpressionParser.parseExpression(''),
      throwsFormatException,
    );
    expect(
      () => ImportExpressionParser.parseExpression('splitpart(a, "x"'),
      throwsFormatException,
    );
    expect(
      () => ImportExpressionParser.parseExpression('foo(1) extra'),
      throwsFormatException,
    );
    expect(
      () => ImportExpressionParser.parseExpression('col(1)'),
      throwsFormatException,
    );
  });
}
