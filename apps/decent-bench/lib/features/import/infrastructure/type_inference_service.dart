import 'dart:convert';
import 'dart:typed_data';

import '../domain/import_models.dart';
import '../domain/import_type_inference.dart';
import '../domain/import_type_profiles.dart';
import '../../workspace/domain/workspace_models.dart';

class TypeInferenceService {
  const TypeInferenceService();

  List<ImportColumnDraft> inferColumns(
    List<Map<String, Object?>> rows,
    Iterable<String> orderedKeys,
  ) {
    final columns = <ImportColumnDraft>[];
    for (final key in orderedKeys) {
      final values = rows.map((row) => row[key]).toList(growable: false);
      final containsNulls = values.any((value) => value == null);
      final inference = inferColumnType(values, columnName: key);
      columns.add(
        ImportColumnDraft(
          sourceName: key,
          targetName: sanitizeIdentifier(key, fallbackPrefix: 'column'),
          inferredTargetType: inference.targetType,
          targetType: inference.defaultTargetType,
          containsNulls: containsNulls,
          inferenceReason: inference.reason,
          inferenceConfidence: inference.confidence,
          inferenceSuggestions: inference.suggestions,
        ),
      );
    }
    return columns;
  }

  /// Applies a saved [profile] to the wizard's current columns.
  ///
  /// Matching is case-insensitive and only changes the target type; the
  /// original inferred type and confidence stay visible so the user can see
  /// what the profile overrode.
  List<ImportColumnDraft> applyTypeProfile({
    required Iterable<ImportColumnDraft> columns,
    required ImportTypeProfile profile,
  }) {
    return columns
        .map((column) {
          final targetType = profile.targetTypeFor(column.sourceName);
          if (targetType == null) {
            return column;
          }
          return column.copyWith(
            targetType: targetType,
            inferenceReason:
                'Profile "${profile.name}" set $targetType for '
                '${column.sourceName}.',
          );
        })
        .toList(growable: false);
  }

