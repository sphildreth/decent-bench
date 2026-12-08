import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../../app/app_metadata.dart';
import '../../workspace/domain/data_masking.dart';
import 'import_models.dart';
import 'import_transforms.dart';

/// Maximum number of bytes hashed to fingerprint an import source.
///
/// Hashing a whole multi-gigabyte source before every re-run would make the
/// convenience feature slower than the import itself. The header hash plus
/// size and modification time catches the realistic "the file was replaced"
/// cases. See ADR-0068.
const int kImportRecipeFingerprintBytes = 64 * 1024;

/// Fingerprint used to decide whether a recipe still matches its source.
class ImportSourceFingerprint {
  const ImportSourceFingerprint({
    required this.sizeBytes,
    required this.modifiedMilliseconds,
    required this.headerSha256,
  });

  final int sizeBytes;
  final int modifiedMilliseconds;
  final String headerSha256;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'size_bytes': sizeBytes,
      'modified_ms': modifiedMilliseconds,
      'header_sha256': headerSha256,
    };
  }

  factory ImportSourceFingerprint.fromJson(Map<String, Object?> map) {
    return ImportSourceFingerprint(
      sizeBytes: (map['size_bytes'] as num?)?.toInt() ?? -1,
      modifiedMilliseconds: (map['modified_ms'] as num?)?.toInt() ?? -1,
      headerSha256: map['header_sha256'] as String? ?? '',
    );
  }

  /// Computes a fingerprint for [path] without reading the whole file.
  static Future<ImportSourceFingerprint> compute(String path) async {
    final file = File(path);
    final stat = await file.stat();
    final handle = await file.open();
    try {
      final header = await handle.read(
        math.min(kImportRecipeFingerprintBytes, math.max(stat.size, 0)),
      );
      return ImportSourceFingerprint(
        sizeBytes: stat.size,
        modifiedMilliseconds: stat.modified.millisecondsSinceEpoch,
        headerSha256: sha256.convert(header).toString(),
      );
    } finally {
      await handle.close();
    }
  }

  bool matches(ImportSourceFingerprint other) {
    return sizeBytes == other.sizeBytes &&
        modifiedMilliseconds == other.modifiedMilliseconds &&
        headerSha256 == other.headerSha256;
  }
}

/// Why a recipe cannot be replayed right now.
class RecipeValidationIssue {
  const RecipeValidationIssue(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}

enum ImportRecipeReplayMode {
  /// Replay the serialized generic import request directly.
  generic,

  /// Reopen the matching legacy wizard with the source preselected.
  wizard,
}

/// A persisted, replayable description of one import.
///
/// The payload is the serialized [GenericImportRequest] minus preview data,
/// plus fingerprints and disclosure flags. See ADR-0068.
class ImportRecipe {
  const ImportRecipe({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    required this.replayMode,
    required this.sourcePath,
    required this.formatKey,
    required this.options,
    required this.targetPath,
    required this.importIntoExistingTarget,
    required this.replaceExistingTarget,
    required this.runQualityAfterImport,
    required this.tables,
    this.sourceFingerprint,
    this.targetSchemaFingerprint,
    this.appVersion = kDecentBenchVersion,
  });

  static const int currentVersion = 1;

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final ImportRecipeReplayMode replayMode;
  final String sourcePath;
  final ImportFormatKey formatKey;
  final GenericImportOptions options;
  final String targetPath;
  final bool importIntoExistingTarget;
  final bool replaceExistingTarget;
  final bool runQualityAfterImport;
  final List<ImportTableDraft> tables;
  final ImportSourceFingerprint? sourceFingerprint;
  final String? targetSchemaFingerprint;
  final String appVersion;

  String get defaultName => p.basename(sourcePath);

  bool get isWizard => replayMode == ImportRecipeReplayMode.wizard;

  factory ImportRecipe.fromRequest(
    GenericImportRequest request, {
    required bool runQualityAfterImport,
    String? id,
    String? name,
    ImportSourceFingerprint? sourceFingerprint,
    String? targetSchemaFingerprint,
    DateTime? now,
  }) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    return ImportRecipe(
      id: id ?? _newRecipeId(),
      name: name ?? p.basename(request.sourcePath),
      createdAt: timestamp,
      updatedAt: timestamp,
      replayMode: ImportRecipeReplayMode.generic,
      sourcePath: request.sourcePath,
      formatKey: request.formatKey,
      options: request.options,
      targetPath: request.targetPath,
      importIntoExistingTarget: request.importIntoExistingTarget,
      replaceExistingTarget: request.replaceExistingTarget,
      runQualityAfterImport: runQualityAfterImport,
      tables: <ImportTableDraft>[
        for (final table in request.tables)
          table.copyWith(previewRows: const <Map<String, Object?>>[]),
      ],
      sourceFingerprint: sourceFingerprint,
      targetSchemaFingerprint: targetSchemaFingerprint,
    );
  }

