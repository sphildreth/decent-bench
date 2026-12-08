/// Shared, deterministic data-masking engine for import (BEN-67) and export
/// (BEN-75).
///
/// A single [MaskingRuleSet] is serialized into the import/export profile and
/// applied by both paths, so a value masked on import and a value masked on
/// export use the same kinds, options, and salt. Keeping one rule-set schema
/// also means the audit/describe output shown in the import preview matches
/// what the export preview reports.
///
/// Masking here is **irreversible**: once a rule is applied, the original value
/// cannot be recovered from the output. `redact` with a replacement is also
/// irreversible — the replacement carries no information about the original.
/// `hash` and `pseudonymize` are deterministic keyed digests intended for
/// correlation, not encryption; low-entropy inputs can be brute-forced, so use
/// a long, secret salt when that matters.
///
/// Everything in this file is pure and deterministic (no randomness, no clock,
/// no I/O), so results are stable across calls, isolates, and machines for the
/// same rule set. `null` input always maps to `null` for every kind.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'native_type_models.dart';

/// How a [MaskingRule] replaces a value.
enum MaskingKind { redact, hash, pseudonymize, partial, email, name, phone }

/// Options shared by every [MaskingKind].
///
/// Only the options relevant to a kind are read; the rest are ignored. For
/// example [replacement] is used by [MaskingKind.redact] (and as the fallback
/// when a value cannot be masked by another kind), while [keepPrefix] and
/// [keepSuffix] are only read by [MaskingKind.partial].
class MaskingOptions {
  const MaskingOptions({
    this.replacement = '***',
    this.salt = '',
    this.keepPrefix = 0,
    this.keepSuffix = 0,
    this.hashAlgorithm = defaultHashAlgorithm,
  });

  /// The only algorithm currently available (from `package:crypto`).
  static const String defaultHashAlgorithm = 'sha256';

  /// Text substituted for redacted values and for values a kind cannot mask.
  final String replacement;

  /// Key material prepended to the masked value before hashing.
  ///
  /// An empty salt is allowed (the hash is then unkeyed), but is weaker: equal
  /// values across databases produce equal outputs. See [MaskingRule.hashUsesSalt].
  final String salt;

  /// How many leading characters [MaskingKind.partial] keeps.
  final int keepPrefix;

  /// How many trailing characters [MaskingKind.partial] keeps.
  final int keepSuffix;

  /// Digest algorithm used by [MaskingKind.hash] and [MaskingKind.pseudonymize].
  final String hashAlgorithm;

  bool get usesSalt => salt.isNotEmpty;

  /// Validation errors for this options object, independent of the rule kind.
  String? get validationError {
    if (keepPrefix < 0) {
      return 'keepPrefix must be >= 0.';
    }
    if (keepSuffix < 0) {
      return 'keepSuffix must be >= 0.';
    }
    return null;
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'replacement': replacement,
      'salt': salt,
      'keepPrefix': keepPrefix,
      'keepSuffix': keepSuffix,
      'hashAlgorithm': hashAlgorithm,
    };
  }

  factory MaskingOptions.fromJson(Map<String, Object?> map) {
    return MaskingOptions(
      replacement: map['replacement'] as String? ?? '***',
      salt: map['salt'] as String? ?? '',
      keepPrefix: (map['keepPrefix'] as num?)?.toInt() ?? 0,
      keepSuffix: (map['keepSuffix'] as num?)?.toInt() ?? 0,
      hashAlgorithm:
          map['hashAlgorithm'] as String? ??
          MaskingOptions.defaultHashAlgorithm,
    );
  }
}

/// One column-level masking instruction.
class MaskingRule {
  const MaskingRule({
    required this.column,
    required this.kind,
    this.options = const MaskingOptions(),
  });

  final String column;
  final MaskingKind kind;
  final MaskingOptions options;

  /// Every masking kind is destructive, so a rule can never be reversed.
  bool get isIrreversible => true;

  /// True when this rule hashes and a non-empty salt is configured.
  ///
  /// An empty salt is permitted for hash/pseudonymize, but then the digest is
  /// unkeyed and identical values map to identical output everywhere.
  bool get hashUsesSalt {
    return (kind == MaskingKind.hash || kind == MaskingKind.pseudonymize) &&
        options.salt.isNotEmpty;
  }

  /// A human-readable validation error, or `null` when the rule is valid.
  String? get validationError {
    if (column.trim().isEmpty) {
      return 'column must not be empty.';
    }
    final optionError = options.validationError;
    if (optionError != null) {
      return '$column: $optionError';
    }
    if (kind == MaskingKind.hash || kind == MaskingKind.pseudonymize) {
      final algorithm = options.hashAlgorithm.trim().toLowerCase();
      if (algorithm.isEmpty) {
        return '$column: hashAlgorithm must not be empty.';
      }
      if (algorithm != MaskingOptions.defaultHashAlgorithm) {
        return '$column: unsupported hashAlgorithm `${options.hashAlgorithm}` '
            '(only ${MaskingOptions.defaultHashAlgorithm} is supported).';
      }
    }
    return null;
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'column': column,
      'kind': kind.name,
      'options': options.toJson(),
    };
  }

  factory MaskingRule.fromJson(Map<String, Object?> map) {
    final column = map['column'] as String? ?? '';
    if (column.trim().isEmpty) {
      throw const FormatException('Masking rule column must not be empty.');
    }
    final kindName = map['kind'] as String? ?? '';
    final kind = _maskingKindByName(kindName);
    if (kind == null) {
      throw FormatException('Unsupported masking kind: `$kindName`.');
    }
    final optionsValue = map['options'];
    final options = optionsValue is Map
        ? MaskingOptions.fromJson(_stringMap(optionsValue))
        : const MaskingOptions();
    return MaskingRule(column: column, kind: kind, options: options);
  }
}