  /// Explains the recommended target type for one source column.
  ImportTypeInference inferColumnType(
    Iterable<Object?> values, {
    String? columnName,
  }) {
    final nonNull = values
        .where((value) => value != null)
        .toList(growable: false);
    if (nonNull.isEmpty) {
      return const ImportTypeInference(
        targetType: 'TEXT',
        confidence: 0.3,
        reason: 'No non-null values; defaulting to TEXT.',
        kind: 'empty',
      );
    }
    if (_allValuesAreBooleans(nonNull, columnName: columnName)) {
      return const ImportTypeInference(
        targetType: 'BOOLEAN',
        confidence: 0.95,
        reason: 'All values look like booleans.',
        kind: 'boolean',
      );
    }
    if (nonNull.every(_isUuidLike)) {
      return const ImportTypeInference(
        targetType: 'UUID',
        confidence: 0.95,
        reason: 'All values are UUID-shaped.',
        kind: 'uuid',
      );
    }
    if (nonNull.every(_isGeoWktLike)) {
      return const ImportTypeInference(
        targetType: 'TEXT',
        confidence: 0.7,
        reason:
            'Values look like WKT geometry; kept as TEXT unless you choose a '
            'spatial target type.',
        kind: 'geo',
        suggestions: <String>['WKT'],
      );
    }
    if (nonNull.every(_isGeoJsonLike)) {
      return const ImportTypeInference(
        targetType: 'TEXT',
        confidence: 0.7,
        reason:
            'Values look like GeoJSON; kept as TEXT unless you choose a '
            'spatial target type.',
        kind: 'geo',
        suggestions: <String>['GeoJSON'],
      );
    }
    if (_looksLikeEmailColumnName(columnName)) {
      return const ImportTypeInference(
        targetType: 'TEXT',
        confidence: 0.85,
        reason: 'Email-like column name; keeping addresses as TEXT.',
        kind: 'email',
      );
    }
    if (_looksLikePhoneColumnName(columnName)) {
      return const ImportTypeInference(
        targetType: 'TEXT',
        confidence: 0.8,
        reason: 'Phone-like column name; keeping numbers as TEXT.',
        kind: 'phone',
      );
    }
    if (_looksLikePostalColumnName(columnName)) {
      return const ImportTypeInference(
        targetType: 'TEXT',
        confidence: 0.8,
        reason: 'Postal-code column; keeping codes as TEXT.',
        kind: 'postal',
      );
    }
    if (nonNull.every(_isCurrencyValue)) {
      final scale = _currencyScale(nonNull);
      return ImportTypeInference(
        targetType: 'DECIMAL(18,$scale)',
        confidence: 0.9,
        reason: 'All values carry a currency marker or accounting notation.',
        kind: 'currency',
      );
    }
    if (nonNull.every(_isIsoDateOnly)) {
      return const ImportTypeInference(
        targetType: 'DATE',
        confidence: 0.9,
        reason: 'All values are ISO date-only strings.',
        kind: 'date',
      );
    }
    if (_shouldAttemptTimestampInference(nonNull, columnName: columnName) &&
        nonNull.every(
          (value) => _isTimestampLike(
            value,
            allowEpoch: _looksLikeTemporalColumnName(columnName),
          ),
        )) {
      return const ImportTypeInference(
        targetType: 'TIMESTAMP',
        confidence: 0.9,
        reason: 'All values are date/time or epoch-shaped.',
        kind: 'timestamp',
      );
    }
    if (nonNull.every(_isIntegerLike)) {
      if (nonNull.any(_hasLeadingZeroString)) {
        return const ImportTypeInference(
          targetType: 'TEXT',
          confidence: 0.8,
          reason: 'Integer-looking values have leading zeros; keeping TEXT.',
          kind: 'text',
        );
      }
      return const ImportTypeInference(
        targetType: 'INTEGER',
        confidence: 0.95,
        reason: 'All values are integers.',
        kind: 'integer',
      );
    }
    if (_allValuesAreDecimals(nonNull, columnName: columnName)) {
      return const ImportTypeInference(
        targetType: 'DECIMAL(18,6)',
        confidence: 0.85,
        reason: 'Monetary/decimal column name and fixed-point values.',
        kind: 'decimal',
      );
    }
    if (nonNull.every(_isDoubleLike)) {
      return const ImportTypeInference(
        targetType: 'FLOAT64',
        confidence: 0.8,
        reason: 'All values parse as floating-point numbers.',
        kind: 'float',
      );
    }
    final enumLabels = _enumLabels(nonNull, columnName: columnName);
    if (enumLabels != null) {
      return ImportTypeInference(
        targetType: 'ENUM(${enumLabels.map(_quoteEnumLabel).join(',')})',
        confidence: 0.6,
        reason: 'Low-cardinality categorical column.',
        kind: 'enum',
        suggestions: enumLabels,
      );
    }
    if (nonNull.every((value) => value is Uint8List)) {
      return const ImportTypeInference(
        targetType: 'BLOB',
        confidence: 0.95,
        reason: 'All values are binary.',
        kind: 'blob',
      );
    }
    return const ImportTypeInference(
      targetType: 'TEXT',
      confidence: 0.4,
      reason: 'Mixed or free-form values; TEXT is the safe default.',
      kind: 'text',
    );
  }

  String inferTargetType(Iterable<Object?> values, {String? columnName}) {
    return inferColumnType(values, columnName: columnName).defaultTargetType;
  }