  factory ImportRecipe.forWizard({
    required String sourcePath,
    required ImportFormatKey formatKey,
    String? id,
    DateTime? now,
  }) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    return ImportRecipe(
      id: id ?? _newRecipeId(),
      name: p.basename(sourcePath),
      createdAt: timestamp,
      updatedAt: timestamp,
      replayMode: ImportRecipeReplayMode.wizard,
      sourcePath: sourcePath,
      formatKey: formatKey,
      options: defaultGenericImportOptionsFor(formatKey),
      targetPath: '',
      importIntoExistingTarget: false,
      replaceExistingTarget: false,
      runQualityAfterImport: false,
      tables: const <ImportTableDraft>[],
    );
  }

  /// Rebuilds the request that produced this recipe.
  ///
  /// A fresh job id is required because the executor keys in-flight work by it.
  GenericImportRequest toRequest({required String jobId}) {
    return GenericImportRequest(
      jobId: jobId,
      sourcePath: sourcePath,
      targetPath: targetPath,
      importIntoExistingTarget: importIntoExistingTarget,
      replaceExistingTarget: replaceExistingTarget,
      formatKey: formatKey,
      options: options,
      tables: tables,
    );
  }

  ImportRecipe copyWith({
    String? id,
    String? name,
    DateTime? updatedAt,
    ImportSourceFingerprint? sourceFingerprint,
    bool? runQualityAfterImport,
    String? targetSchemaFingerprint,
  }) {
    return ImportRecipe(
      id: id ?? this.id,
      name: name ?? this.name,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      replayMode: replayMode,
      sourcePath: sourcePath,
      formatKey: formatKey,
      options: options,
      targetPath: targetPath,
      importIntoExistingTarget: importIntoExistingTarget,
      replaceExistingTarget: replaceExistingTarget,
      runQualityAfterImport:
          runQualityAfterImport ?? this.runQualityAfterImport,
      tables: tables,
      sourceFingerprint: sourceFingerprint ?? this.sourceFingerprint,
      targetSchemaFingerprint:
          targetSchemaFingerprint ?? this.targetSchemaFingerprint,
      appVersion: appVersion,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'recipe_version': currentVersion,
      'kind': 'import',
      'id': id,
      'name': name,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'app_version': appVersion,
      'replay_mode': replayMode.name,
      'source': <String, Object?>{
        'path': sourcePath,
        'format_key': formatKey.name,
        'fingerprint': sourceFingerprint?.toJson(),
      },
      'target': <String, Object?>{
        'path': targetPath,
        'import_into_existing': importIntoExistingTarget,
        'replace_existing': replaceExistingTarget,
      },
      'options': options.toMap(),
      'tables': <Map<String, Object?>>[
        for (final table in tables)
          <String, Object?>{
            'source_id': table.sourceId,
            'source_name': table.sourceName,
            'target_name': table.targetName,
            'selected': table.selected,
            'row_count': table.rowCount,
            'description': table.description,
            'warnings': table.warnings,
            'columns': <Map<String, Object?>>[
              for (final column in table.columns) column.toMap(),
            ],
            'transform_plan': table.transformPlan.toMap(),
          },
      ],
      'run_quality_after_import': runQualityAfterImport,
      'target_schema_fingerprint': targetSchemaFingerprint,
    };
  }

  factory ImportRecipe.fromJson(Map<String, Object?> map) {
    final version = (map['recipe_version'] as num?)?.toInt();
    if (version != currentVersion) {
      throw FormatException('Unsupported recipe_version: $version.');
    }
    if (map['kind'] != 'import') {
      throw const FormatException('Recipe kind is not import.');
    }
    final source = _stringMap(map['source']);
    final target = _stringMap(map['target']);
    final formatName = source['format_key'] as String? ?? '';
    final formatKey = _formatKeyByName(formatName);
    if (formatKey == null) {
      throw FormatException('Unknown import format_key: $formatName.');
    }
    final fingerprint = source['fingerprint'];
    final replayModeName = map['replay_mode'] as String?;
    final replayMode = _replayModeByName(replayModeName);
    return ImportRecipe(
      id: map['id'] as String? ?? _newRecipeId(),
      name: map['name'] as String? ?? '',
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      updatedAt:
          DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      replayMode: replayMode ?? ImportRecipeReplayMode.generic,
      sourcePath: source['path'] as String? ?? '',
      formatKey: formatKey,
      options: GenericImportOptions.fromMap(_stringMap(map['options'])),
      targetPath: target['path'] as String? ?? '',
      importIntoExistingTarget:
          target['import_into_existing'] as bool? ?? false,
      replaceExistingTarget: target['replace_existing'] as bool? ?? false,
      runQualityAfterImport: map['run_quality_after_import'] as bool? ?? false,
      tables: ((map['tables'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map((table) => _tableDraftFromJson(_stringMap(table)))
          .toList(growable: false),
      sourceFingerprint: fingerprint is Map<Object?, Object?>
          ? ImportSourceFingerprint.fromJson(_stringMap(fingerprint))
          : null,
      targetSchemaFingerprint: map['target_schema_fingerprint'] as String?,
      appVersion: map['app_version'] as String? ?? kDecentBenchVersion,
    );
  }

  /// Validates the recipe against the filesystem.
  ///
  /// [currentSchemaFingerprint] is only compared when the recipe recorded one,
  /// which keeps recipes usable across harmless schema additions.
  Future<List<RecipeValidationIssue>> validate({
    String? currentSchemaFingerprint,
    bool checkTarget = true,
  }) async {
    final issues = <RecipeValidationIssue>[];
    if (sourcePath.trim().isEmpty) {
      issues.add(
        const RecipeValidationIssue(
          'missing_source_path',
          'The recipe does not record a source path.',
        ),
      );
      return issues;
    }
    final source = File(sourcePath);
    if (!await source.exists()) {
      issues.add(
        RecipeValidationIssue(
          'missing_source',
          'The recipe source no longer exists: $sourcePath',
        ),
      );
      return issues;
    }
    final fingerprint = sourceFingerprint;
    if (fingerprint != null) {
      final current = await ImportSourceFingerprint.compute(sourcePath);
      if (!fingerprint.matches(current)) {
        issues.add(
          RecipeValidationIssue(
            'source_changed',
            'The source file changed since the recipe was saved. Re-run the '
                'wizard to review the new shape.',
          ),
        );
      }
    }
    if (!checkTarget || replayMode == ImportRecipeReplayMode.wizard) {
      return issues;
    }
    if (targetPath.trim().isEmpty) {
      issues.add(
        const RecipeValidationIssue(
          'missing_target',
          'The recipe does not record a target database path.',
        ),
      );
      return issues;
    }
    final targetExists = await File(targetPath).exists();
    if (targetExists && !importIntoExistingTarget && !replaceExistingTarget) {
      issues.add(
        RecipeValidationIssue(
          'target_exists',
          'The target database already exists and the recipe is not allowed '
              'to replace it: $targetPath',
        ),
      );
    }
    final recordedFingerprint = targetSchemaFingerprint;
    if (targetExists &&
        recordedFingerprint != null &&
        currentSchemaFingerprint != null &&
        recordedFingerprint != currentSchemaFingerprint) {
      issues.add(
        const RecipeValidationIssue(
          'target_schema_changed',
          'The target database schema changed since the recipe was saved. '
              'Preview the import again before applying it.',
        ),
      );
    }
    return issues;
  }

  static String _newRecipeId() {
    final random = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// A persisted, replayable description of one export.
class ExportRecipe {
  const ExportRecipe({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    required this.format,
    required this.destinationPath,
    required this.sql,
    this.jsonFormat = 'json',
    this.params = const <Object?>[],
    this.delimiter = ',',
    this.includeHeaders = true,
    this.jsonPretty = false,
    this.jsonIncludeMetadata = true,
    this.rowCount,
    this.sourceDatabasePath,
    this.schemaFingerprint,
    this.maskingRules,
    this.appVersion = kDecentBenchVersion,
  });

  static const int currentVersion = 1;

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// `csv`, `json`, or `excel`.
  final String format;

  /// JSON sub-format: `json` or `ndjson`.
  final String jsonFormat;
  final String destinationPath;
  final String sql;
  final List<Object?> params;
  final String delimiter;
  final bool includeHeaders;
  final bool jsonPretty;
  final bool jsonIncludeMetadata;
  final int? rowCount;
  final String? sourceDatabasePath;
  final String? schemaFingerprint;

  /// Masking rules captured when the export was recorded.
  final MaskingRuleSet? maskingRules;
  final String appVersion;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'recipe_version': currentVersion,
      'kind': 'export',
      'id': id,
      'name': name,
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
      'app_version': appVersion,
      'format': format,
      'json_format': jsonFormat,
      'destination_path': destinationPath,
      'sql': sql,
      'params': params,
      'delimiter': delimiter,
      'include_headers': includeHeaders,
      'json_pretty': jsonPretty,
      'json_include_metadata': jsonIncludeMetadata,
      'row_count': rowCount,
      'source_database_path': sourceDatabasePath,
      'schema_fingerprint': schemaFingerprint,
      if (maskingRules != null && !maskingRules!.isEmpty)
        'masking_rules': maskingRules!.toJson(),
    };
  }

  factory ExportRecipe.fromJson(Map<String, Object?> map) {
    final version = (map['recipe_version'] as num?)?.toInt();
    if (version != currentVersion) {
      throw FormatException('Unsupported recipe_version: $version.');
    }
    if (map['kind'] != 'export') {
      throw const FormatException('Recipe kind is not export.');
    }
    return ExportRecipe(
      id: map['id'] as String? ?? ImportRecipe._newRecipeId(),
      name: map['name'] as String? ?? '',
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      updatedAt:
          DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      format: map['format'] as String? ?? 'csv',
      jsonFormat: map['json_format'] as String? ?? 'json',
      destinationPath: map['destination_path'] as String? ?? '',
      sql: map['sql'] as String? ?? '',
      params: ((map['params'] as List?) ?? const <Object?>[]).toList(),
      delimiter: map['delimiter'] as String? ?? ',',
      includeHeaders: map['include_headers'] as bool? ?? true,
      jsonPretty: map['json_pretty'] as bool? ?? false,
      jsonIncludeMetadata: map['json_include_metadata'] as bool? ?? true,
      rowCount: (map['row_count'] as num?)?.toInt(),
      sourceDatabasePath: map['source_database_path'] as String?,
      schemaFingerprint: map['schema_fingerprint'] as String?,
      maskingRules: map['masking_rules'] is Map<Object?, Object?>
          ? MaskingRuleSet.fromJson(
              (map['masking_rules']! as Map<Object?, Object?>).map(
                (key, value) => MapEntry(key.toString(), value),
              ),
            )
          : null,
      appVersion: map['app_version'] as String? ?? kDecentBenchVersion,
    );
  }

  List<RecipeValidationIssue> validate() {
    final issues = <RecipeValidationIssue>[];
    if (sql.trim().isEmpty) {
      issues.add(
        const RecipeValidationIssue(
          'missing_sql',
          'The export recipe does not record the query that produced it.',
        ),
      );
    }
    if (destinationPath.trim().isEmpty) {
      issues.add(
        const RecipeValidationIssue(
          'missing_destination',
          'The export recipe does not record a destination path.',
        ),
      );
    }
    const supportedFormats = <String>{'csv', 'json', 'excel'};
    if (!supportedFormats.contains(format)) {
      issues.add(
        RecipeValidationIssue(
          'unsupported_format',
          'The export recipe format is not supported: $format',
        ),
      );
    }
    return issues;
  }
}

/// One recipe, in the portable on-disk shape.
class RecipeDocument {
  const RecipeDocument({required this.importRecipe, required this.exportRecipe})
    : assert(
        (importRecipe == null) != (exportRecipe == null),
        'A recipe document holds exactly one recipe.',
      );

  final ImportRecipe? importRecipe;
  final ExportRecipe? exportRecipe;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'document_version': 1,
      'recipe': importRecipe?.toJson() ?? exportRecipe!.toJson(),
    };
  }

  factory RecipeDocument.fromJson(Map<String, Object?> map) {
    final version = (map['document_version'] as num?)?.toInt() ?? 1;
    if (version != 1) {
      throw FormatException('Unsupported recipe document_version: $version.');
    }
    final recipe = _stringMap(map['recipe']);
    if (recipe['kind'] == 'import') {
      return RecipeDocument(
        importRecipe: ImportRecipe.fromJson(recipe),
        exportRecipe: null,
      );
    }
    if (recipe['kind'] == 'export') {
      return RecipeDocument(
        importRecipe: null,
        exportRecipe: ExportRecipe.fromJson(recipe),
      );
    }
    throw const FormatException('Unknown recipe kind.');
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  static RecipeDocument decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Recipe document must be a JSON object.');
    }
    return RecipeDocument.fromJson(decoded);
  }
}

