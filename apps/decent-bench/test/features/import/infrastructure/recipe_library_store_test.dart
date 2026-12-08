import 'dart:io';

import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/domain/recipe_models.dart';
import 'package:decent_bench/features/import/infrastructure/recipe_library_store.dart';
import 'package:flutter_test/flutter_test.dart';

ImportRecipe _importRecipe(String id, {String name = 'Import'}) {
  final now = DateTime.utc(2026, 12, 8);
  return ImportRecipe(
    id: id,
    name: name,
    createdAt: now,
    updatedAt: now,
    replayMode: ImportRecipeReplayMode.generic,
    sourcePath: '/tmp/source.csv',
    formatKey: ImportFormatKey.csv,
    options: const GenericImportOptions(),
    targetPath: '/tmp/target.ddb',
    importIntoExistingTarget: false,
    replaceExistingTarget: true,
    runQualityAfterImport: false,
    tables: const <ImportTableDraft>[],
  );
}

ExportRecipe _exportRecipe(String id) {
  final now = DateTime.utc(2026, 12, 8);
  return ExportRecipe(
    id: id,
    name: 'Export',
    createdAt: now,
    updatedAt: now,
    format: 'csv',
    destinationPath: '/tmp/out.csv',
    sql: 'SELECT 1',
  );
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('recipe-store-');
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('round-trips a per-workspace library', () async {
    final store = FileRecipeLibraryStore(rootOverride: root);
    final library = RecipeLibrary.empty
        .upsertImport(_importRecipe('import-1'))
        .upsertExport(_exportRecipe('export-1'));

    await store.save('/tmp/workspace.ddb', library);
    final restored = await store.load('/tmp/workspace.ddb');

    expect(restored.imports.single.id, 'import-1');
    expect(restored.exports.single.id, 'export-1');
    expect(
      await File(store.describeLocation('/tmp/workspace.ddb')).exists(),
      isTrue,
    );
  });

  test('keeps libraries isolated per database path', () async {
    final store = FileRecipeLibraryStore(rootOverride: root);
    await store.save(
      '/tmp/one.ddb',
      RecipeLibrary.empty.upsertImport(_importRecipe('import-one')),
    );
    await store.save(
      '/tmp/two.ddb',
      RecipeLibrary.empty.upsertImport(_importRecipe('import-two')),
    );

    expect((await store.load('/tmp/one.ddb')).imports.single.id, 'import-one');
    expect((await store.load('/tmp/two.ddb')).imports.single.id, 'import-two');
  });

  test('returns an empty library for an unknown workspace', () async {
    final store = FileRecipeLibraryStore(rootOverride: root);
    final library = await store.load('/tmp/unknown.ddb');
    expect(library.imports, isEmpty);
    expect(library.exports, isEmpty);
  });

  test('round-trips a portable single-recipe document', () async {
    final store = FileRecipeLibraryStore(rootOverride: root);
    final path = '${root.path}/shared-recipe.json';
    await store.saveRecipeDocument(
      path,
      RecipeDocument(importRecipe: _importRecipe('shared'), exportRecipe: null),
    );
    final restored = await store.loadRecipeDocument(path);
    expect(restored.importRecipe!.id, 'shared');
    expect(restored.exportRecipe, isNull);
  });
}
