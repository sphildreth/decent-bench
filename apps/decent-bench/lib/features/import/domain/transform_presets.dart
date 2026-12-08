import 'dart:convert';

import 'import_transforms.dart';

/// A reusable, named transform plan for a table shape.
///
/// Presets are user-level so the same cleanup can be applied to the next file
/// with the same headers, and they deliberately store the same
/// [ImportTransformPlan] shape that recipes and headless plans use.
class TransformPreset {
  const TransformPreset({
    required this.id,
    required this.name,
    required this.plan,
    required this.createdAt,
    required this.updatedAt,
    this.description,
  });

  static const int currentVersion = 1;

  final String id;
  final String name;
  final String? description;
  final ImportTransformPlan plan;
  final DateTime createdAt;
  final DateTime updatedAt;

  TransformPreset copyWith({
    String? id,
    String? name,
    String? description,
    ImportTransformPlan? plan,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return TransformPreset(
      id: id ?? this.id,
      name: name ?? this.name,
      description: description ?? this.description,
      plan: plan ?? this.plan,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'preset_version': currentVersion,
      'id': id,
      'name': name,
      'description': description,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
      'plan': plan.toMap(),
    };
  }

  factory TransformPreset.fromJson(Map<String, Object?> map) {
    final created = DateTime.tryParse(map['created_at'] as String? ?? '');
    final updated = DateTime.tryParse(map['updated_at'] as String? ?? '');
    return TransformPreset(
      id: (map['id'] as String?)?.trim() ?? '',
      name: (map['name'] as String?)?.trim() ?? '',
      description: map['description'] as String?,
      plan: map['plan'] is Map<Object?, Object?>
          ? ImportTransformPlan.fromMap(
              (map['plan']! as Map<Object?, Object?>).map(
                (key, value) => MapEntry(key.toString(), value),
              ),
            )
          : const ImportTransformPlan(),
      createdAt: created ?? DateTime.now().toUtc(),
      updatedAt: updated ?? created ?? DateTime.now().toUtc(),
    );
  }
}

class TransformPresetLibrary {
  const TransformPresetLibrary({this.presets = const <TransformPreset>[]});

  static const int currentVersion = 1;

  static const TransformPresetLibrary empty = TransformPresetLibrary();

  final List<TransformPreset> presets;

  TransformPreset? byId(String id) {
    for (final preset in presets) {
      if (preset.id == id) {
        return preset;
      }
    }
    return null;
  }

  TransformPresetLibrary upsert(TransformPreset preset) {
    return TransformPresetLibrary(
      presets: <TransformPreset>[
        for (final existing in presets)
          if (existing.id != preset.id) existing,
        preset,
      ],
    );
  }

  TransformPresetLibrary remove(String id) {
    return TransformPresetLibrary(
      presets: presets
          .where((preset) => preset.id != id)
          .toList(growable: false),
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'library_version': currentVersion,
      'presets': <Map<String, Object?>>[
        for (final preset in presets) preset.toJson(),
      ],
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory TransformPresetLibrary.fromJson(Map<String, Object?> map) {
    final version = (map['library_version'] as num?)?.toInt() ?? 1;
    if (version != currentVersion) {
      throw FormatException('Unsupported library_version: $version.');
    }
    return TransformPresetLibrary(
      presets: ((map['presets'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map(
            (preset) => TransformPreset.fromJson(
              preset.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where((preset) => preset.id.isNotEmpty && preset.name.isNotEmpty)
          .toList(growable: false),
    );
  }

  static TransformPresetLibrary decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException(
        'Transform preset library must be an object.',
      );
    }
    return TransformPresetLibrary.fromJson(decoded);
  }
}
