import 'package:decent_bench/features/workspace/domain/query_contract_models.dart';
import 'package:decent_bench/features/workspace/domain/query_parameter_sets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  QueryParameterContract parameter(
    int position,
    String type, {
    bool? nullable = false,
  }) {
    return QueryParameterContract(
      position: position,
      name: 'p$position',
      typeName: type,
      nullable: nullable,
      source: 'catalog_column',
      diagnostics: const <String>[],
    );
  }

  test('accepts a matching set', () {
    final issues = validateParameterSetJson(
      '[1, "alice", true]',
      <QueryParameterContract>[
        parameter(1, 'INT64'),
        parameter(2, 'TEXT'),
        parameter(3, 'BOOLEAN'),
      ],
    );
    expect(issues, isEmpty);
  });

  test('rejects a count mismatch', () {
    final issues = validateParameterSetJson('[1]', <QueryParameterContract>[
      parameter(1, 'INT64'),
      parameter(2, 'TEXT'),
    ]);
    expect(issues, isNotEmpty);
    expect(issues.first.message, contains('Expected 2'));
  });

  test('rejects type mismatches with the parameter position', () {
    final issues = validateParameterSetJson(
      '["not-an-int"]',
      <QueryParameterContract>[parameter(1, 'INT64')],
    );
    expect(issues, hasLength(1));
    expect(issues.single.parameterName, 'p1');
    expect(issues.single.position, 1);
    expect(issues.single.message, contains('integer'));
  });

  test('rejects null for required parameters', () {
    final issues = validateParameterSetJson('[null]', <QueryParameterContract>[
      parameter(1, 'TEXT'),
    ]);
    expect(issues.single.message, contains('required'));
  });

  test('accepts null for nullable parameters', () {
    final issues = validateParameterSetJson('[null]', <QueryParameterContract>[
      parameter(1, 'TEXT', nullable: true),
    ]);
    expect(issues, isEmpty);
  });

  test('validates UUID and ISO date strings', () {
    final uuidIssues = validateParameterSetJson(
      '["d290f1ee-6c54-4b01-90e6-d701748f0851"]',
      <QueryParameterContract>[parameter(1, 'UUID')],
    );
    expect(uuidIssues, isEmpty);

    final dateIssues = validateParameterSetJson(
      '["2026-12-08"]',
      <QueryParameterContract>[parameter(1, 'DATE')],
    );
    expect(dateIssues, isEmpty);

    final badDate = validateParameterSetJson(
      '["12/08/2026"]',
      <QueryParameterContract>[parameter(1, 'DATE')],
    );
    expect(badDate, hasLength(1));
  });

  test('rejects a JSON value that is not an array', () {
    final issues = validateParameterSetJson(
      '{"p1": 1}',
      <QueryParameterContract>[parameter(1, 'INT64')],
    );
    expect(issues.single.message, contains('JSON array'));
  });

  test('rejects values for a query without parameters', () {
    final issues = validateParameterSetJson(
      '[1]',
      const <QueryParameterContract>[],
    );
    expect(issues, hasLength(1));
  });

  test('decodes and encodes values', () {
    expect(decodeParameterSetValues(''), isEmpty);
    expect(decodeParameterSetValues('[1, "a"]'), <Object?>[1, 'a']);
    expect(encodeParameterSetValues(<Object?>[1, 'a']), '[1,"a"]');
  });
}