  Object? coerceValue(Object? value, String targetType) {
    if (value == null) {
      return null;
    }
    if (targetType == 'TEXT') {
      if (value is Uint8List) {
        return formatCellValue(value);
      }
      if (value is List || value is Map) {
        return jsonEncode(value);
      }
      return '$value';
    }
    if (targetType == 'BOOLEAN') {
      return _coerceBooleanValue(value);
    }
    if (targetType == 'INTEGER') {
      if (value is int) {
        return value;
      }
      if (value is num) {
        return value.toInt();
      }
      if (value is String) {
        return int.tryParse(value.trim()) ?? value;
      }
      return value;
    }
    if (targetType == 'FLOAT64') {
      return _tryParseFloat64Value(value) ?? value;
    }
    if (targetType == 'BLOB') {
      if (value is Uint8List) {
        return value;
      }
      if (value is String) {
        return Uint8List.fromList(value.codeUnits);
      }
      return Uint8List.fromList(utf8.encode('$value'));
    }
    if (targetType == 'TIMESTAMP') {
      if (value is DateTime) {
        return value.toUtc();
      }
      return _tryParseTimestampValue(value, allowEpoch: true) ?? value;
    }
    if (_isDateTargetType(targetType)) {
      return _coerceDateValue(value);
    }
    if (_isEnumTargetType(targetType)) {
      return value is String ? value : '$value';
    }
    if (isDecimalTargetType(targetType)) {
      if (value is num) {
        return value.toString();
      }
      final currency = _parseCurrencyDecimal(value);
      if (currency != null) {
        return currency;
      }
      return '$value';
    }
    if (isUuidTargetType(targetType)) {
      if (value is Uint8List) {
        return value;
      }
      if (value is String) {
        return uuidBytesFromString(value);
      }
      return uuidBytesFromString('$value');
    }
    return value;
  }

