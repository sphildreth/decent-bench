import 'dart:convert';

import 'query_contract_models.dart';

/// One problem found while validating a parameter set against a query contract.
class ParameterSetIssue {
  const ParameterSetIssue(this.message, {this.parameterName, this.position});

  final String message;
  final String? parameterName;
  final int? position;

  @override
  String toString() =>
      parameterName == null ? message : '$parameterName: $message';
}

List<Object?> decodeParameterSetValues(String rawJson) {
  if (rawJson.trim().isEmpty) {
    return const <Object?>[];
  }
  final decoded = jsonDecode(rawJson);
  if (decoded is! List) {
    throw const FormatException(
      'Parameter values must be a JSON array such as [1, "alice"].',
    );
  }
  return decoded.cast<Object?>();
}

String encodeParameterSetValues(List<Object?> values) {
  return jsonEncode(values);
}

/// Validates a saved parameter set against the query's typed contract.
///
/// The validator is intentionally stricter than the run path: a saved set is
/// meant to be reused later, so a count or type mismatch should be reported
/// when the set is saved or applied, not only when the query finally runs.
List<ParameterSetIssue> validateParameterSetJson(
  String rawJson,
  List<QueryParameterContract> contracts,
) {
  final List<Object?> values;
  try {
    values = decodeParameterSetValues(rawJson);
  } on FormatException catch (error) {
    return <ParameterSetIssue>[ParameterSetIssue(error.message)];
  }
  final issues = <ParameterSetIssue>[];
  if (contracts.isEmpty) {
    if (values.isNotEmpty) {
      issues.add(
        const ParameterSetIssue(
          'This query does not declare parameters, but the set contains values.',
        ),
      );
    }
    return issues;
  }
  if (values.length != contracts.length) {
    issues.add(
      ParameterSetIssue(
        'Expected ${contracts.length} parameter value(s), got ${values.length}.',
      ),
    );
  }
  for (var index = 0; index < contracts.length; index++) {
    final contract = contracts[index];
    final value = index < values.length ? values[index] : null;
    if (value == null) {
      if (contract.nullable == false) {
        issues.add(
          ParameterSetIssue(
            'A value is required.',
            parameterName: contract.name,
            position: index + 1,
          ),
        );
      }
      continue;
    }
    final problem = _valueProblem(value, contract);
    if (problem != null) {
      issues.add(
        ParameterSetIssue(
          problem,
          parameterName: contract.name,
          position: index + 1,
        ),
      );
    }
  }
  return issues;
}

String? _valueProblem(Object value, QueryParameterContract contract) {
  final base = _baseType(contract.displayType);
  switch (base) {
    case 'INTEGER':
    case 'BIGINT':
    case 'INT':
    case 'INT64':
      if (value is int) {
        return null;
      }
      if (value is double && value == value.roundToDouble()) {
        return null;
      }
      return 'Expected an integer.';
    case 'FLOAT':
    case 'FLOAT64':
    case 'DOUBLE':
    case 'REAL':
    case 'DECIMAL':
    case 'NUMERIC':
      return value is num ? null : 'Expected a number.';
    case 'BOOLEAN':
    case 'BOOL':
      return value is bool ? null : 'Expected true or false.';
    case 'TEXT':
    case 'VARCHAR':
    case 'CHAR':
    case 'STRING':
      return value is String ? null : 'Expected text.';
    case 'UUID':
      return value is String && _uuidPattern.hasMatch(value.trim())
          ? null
          : 'Expected a UUID string.';
    case 'DATE':
      return value is String && _datePattern.hasMatch(value.trim())
          ? null
          : 'Expected an ISO date such as 2026-12-08.';
    case 'TIME':
      return value is String && _timePattern.hasMatch(value.trim())
          ? null
          : 'Expected a time such as 09:30:00.';
    case 'TIMESTAMP':
    case 'TIMESTAMPTZ':
      if (value is String && DateTime.tryParse(value.trim()) != null) {
        return null;
      }
      return 'Expected an ISO timestamp.';
    case 'BLOB':
    case 'BYTES':
      return value is String ? null : 'Expected base64 text.';
    default:
      return null;
  }
}

String _baseType(String typeName) {
  final trimmed = typeName.trim().toUpperCase();
  final match = RegExp(r'^[A-Z][A-Z0-9_]*').firstMatch(trimmed);
  return match?.group(0) ?? '';
}

final RegExp _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);
final RegExp _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
final RegExp _timePattern = RegExp(r'^\d{1,2}:\d{2}(?::\d{2})?$');
