import 'dart:io';

import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/domain/import_transforms.dart';
import 'package:decent_bench/features/import/domain/recipe_models.dart';
import 'package:decent_bench/features/workspace/domain/data_masking.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

GenericImportRequest _sampleRequest({
  required String sourcePath,
  required String targetPath,
}) {
  return GenericImportRequest(
    jobId: 'job-1',
    sourcePath: sourcePath,
    targetPath: targetPath,
    importIntoExistingTarget: false,
    replaceExistingTarget: true,
    formatKey: ImportFormatKey.csv,
    options: const GenericImportOptions(headerRow: false, delimiter: ';'),
    tables: <ImportTableDraft>[
      ImportTableDraft(
        sourceId: 'primary_table',
        sourceName: 'Sheet1',
        targetName: 'people',
        selected: true,
        rowCount: 2,
        columns: const <ImportColumnDraft>[
          ImportColumnDraft(
            sourceName: 'id',
            targetName: 'person_id',
            inferredTargetType: 'INT64',
            targetType: 'INT64',
            containsNulls: false,
          ),
        ],
        previewRows: const <Map<String, Object?>>[
          <String, Object?>{'id': 1},
          <String, Object?>{'id': 2},
        ],
        transformPlan: const ImportTransformPlan(columnOrder: <String>['id']),
      ),
    ],
  );
}