  String sanitizeIdentifier(String raw, {required String fallbackPrefix}) {
    final trimmed = raw.trim();
    final normalized = trimmed
        .replaceAll(RegExp(r'[^A-Za-z0-9_]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (normalized.isEmpty) {
      return '${fallbackPrefix}_1';
    }
    final startsWithDigit = RegExp(r'^[0-9]').hasMatch(normalized);
    return startsWithDigit ? '${fallbackPrefix}_$normalized' : normalized;
  }

  List<String> distinctTargetNames(
    Iterable<String> rawNames, {
    required String fallbackPrefix,
  }) {
    final used = <String>{};
    final result = <String>[];
    for (final rawName in rawNames) {
      final base = sanitizeIdentifier(rawName, fallbackPrefix: fallbackPrefix);
      var candidate = base;
      var suffix = 2;
      while (used.contains(candidate)) {
        candidate = '${base}_$suffix';
        suffix++;
      }
      used.add(candidate);
      result.add(candidate);
    }
    return result;
  }

  static final RegExp _wktPattern = RegExp(
    r'^(POINT|LINESTRING|POLYGON|MULTIPOINT|MULTILINESTRING|MULTIPOLYGON|'
    r'GEOMETRYCOLLECTION)\s*(Z|M|ZM)?\s*\(',
    caseSensitive: false,
  );

  bool _isGeoWktLike(Object? value) {
    if (value is! String) {
      return false;
    }
    final trimmed = value.trim();
    return trimmed.isNotEmpty && _wktPattern.hasMatch(trimmed);
  }

  bool _isGeoJsonLike(Object? value) {
    if (value is Map) {
      final type = value['type'];
      return type is String &&
          (value.containsKey('coordinates') || value.containsKey('geometries'));
    }
    if (value is! String) {
      return false;
    }
    final trimmed = value.trim();
    if (!trimmed.startsWith('{')) {
      return false;
    }
    return RegExp(
      r'"type"\s*:\s*"(Point|LineString|Polygon|MultiPoint|MultiLineString|'
      r'MultiPolygon|GeometryCollection)"',
    ).hasMatch(trimmed);
  }

  bool _looksLikeEmailColumnName(String? columnName) {
    return _hasNameToken(columnName, const <String>[
      'email',
      'email_address',
      'e_mail',
      'mail',
    ]);
  }

  bool _looksLikePhoneColumnName(String? columnName) {
    return _hasNameToken(columnName, const <String>[
      'phone',
      'phone_number',
      'mobile',
      'cell',
      'tel',
      'telephone',
      'fax',
    ]);
  }

  bool _looksLikePostalColumnName(String? columnName) {
    return _hasNameToken(columnName, const <String>[
      'zip',
      'zipcode',
      'zip_code',
      'postal',
      'postal_code',
      'postcode',
    ]);
  }

  bool _hasNameToken(String? columnName, List<String> tokens) {
    final normalized = (columnName ?? '').trim().toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9]+'),
      '_',
    );
    if (normalized.isEmpty) {
      return false;
    }
    final padded = '_${normalized}_';
    return tokens.any((token) => padded.contains('_${token}_'));
  }

  bool _isCurrencyValue(Object? value) {
    if (value is num) {
      return false;
    }
    return _parseCurrencyDecimal(value) != null;
  }

  bool _hasCurrencyMarker(Object? value) {
    if (value is! String) {
      return false;
    }
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    if (RegExp(r'[$€£¥₹₽₩]').hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(
      r'\b(USD|EUR|GBP|JPY|CAD|AUD|CHF|CNY|INR|BRL|MXN|NZD|SEK|NOK|DKK|'
      r'ZAR|HKD|SGD)\b',
      caseSensitive: false,
    ).hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'^\(.*\)$').hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'[0-9],[0-9]{3}').hasMatch(trimmed)) {
      return true;
    }
    return RegExp(r'[0-9]-$').hasMatch(trimmed);
  }

  /// Normalizes a currency-looking value to a plain decimal string.
  ///
  /// Returns `null` for anything that is not currency-shaped so a plain
  /// number never silently changes its meaning. Handles symbols, ISO codes,
  /// accounting parentheses, trailing minus, and thousands/decimal separators.
  String? _parseCurrencyDecimal(Object? value) {
    if (value is num) {
      return value.toString();
    }
    if (value is! String) {
      return null;
    }
    if (!_hasCurrencyMarker(value)) {
      return null;
    }
    var text = value.trim();
    var negative = false;
    if (text.startsWith('(') && text.endsWith(')')) {
      negative = true;
      text = text.substring(1, text.length - 1);
    }
    if (text.endsWith('-')) {
      negative = true;
      text = text.substring(0, text.length - 1);
    }
    if (text.startsWith('-')) {
      negative = true;
      text = text.substring(1);
    }
    text = text
        .replaceAll(RegExp(r'[$€£¥₹₽₩]'), '')
        .replaceAll(
          RegExp(
            r'\b(USD|EUR|GBP|JPY|CAD|AUD|CHF|CNY|INR|BRL|MXN|NZD|SEK|NOK|'
            r'DKK|ZAR|HKD|SGD)\b',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+'), '');
    if (text.isEmpty) {
      return null;
    }
    final lastComma = text.lastIndexOf(',');
    final lastDot = text.lastIndexOf('.');
    if (lastComma >= 0 && lastDot >= 0) {
      if (lastComma > lastDot) {
        // European style: 1.234,56
        text = text.replaceAll('.', '').replaceAll(',', '.');
      } else {
        // US style: 1,234.56
        text = text.replaceAll(',', '');
      }
    } else if (lastComma >= 0) {
      final fraction = text.substring(lastComma + 1);
      if (RegExp(r'^\d+,\d{3}$').hasMatch(text) && fraction.length == 3) {
        text = text.replaceAll(',', '');
      } else {
        text = text.replaceAll(',', '.');
      }
    }
    if (!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(text)) {
      return null;
    }
    if (double.tryParse(text) == null) {
      return null;
    }
    return '${negative ? '-' : ''}$text';
  }

  int _currencyScale(List<Object?> values) {
    var maxFraction = 0;
    for (final value in values) {
      final parsed = _parseCurrencyDecimal(value);
      if (parsed == null) {
        continue;
      }
      final dot = parsed.indexOf('.');
      final fraction = dot < 0 ? 0 : parsed.length - dot - 1;
      if (fraction > maxFraction) {
        maxFraction = fraction;
      }
    }
    return maxFraction <= 2 ? 2 : 6;
  }

  bool _isIsoDateOnly(Object? value) {
    if (value is! String) {
      return false;
    }
    final trimmed = value.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) {
      return false;
    }
    return DateTime.tryParse(trimmed) != null;
  }

  List<String>? _enumLabels(List<Object?> values, {String? columnName}) {
    if (!values.every((value) => value is String)) {
      return null;
    }
    final strings = values
        .map((value) => (value as String).trim())
        .toList(growable: false);
    if (strings.any((value) => value.isEmpty || value.length > 64)) {
      return null;
    }
    if (strings.any((value) => RegExp(r'[{}<>]').hasMatch(value))) {
      return null;
    }
    final distinct = strings.toSet();
    if (distinct.length < 2 || distinct.length > 12) {
      return null;
    }
    final ratio = distinct.length / strings.length;
    if (_looksLikeCategoricalColumnName(columnName)) {
      if (strings.length >= 4 && ratio <= 0.8) {
        return distinct.toList(growable: false)..sort();
      }
      return null;
    }
    final tokenLike = distinct.every(
      (value) => RegExp(r'^[a-z][a-z0-9_-]*$').hasMatch(value),
    );
    if (tokenLike && strings.length >= 50 && ratio <= 0.05) {
      return distinct.toList(growable: false)..sort();
    }
    return null;
  }

  bool _looksLikeCategoricalColumnName(String? columnName) {
    return _hasNameToken(columnName, const <String>[
      'status',
      'state',
      'type',
      'category',
      'kind',
      'level',
      'role',
      'priority',
      'severity',
      'stage',
      'mode',
      'channel',
      'segment',
    ]);
  }

  String _quoteEnumLabel(String label) {
    return "'${label.replaceAll("'", "''")}'";
  }

  bool _isDateTargetType(String targetType) =>
      targetType.trim().toUpperCase() == 'DATE';

  bool _isEnumTargetType(String targetType) =>
      targetType.trim().toUpperCase().startsWith('ENUM');

  Object? _coerceDateValue(Object? value) {
    if (value is DateTime) {
      return _formatIsoDate(value);
    }
    if (value is String) {
      final trimmed = value.trim();
      if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(trimmed)) {
        final parsed = DateTime.tryParse(trimmed);
        return parsed == null ? trimmed : _formatIsoDate(parsed);
      }
    }
    return value;
  }

  String _formatIsoDate(DateTime value) {
    final utc = value.toUtc();
    final month = utc.month.toString().padLeft(2, '0');
    final day = utc.day.toString().padLeft(2, '0');
    return '${utc.year.toString().padLeft(4, '0')}-$month-$day';
  }

  bool _allValuesAreBooleans(List<Object?> values, {String? columnName}) {
    if (values.isEmpty) {
      return false;
    }
    if (!values.every((value) => _normalizedBooleanToken(value) != null)) {
      return false;
    }

    final numericOnly = values.every(_isNumericBooleanValue);
    if (!numericOnly) {
      return true;
    }

    if (_looksLikeBooleanColumnName(columnName)) {
      return true;
    }

    return values
            .map(_normalizedBooleanToken)
            .whereType<String>()
            .toSet()
            .length >
        1;
  }

  bool _isIntegerLike(Object? value) {
    if (value is int) {
      return true;
    }
    if (value is double) {
      return value == value.roundToDouble();
    }
    return value is String && int.tryParse(value.trim()) != null;
  }

  bool _hasLeadingZeroString(Object? value) {
    if (value is! String) {
      return false;
    }
    final trimmed = value.trim();
    return trimmed.length > 1 && trimmed.startsWith('0');
  }

  bool _isDoubleLike(Object? value) {
    return _tryParseFloat64Value(value) != null;
  }

  bool _allValuesAreDecimals(List<Object?> values, {String? columnName}) {
    if (!_looksLikeDecimalColumnName(columnName) || values.isEmpty) {
      return false;
    }
    return values.every(_isFixedPrecisionDecimalLike) &&
        values.any(_hasDecimalPoint);
  }

  bool _shouldAttemptTimestampInference(
    List<Object?> values, {
    String? columnName,
  }) {
    if (_looksLikeTemporalColumnName(columnName)) {
      return true;
    }
    return values.any(_hasExplicitTemporalShape);
  }

  bool _isTimestampLike(Object? value, {required bool allowEpoch}) {
    return _tryParseTimestampValue(value, allowEpoch: allowEpoch) != null;
  }

  bool _hasExplicitTemporalShape(Object? value) {
    if (value is DateTime) {
      return true;
    }
    if (value is! String) {
      return false;
    }
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    return RegExp(r'^\d{4}-\d{1,2}-\d{1,2}(?:[ T]|$)').hasMatch(trimmed) ||
        RegExp(r'^\d{1,2}\/\d{1,2}\/\d{4}(?:[ T]|$)').hasMatch(trimmed) ||
        RegExp(r'^\d{1,2}\.\d{1,2}\.\d{4}(?:[ T]|$)').hasMatch(trimmed) ||
        RegExp(r'^\d{1,2}:\d{2}(?::\d{2}(?:\.\d{1,6})?)?$').hasMatch(trimmed);
  }

  bool _isFixedPrecisionDecimalLike(Object? value) {
    if (value is num) {
      final asDouble = value.toDouble();
      return asDouble.isFinite;
    }
    if (value is! String) {
      return false;
    }
    final trimmed = value.trim();
    return RegExp(r'^-?\d+(?:\.\d+)?$').hasMatch(trimmed);
  }

  bool _hasDecimalPoint(Object? value) {
    if (value is num) {
      return value is double || value.toString().contains('.');
    }
    return value is String && value.contains('.');
  }

  double? _tryParseFloat64Value(Object? value) {
    if (value is num) {
      return value.toDouble();
    }
    if (value is! String) {
      return null;
    }
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    switch (trimmed.toLowerCase()) {
      case 'inf':
      case '+inf':
      case 'infinity':
      case '+infinity':
        return double.infinity;
      case '-inf':
      case '-infinity':
        return double.negativeInfinity;
      case 'nan':
      case '#num!':
        return double.nan;
    }
    return double.tryParse(trimmed);
  }

  Object? _coerceBooleanValue(Object? value) {
    final normalized = _normalizedBooleanToken(value);
    return switch (normalized) {
      'true' => true,
      'false' => false,
      _ => value,
    };
  }

  String? _normalizedBooleanToken(Object? value) {
    if (value is bool) {
      return value ? 'true' : 'false';
    }
    if (value is int) {
      if (value == 1) {
        return 'true';
      }
      if (value == 0) {
        return 'false';
      }
      return null;
    }
    if (value is double && value == value.roundToDouble()) {
      return _normalizedBooleanToken(value.toInt());
    }
    if (value is! String) {
      return null;
    }
    return switch (value.trim().toLowerCase()) {
      'true' ||
      't' ||
      '1' ||
      'yes' ||
      'y' ||
      'on' ||
      'enabled' ||
      'active' => 'true',
      'false' ||
      'f' ||
      '0' ||
      'no' ||
      'n' ||
      'off' ||
      'disabled' ||
      'inactive' => 'false',
      _ => null,
    };
  }

  bool _isNumericBooleanValue(Object? value) {
    if (value is int) {
      return value == 0 || value == 1;
    }
    if (value is double && value == value.roundToDouble()) {
      return value == 0 || value == 1;
    }
    if (value is! String) {
      return false;
    }
    return value.trim() == '0' || value.trim() == '1';
  }

  DateTime? _tryParseTimestampValue(Object? value, {required bool allowEpoch}) {
    if (value is DateTime) {
      return value.toUtc();
    }
    if (value is int) {
      return allowEpoch ? _tryParseEpochTimestamp(value) : null;
    }
    if (value is double && value == value.roundToDouble()) {
      return allowEpoch ? _tryParseEpochTimestamp(value.toInt()) : null;
    }
    if (value is! String) {
      return null;
    }

    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    final parsed = DateTime.tryParse(trimmed);
    if (parsed != null) {
      return parsed.toUtc();
    }

    final slashParsed = _tryParseSlashDateTime(trimmed);
    if (slashParsed != null) {
      return slashParsed;
    }

    final dotParsed = _tryParseDotDateTime(trimmed);
    if (dotParsed != null) {
      return dotParsed;
    }

    final timeOnlyParsed = _tryParseTimeOnlyDateTime(trimmed);
    if (timeOnlyParsed != null) {
      return timeOnlyParsed;
    }

    if (!allowEpoch) {
      return null;
    }
    final asInteger = int.tryParse(trimmed);
    if (asInteger == null) {
      return null;
    }
    return _tryParseEpochTimestamp(asInteger);
  }

  DateTime? _tryParseTimeOnlyDateTime(String value) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2})(?:\.(\d{1,6}))?)?$')
        .firstMatch(value);
    if (match == null) {
      return null;
    }
    final microsRaw = match.group(4) ?? '';
    final micros = microsRaw.isEmpty
        ? 0
        : int.parse(microsRaw.padRight(6, '0').substring(0, 6));
    return _buildUtcTimestamp(
      year: 0,
      month: 1,
      day: 1,
      hour: int.parse(match.group(1)!),
      minute: int.parse(match.group(2)!),
      second: int.tryParse(match.group(3) ?? '0') ?? 0,
      microsecond: micros,
    );
  }

  DateTime? _tryParseSlashDateTime(String value) {
    final match = RegExp(
      r'^(\d{1,2})\/(\d{1,2})\/(\d{4})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
    ).firstMatch(value);
    if (match == null) {
      return null;
    }
    return _buildUtcTimestamp(
      year: int.parse(match.group(3)!),
      month: int.parse(match.group(1)!),
      day: int.parse(match.group(2)!),
      hour: int.tryParse(match.group(4) ?? '0') ?? 0,
      minute: int.tryParse(match.group(5) ?? '0') ?? 0,
      second: int.tryParse(match.group(6) ?? '0') ?? 0,
    );
  }

  DateTime? _tryParseDotDateTime(String value) {
    final match = RegExp(
      r'^(\d{1,2})\.(\d{1,2})\.(\d{4})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
    ).firstMatch(value);
    if (match == null) {
      return null;
    }
    return _buildUtcTimestamp(
      year: int.parse(match.group(3)!),
      month: int.parse(match.group(2)!),
      day: int.parse(match.group(1)!),
      hour: int.tryParse(match.group(4) ?? '0') ?? 0,
      minute: int.tryParse(match.group(5) ?? '0') ?? 0,
      second: int.tryParse(match.group(6) ?? '0') ?? 0,
    );
  }

  DateTime? _buildUtcTimestamp({
    required int year,
    required int month,
    required int day,
    int hour = 0,
    int minute = 0,
    int second = 0,
    int microsecond = 0,
  }) {
    try {
      final parsed = DateTime.utc(
        year,
        month,
        day,
        hour,
        minute,
        second,
        0,
        microsecond,
      );
      if (parsed.year != year ||
          parsed.month != month ||
          parsed.day != day ||
          parsed.hour != hour ||
          parsed.minute != minute ||
          parsed.second != second ||
          parsed.microsecond != microsecond) {
        return null;
      }
      return parsed;
    } catch (_) {
      return null;
    }
  }

  DateTime? _tryParseEpochTimestamp(int value) {
    if (value >= 0 && value <= 4102444800) {
      return DateTime.fromMillisecondsSinceEpoch(value * 1000, isUtc: true);
    }
    if (value >= 0 && value <= 4102444800000) {
      return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
    }
    return null;
  }

  bool _looksLikeTemporalColumnName(String? columnName) {
    if (columnName == null) {
      return false;
    }
    final normalized = columnName.trim().toLowerCase();
    return RegExp(r'(^|_)(date|time|datetime|timestamp|epoch)(_|$)|_at$')
        .hasMatch(normalized);
  }

  bool _looksLikeBooleanColumnName(String? columnName) {
    if (columnName == null) {
      return false;
    }
    final normalized = columnName.trim().toLowerCase();
    return RegExp(
      r'(^is_|^has_|(^|_)(bool|boolean|flag|enabled|disabled|active|inactive)(_|$))',
    ).hasMatch(normalized);
  }

  bool _looksLikeDecimalColumnName(String? columnName) {
    if (columnName == null) {
      return false;
    }
    return RegExp(r'(^|_)(decimal|numeric)(_|$)')
        .hasMatch(columnName.trim().toLowerCase());
  }

  bool _isUuidLike(Object? value) {
    if (value is! String) {
      return false;
    }
    return RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(value.trim());
  }
}