/// An ordered, versioned collection of [MaskingRule]s keyed by column.
///
/// The set is immutable: [add] and [remove] return new sets. Adding a rule for
/// a column that already has one replaces it.
class MaskingRuleSet {
  const MaskingRuleSet({
    this.version = currentVersion,
    this.rules = const <MaskingRule>[],
  });

  static const int currentVersion = 1;

  static const MaskingRuleSet empty = MaskingRuleSet();

  final int version;
  final List<MaskingRule> rules;

  bool get isEmpty => rules.isEmpty;

  /// Masking is destructive, so any populated rule set is irreversible.
  bool get isIrreversible => rules.isNotEmpty;

  bool get isValid => validationErrors.isEmpty;

  /// Structural/semantic problems with the set as a whole or any of its rules.
  ///
  /// Empty salt is deliberately *not* an error (see [MaskingRule.hashUsesSalt]).
  List<String> get validationErrors {
    final errors = <String>[];
    if (version != currentVersion) {
      errors.add('Unsupported masking rule set version: $version.');
    }
    final seenColumns = <String>{};
    for (final rule in rules) {
      final error = rule.validationError;
      if (error != null) {
        errors.add(error);
      }
      if (!seenColumns.add(rule.column)) {
        errors.add('Duplicate masking rule for column `${rule.column}`.');
      }
    }
    return errors;
  }

  MaskingRule? byColumn(String column) {
    for (final rule in rules) {
      if (rule.column == column) {
        return rule;
      }
    }
    return null;
  }

  /// Returns a new set with [rule] added or replacing the rule for its column.
  MaskingRuleSet add(MaskingRule rule) {
    final error = rule.validationError;
    if (error != null) {
      throw ArgumentError.value(rule, 'rule', error);
    }
    return MaskingRuleSet(
      version: version,
      rules: <MaskingRule>[
        for (final existing in rules)
          if (existing.column != rule.column) existing,
        rule,
      ],
    );
  }

  /// Returns a new set without the rule for [column] (unchanged when absent).
  MaskingRuleSet remove(String column) {
    final remaining = <MaskingRule>[
      for (final rule in rules)
        if (rule.column != column) rule,
    ];
    if (remaining.length == rules.length) {
      return this;
    }
    return MaskingRuleSet(version: version, rules: remaining);
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'version': version,
      'rules': <Map<String, Object?>>[for (final rule in rules) rule.toJson()],
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory MaskingRuleSet.fromJson(Map<String, Object?> map) {
    final version = (map['version'] as num?)?.toInt() ?? currentVersion;
    if (version != currentVersion) {
      throw FormatException('Unsupported masking rule set version: $version.');
    }
    final rawRules = map['rules'];
    if (rawRules != null && rawRules is! List) {
      throw const FormatException('Masking rule set `rules` must be a list.');
    }
    final rules = <MaskingRule>[];
    for (final rawRule in (rawRules as List?) ?? const <Object?>[]) {
      if (rawRule is! Map) {
        throw const FormatException('Each masking rule must be an object.');
      }
      rules.add(MaskingRule.fromJson(_stringMap(rawRule)));
    }
    return MaskingRuleSet(version: version, rules: rules);
  }

  /// Parses a JSON object produced by [encode].
  static MaskingRuleSet decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Masking rule set must be a JSON object.');
    }
    return MaskingRuleSet.fromJson(decoded);
  }
}

/// One row of a masking audit/preview summary.
class MaskingAuditEntry {
  const MaskingAuditEntry({
    required this.column,
    required this.kind,
    required this.algorithm,
    required this.saltUsed,
    required this.irreversible,
  });

  final String column;
  final MaskingKind kind;

  /// Algorithm identifier suitable for provenance, e.g. `sha256`.
  final String algorithm;

  /// Whether a non-empty salt participates; the salt itself is never exposed.
  final bool saltUsed;

  final bool irreversible;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'column': column,
      'kind': kind.name,
      'algorithm': algorithm,
      'saltUsed': saltUsed,
      'irreversible': irreversible,
    };
  }
}