void main() {
  group('ImportRecipe', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('recipe-model-');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('round-trips a request without preview rows', () async {
      final source = p.join(tempDir.path, 'people.csv');
      await File(source).writeAsString('id\n1\n2\n');
      final request = _sampleRequest(
        sourcePath: source,
        targetPath: p.join(tempDir.path, 'people.ddb'),
      );
      final fingerprint = await ImportSourceFingerprint.compute(source);

      final recipe = ImportRecipe.fromRequest(
        request,
        runQualityAfterImport: true,
        sourceFingerprint: fingerprint,
        name: 'People import',
      );
      final restored = ImportRecipe.fromJson(recipe.toJson());

      expect(restored.name, 'People import');
      expect(restored.formatKey, ImportFormatKey.csv);
      expect(restored.options.delimiter, ';');
      expect(restored.options.headerRow, isFalse);
      expect(restored.runQualityAfterImport, isTrue);
      expect(restored.tables.single.previewRows, isEmpty);
      expect(restored.tables.single.columns.single.targetName, 'person_id');
      expect(restored.tables.single.transformPlan.columnOrder, <String>['id']);
      expect(restored.sourceFingerprint!.sizeBytes, fingerprint.sizeBytes);

      final replay = restored.toRequest(jobId: 'job-2');
      expect(replay.jobId, 'job-2');
      expect(replay.sourcePath, source);
      expect(replay.targetPath, request.targetPath);
      expect(replay.replaceExistingTarget, isTrue);
      expect(replay.selectedTables.single.targetName, 'people');
    });

    test('rejects an unsupported recipe version', () {
      final recipe = ImportRecipe.fromRequest(
        _sampleRequest(
          sourcePath: '/tmp/source.csv',
          targetPath: '/tmp/target.ddb',
        ),
        runQualityAfterImport: false,
      );
      final json = recipe.toJson()..['recipe_version'] = 99;
      expect(
        () => ImportRecipe.fromJson(json),
        throwsA(isA<FormatException>()),
      );
    });

    test('validates missing and changed sources', () async {
      final source = p.join(tempDir.path, 'source.csv');
      await File(source).writeAsString('id\n1\n');
      final target = p.join(tempDir.path, 'target.ddb');
      final fingerprint = await ImportSourceFingerprint.compute(source);
      final recipe = ImportRecipe.fromRequest(
        _sampleRequest(sourcePath: source, targetPath: target),
        runQualityAfterImport: false,
        sourceFingerprint: fingerprint,
      );

      expect(await recipe.validate(currentSchemaFingerprint: null), isEmpty);

      await File(source).writeAsString('id\n1\n2\n3\n');
      final changed = await recipe.validate(currentSchemaFingerprint: null);
      expect(changed.map((issue) => issue.code), contains('source_changed'));

      await File(source).delete();
      final missing = await recipe.validate(currentSchemaFingerprint: null);
      expect(missing.map((issue) => issue.code), contains('missing_source'));
    });

    test('refuses an existing target when replacement is disabled', () async {
      final source = p.join(tempDir.path, 'source.csv');
      final target = p.join(tempDir.path, 'target.ddb');
      await File(source).writeAsString('id\n1\n');
      await File(target).writeAsString('existing');
      final request = GenericImportRequest(
        jobId: 'job-1',
        sourcePath: source,
        targetPath: target,
        importIntoExistingTarget: false,
        replaceExistingTarget: false,
        formatKey: ImportFormatKey.csv,
        options: const GenericImportOptions(),
        tables: _sampleRequest(sourcePath: source, targetPath: target).tables,
      );
      final recipe = ImportRecipe.fromRequest(
        request,
        runQualityAfterImport: false,
      );
      final issues = await recipe.validate();
      expect(issues.map((issue) => issue.code), contains('target_exists'));
    });
  });

  group('ExportRecipe', () {
    test('round-trips and validates fields', () {
      final now = DateTime.utc(2026, 12, 8, 12);
      final recipe = ExportRecipe(
        id: 'export-1',
        name: 'Monthly sales',
        createdAt: now,
        updatedAt: now,
        format: 'json',
        jsonFormat: 'ndjson',
        destinationPath: '/tmp/sales.ndjson',
        sql: 'SELECT * FROM sales',
        params: const <Object?>[1, 'x'],
        jsonPretty: true,
        maskingRules: const MaskingRuleSet(
          rules: <MaskingRule>[
            MaskingRule(
              column: 'email',
              kind: MaskingKind.hash,
              options: MaskingOptions(salt: 's3cret'),
            ),
          ],
        ),
      );
      final restored = ExportRecipe.fromJson(recipe.toJson());
      expect(restored.jsonFormat, 'ndjson');
      expect(restored.maskingRules!.rules.single.column, 'email');
      expect(restored.maskingRules!.rules.single.kind, MaskingKind.hash);
      expect(restored.params, <Object?>[1, 'x']);
      expect(restored.destinationPath, '/tmp/sales.ndjson');
      expect(restored.validate(), isEmpty);

      final broken = ExportRecipe.fromJson(
        recipe.toJson()
          ..['sql'] = ''
          ..['destination_path'] = ''
          ..['format'] = 'xml',
      );
      expect(broken.validate().map((issue) => issue.code).toSet(), <String>{
        'missing_sql',
        'missing_destination',
        'unsupported_format',
      });
    });
  });

  group('RecipeLibrary', () {
    test('upserts by id and reports the most recent recipe', () {
      final now = DateTime.utc(2026, 12, 8, 12);
      final first = ImportRecipe.fromRequest(
        _sampleRequest(sourcePath: '/tmp/a.csv', targetPath: '/tmp/a.ddb'),
        runQualityAfterImport: false,
        id: 'import-a',
        now: now,
      );
      final newer = ImportRecipe.fromRequest(
        _sampleRequest(sourcePath: '/tmp/b.csv', targetPath: '/tmp/b.ddb'),
        runQualityAfterImport: false,
        id: 'import-b',
        now: now.add(const Duration(minutes: 1)),
      );

      var library = RecipeLibrary.empty.upsertImport(first);
      library = library.upsertImport(newer);
      expect(library.imports, hasLength(2));
      expect(library.mostRecentImport!.id, 'import-b');

      final updated = newer.copyWith(
        name: 'Renamed',
        updatedAt: now.subtract(const Duration(minutes: 5)),
      );
      library = library.upsertImport(updated);
      expect(library.imports, hasLength(2));
      expect(library.importById('import-b')!.name, 'Renamed');
      expect(library.mostRecentImport!.id, 'import-a');

      final decoded = RecipeLibrary.decode(library.encode());
      expect(decoded.imports, hasLength(2));
    });

    test('round-trips a portable recipe document', () {
      final recipe = ExportRecipe(
        id: 'export-1',
        name: 'CSV export',
        createdAt: DateTime.utc(2026, 12, 8),
        updatedAt: DateTime.utc(2026, 12, 8),
        format: 'csv',
        destinationPath: '/tmp/out.csv',
        sql: 'SELECT 1',
      );
      final decoded = RecipeDocument.decode(
        RecipeDocument(importRecipe: null, exportRecipe: recipe).encode(),
      );
      expect(decoded.exportRecipe!.sql, 'SELECT 1');
      expect(decoded.importRecipe, isNull);
    });
  });
}