/// Per-workspace library of import and export recipes.
class RecipeLibrary {
  const RecipeLibrary({
    this.imports = const <ImportRecipe>[],
    this.exports = const <ExportRecipe>[],
  });

  static const int currentVersion = 1;

  final List<ImportRecipe> imports;
  final List<ExportRecipe> exports;

  static const RecipeLibrary empty = RecipeLibrary();

  ImportRecipe? importById(String id) {
    for (final recipe in imports) {
      if (recipe.id == id) {
        return recipe;
      }
    }
    return null;
  }

  ExportRecipe? exportById(String id) {
    for (final recipe in exports) {
      if (recipe.id == id) {
        return recipe;
      }
    }
    return null;
  }

  ImportRecipe? get mostRecentImport {
    if (imports.isEmpty) {
      return null;
    }
    return imports.reduce((a, b) => a.updatedAt.isAfter(b.updatedAt) ? a : b);
  }

  ExportRecipe? get mostRecentExport {
    if (exports.isEmpty) {
      return null;
    }
    return exports.reduce((a, b) => a.updatedAt.isAfter(b.updatedAt) ? a : b);
  }

  RecipeLibrary upsertImport(ImportRecipe recipe) {
    final next = <ImportRecipe>[
      for (final existing in imports)
        if (existing.id != recipe.id) existing,
      recipe,
    ];
    return RecipeLibrary(imports: next, exports: exports);
  }