/// Applies [rule] to [value], returning the masked value.
///
/// Pure and deterministic: the same rule and value always produce the same
/// result. `null` stays `null` for every kind. Non-string values use
/// `formatCellValue` where the kind needs text (hash, pseudonymize, partial);
/// kinds that only make sense for text (email, name, phone) fall back to
/// [MaskingOptions.replacement].
Object? applyMaskingRule(MaskingRule rule, Object? value) {
  if (value == null) {
    return null;
  }
  final options = rule.options;
  return switch (rule.kind) {
    MaskingKind.redact => options.replacement,
    MaskingKind.hash => '${_hashAlgorithm(options)}:${_digest(options, value)}',
    MaskingKind.pseudonymize =>
      'MASKED-${_digest(options, value).substring(0, 8)}',
    MaskingKind.partial => _maskPartial(options, value),
    MaskingKind.email => _maskEmail(options, value),
    MaskingKind.name => _maskName(options, value),
    MaskingKind.phone => _maskPhone(options, value),
  };
}

/// Applies the matching rule in [set] to each column of [row].
///
/// Columns without a rule, and rules whose column is absent from [row], are
/// left untouched. [row] itself is never mutated; a new map is returned.
Map<String, Object?> applyMaskingRuleSet(
  MaskingRuleSet set,
  Map<String, Object?> row,
) {
  final masked = <String, Object?>{...row};
  for (final rule in set.rules) {
    if (!masked.containsKey(rule.column)) {
      continue;
    }
    masked[rule.column] = applyMaskingRule(rule, masked[rule.column]);
  }
  return masked;
}

/// Builds a preview/provenance summary for the rules that touch [columns].
///
/// Rules are reported in [MaskingRuleSet.rules] order and filtered to the
/// columns present in [columns]. The salt is never included, only whether it
/// was used.
List<MaskingAuditEntry> describeMasking(
  MaskingRuleSet set,
  Iterable<String> columns,
) {
  final selected = columns.toSet();
  return <MaskingAuditEntry>[
    for (final rule in set.rules)
      if (selected.contains(rule.column))
        MaskingAuditEntry(
          column: rule.column,
          kind: rule.kind,
          algorithm: _algorithmFor(rule),
          saltUsed: rule.hashUsesSalt,
          irreversible: rule.isIrreversible,
        ),
  ];
}

String _algorithmFor(MaskingRule rule) {
  return switch (rule.kind) {
    MaskingKind.redact => 'redact',
    MaskingKind.hash ||
    MaskingKind.pseudonymize => _hashAlgorithm(rule.options),
    MaskingKind.partial => 'partial',
    MaskingKind.email => 'email',
    MaskingKind.name => 'name',
    MaskingKind.phone => 'phone',
  };
}

String _hashAlgorithm(MaskingOptions options) {
  final algorithm = options.hashAlgorithm.trim().toLowerCase();
  if (algorithm != MaskingOptions.defaultHashAlgorithm) {
    throw ArgumentError.value(
      options.hashAlgorithm,
      'hashAlgorithm',
      'Only ${MaskingOptions.defaultHashAlgorithm} is supported.',
    );
  }
  return algorithm;
}

String _digest(MaskingOptions options, Object value) {
  final source = value is String ? value : formatCellValue(value);
  return sha256.convert(utf8.encode('${options.salt}$source')).toString();
}

String _maskPartial(MaskingOptions options, Object value) {
  final source = value is String ? value : formatCellValue(value);
  if (source.isEmpty) {
    return source;
  }
  final length = source.length;
  final prefix = _clampCount(options.keepPrefix, length);
  final suffix = _clampCount(options.keepSuffix, length);
  if (prefix + suffix >= length) {
    // Revealing the whole value would leak it; mask everything instead.
    return '*' * length;
  }
  final masked = '*' * (length - prefix - suffix);
  final suffixText = suffix == 0 ? '' : source.substring(length - suffix);
  return '${source.substring(0, prefix)}$masked$suffixText';
}

final RegExp _emailPattern = RegExp(
  r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@"
  r'[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?'
  r'(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$',
);

String _maskEmail(MaskingOptions options, Object value) {
  if (value is! String || !_emailPattern.hasMatch(value)) {
    return options.replacement;
  }
  final at = value.indexOf('@');
  final local = value.substring(0, at);
  final domain = value.substring(at + 1);
  return '${local.substring(0, 1)}***@$domain';
}

String _maskName(MaskingOptions options, Object value) {
  if (value is! String) {
    return options.replacement;
  }
  final words = value
      .trim()
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList(growable: false);
  if (words.isEmpty) {
    return options.replacement;
  }
  return words.map((word) => '${word.substring(0, 1)}***').join(' ');
}

String _maskPhone(MaskingOptions options, Object value) {
  if (value is! String) {
    return options.replacement;
  }
  final digits = value.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) {
    return options.replacement;
  }
  if (digits.length == 1) {
    // Only one digit survives; do not invent a second one.
    return '***-**-*$digits';
  }
  return '***-**-${digits.substring(digits.length - 2)}';
}

int _clampCount(int value, int length) {
  if (value <= 0) {
    return 0;
  }
  return value >= length ? length : value;
}

MaskingKind? _maskingKindByName(String name) {
  for (final kind in MaskingKind.values) {
    if (kind.name == name) {
      return kind;
    }
  }
  return null;
}

Map<String, Object?> _stringMap(Map<Object?, Object?> value) {
  return value.map((key, value) => MapEntry('$key', value));
}
