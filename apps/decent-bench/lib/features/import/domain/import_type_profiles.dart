import 'dart:convert';

/// A reusable, named set of column-name to target-type rules.
///
/// Profiles are deliberately advisory: applying one updates the wizard's
/// target types but never bypasses the preview, warnings, or the user's final
/// confirmation. See ADR-0073.
class ImportTypeProfileRule {
  const ImportTypeProfileRule({
    required this.columnPattern,
    required this.targetType,
    this.priority = 0,
    this.note,
  });

  /// Case-insensitive glob matched against the source column name.
  ///
  /// `*` matches any run of characters; every other character is literal.
  /// An exact pattern (no `*`) is the common case for "reuse this shape".
  final String columnPattern;

  /// Target type written to the wizard, for example `TEXT` or `DECIMAL(18,2)`.
  final String targetType;

  /// Higher priority rules win when more than one pattern matches.
  final int priority;

  final String? note;

  bool matches(String columnName) {
    final pattern = columnPattern.trim();
    if (pattern.isEmpty) {
      return false;
    }
    final candidate = columnName.trim();
    if (candidate.isEmpty) {
      return false;
    }
    if (!pattern.contains('*')) {
      return pattern.toLowerCase() == candidate.toLowerCase();
    }
    final buffer = StringBuffer('^');
    for (final char in pattern.split('')) {
      if (char == '*') {
        buffer.write('.*');
      } else {
        buffer.write(RegExp.escape(char));
      }
    }
    buffer.write(r'$');
    return RegExp(buffer.toString(), caseSensitive: false).hasMatch(candidate);
  }

  ImportTypeProfileRule copyWith({
    String? columnPattern,
    String? targetType,
    int? priority,
    String? note,
  }) {
    return ImportTypeProfileRule(
      columnPattern: columnPattern ?? this.columnPattern,
      targetType: targetType ?? this.targetType,
      priority: priority ?? this.priority,
      note: note ?? this.note,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'column_pattern': columnPattern,
      'target_type': targetType,
      'priority': priority,
      'note': note,
    };
  }

  factory ImportTypeProfileRule.fromJson(Map<String, Object?> map) {
    return ImportTypeProfileRule(
      columnPattern: (map['column_pattern'] as String?)?.trim() ?? '',
      targetType: (map['target_type'] as String?)?.trim() ?? 'TEXT',
      priority: (map['priority'] as num?)?.toInt() ?? 0,
      note: map['note'] as String?,
    );
  }
}

/// One reusable set of [ImportTypeProfileRule]s.
class ImportTypeProfile {
  const ImportTypeProfile({
    required this.id,
    required this.name,
    required this.rules,
    required this.createdAt,
    required this.updatedAt,
    this.description,
  });

  static const int currentVersion = 1;

  final String id;
  final String name;
  final List<ImportTypeProfileRule> rules;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? description;

  /// Target type selected by the highest-priority matching rule, if any.
  String? targetTypeFor(String columnName) {
    final ordered = [...rules]
      ..sort((a, b) => b.priority.compareTo(a.priority));
    for (final rule in ordered) {
      if (rule.matches(columnName)) {
        return rule.targetType;
      }
    }
    return null;
  }

  ImportTypeProfile copyWith({
    String? id,
    String? name,
    List<ImportTypeProfileRule>? rules,
    DateTime? createdAt,
    DateTime? updatedAt,
    String? description,
  }) {
    return ImportTypeProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      rules: rules ?? this.rules,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      description: description ?? this.description,
    );
  }

  ImportTypeProfile normalized() {
    final trimmedName = name.trim();
    return copyWith(
      id: id.trim(),
      name: trimmedName.isEmpty ? 'Untitled profile' : trimmedName,
      rules: [
        for (final rule in rules)
          if (rule.columnPattern.trim().isNotEmpty &&
              rule.targetType.trim().isNotEmpty)
            rule,
      ],
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'profile_version': currentVersion,
      'id': id,
      'name': name,
      'description': description,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'rules': <Map<String, Object?>>[for (final rule in rules) rule.toJson()],
    };
  }

  factory ImportTypeProfile.fromJson(Map<String, Object?> map) {
    final created = DateTime.tryParse(map['created_at'] as String? ?? '');
    final updated = DateTime.tryParse(map['updated_at'] as String? ?? '');
    return ImportTypeProfile(
      id: (map['id'] as String?)?.trim() ?? '',
      name: (map['name'] as String?)?.trim() ?? '',
      description: map['description'] as String?,
      createdAt: created ?? DateTime.now().toUtc(),
      updatedAt: updated ?? created ?? DateTime.now().toUtc(),
      rules: ((map['rules'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map((rule) => ImportTypeProfileRule.fromJson(_stringMap(rule)))
          .where(
            (rule) =>
                rule.columnPattern.isNotEmpty && rule.targetType.isNotEmpty,
          )
          .toList(growable: false),
    );
  }
}

/// File-level envelope for the user's reusable type profiles.
class ImportTypeProfileLibrary {
  const ImportTypeProfileLibrary({this.profiles = const <ImportTypeProfile>[]});

  static const int currentVersion = 1;

  static const ImportTypeProfileLibrary empty = ImportTypeProfileLibrary();

  final List<ImportTypeProfile> profiles;

  ImportTypeProfile? byId(String id) {
    for (final profile in profiles) {
      if (profile.id == id) {
        return profile;
      }
    }
    return null;
  }

  ImportTypeProfileLibrary upsert(ImportTypeProfile profile) {
    final normalized = profile.normalized();
    return ImportTypeProfileLibrary(
      profiles: <ImportTypeProfile>[
        for (final existing in profiles)
          if (existing.id != normalized.id) existing,
        normalized,
      ],
    );
  }

  ImportTypeProfileLibrary remove(String id) {
    return ImportTypeProfileLibrary(
      profiles: profiles
          .where((profile) => profile.id != id)
          .toList(growable: false),
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'library_version': currentVersion,
      'profiles': <Map<String, Object?>>[
        for (final profile in profiles) profile.toJson(),
      ],
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory ImportTypeProfileLibrary.fromJson(Map<String, Object?> map) {
    final version = (map['library_version'] as num?)?.toInt() ?? 1;
    if (version != currentVersion) {
      throw FormatException('Unsupported library_version: $version.');
    }
    return ImportTypeProfileLibrary(
      profiles: ((map['profiles'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map((profile) => ImportTypeProfile.fromJson(_stringMap(profile)))
          .toList(growable: false),
    );
  }

  static ImportTypeProfileLibrary decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'Type profile library must be a JSON object.',
      );
    }
    return ImportTypeProfileLibrary.fromJson(decoded);
  }
}

Map<String, Object?> _stringMap(Object? value) {
  if (value is Map<String, Object?>) {
    return value;
  }
  if (value is Map<Object?, Object?>) {
    return value.map((key, value) => MapEntry(key.toString(), value));
  }
  return const <String, Object?>{};
}