  RecipeLibrary upsertExport(ExportRecipe recipe) {
    final next = <ExportRecipe>[
      for (final existing in exports)
        if (existing.id != recipe.id) existing,
      recipe,
    ];
    return RecipeLibrary(imports: imports, exports: next);
  }

  RecipeLibrary removeImport(String id) {
    return RecipeLibrary(
      imports: imports
          .where((recipe) => recipe.id != id)
          .toList(growable: false),
      exports: exports,
    );
  }

  RecipeLibrary removeExport(String id) {
    return RecipeLibrary(
      imports: imports,
      exports: exports
          .where((recipe) => recipe.id != id)
          .toList(growable: false),
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'library_version': currentVersion,
      'imports': <Map<String, Object?>>[
        for (final recipe in imports) recipe.toJson(),
      ],
      'exports': <Map<String, Object?>>[
        for (final recipe in exports) recipe.toJson(),
      ],
    };
  }

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory RecipeLibrary.fromJson(Map<String, Object?> map) {
    final version = (map['library_version'] as num?)?.toInt() ?? 1;
    if (version != currentVersion) {
      throw FormatException('Unsupported library_version: $version.');
    }
    return RecipeLibrary(
      imports: ((map['imports'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map((item) => ImportRecipe.fromJson(_stringMap(item)))
          .toList(growable: false),
      exports: ((map['exports'] as List?) ?? const <Object?>[])
          .cast<Map<Object?, Object?>>()
          .map((item) => ExportRecipe.fromJson(_stringMap(item)))
          .toList(growable: false),
    );
  }

  static RecipeLibrary decode(String source) {
    final decoded = jsonDecode(source);
    if (decoded is! Map<String, Object?>) {
      throw const FormatException('Recipe library must be a JSON object.');
    }
    return RecipeLibrary.fromJson(decoded);
  }
}

ImportTableDraft _tableDraftFromJson(Map<String, Object?> map) {
  return ImportTableDraft(
    sourceId: map['source_id'] as String? ?? '',
    sourceName: map['source_name'] as String? ?? '',
    targetName: map['target_name'] as String? ?? '',
    selected: map['selected'] as bool? ?? true,
    rowCount: (map['row_count'] as num?)?.toInt() ?? 0,
    columns: ((map['columns'] as List?) ?? const <Object?>[])
        .cast<Map<Object?, Object?>>()
        .map((column) => ImportColumnDraft.fromMap(_stringMap(column)))
        .toList(growable: false),
    previewRows: const <Map<String, Object?>>[],
    description: map['description'] as String?,
    warnings: ((map['warnings'] as List?) ?? const <Object?>[]).cast<String>(),
    transformPlan: map['transform_plan'] is Map<Object?, Object?>
        ? ImportTransformPlan.fromMap(_stringMap(map['transform_plan']))
        : const ImportTransformPlan(),
  );
}

ImportFormatKey? _formatKeyByName(String name) {
  for (final value in ImportFormatKey.values) {
    if (value.name == name) {
      return value;
    }
  }
  return null;
}

ImportRecipeReplayMode? _replayModeByName(String? name) {
  for (final value in ImportRecipeReplayMode.values) {
    if (value.name == name) {
      return value;
    }
  }
  return null;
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
