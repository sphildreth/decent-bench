import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/recipe_models.dart';

/// Persistence boundary for per-workspace import/export recipes.
abstract class RecipeLibraryStore {
  Future<RecipeLibrary> load(String databasePath);

  Future<void> save(String databasePath, RecipeLibrary library);

  Future<RecipeLibrary> loadFromFile(String path);

  Future<void> saveToFile(String path, RecipeLibrary library);

  Future<void> saveRecipeDocument(String path, RecipeDocument document);

  Future<RecipeDocument> loadRecipeDocument(String path);

  String describeLocation(String databasePath);
}

/// File-backed library stored next to the workspace state file.
///
/// The directory and file keying mirror the saved-query library so both live in
/// the same workspace state directory and survive database renames the same
/// way.
class FileRecipeLibraryStore implements RecipeLibraryStore {
  FileRecipeLibraryStore({this._rootOverride});

  final Directory? _rootOverride;

  @override
  Future<RecipeLibrary> load(String databasePath) async {
    final file = _resolveFile(databasePath);
    if (!await file.exists()) {
      return RecipeLibrary.empty;
    }
    return RecipeLibrary.decode(await file.readAsString());
  }

  @override
  Future<void> save(String databasePath, RecipeLibrary library) {
    return saveToFile(_resolveFile(databasePath).path, library);
  }

  @override
  Future<RecipeLibrary> loadFromFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return RecipeLibrary.empty;
    }
    return RecipeLibrary.decode(await file.readAsString());
  }

  @override
  Future<void> saveToFile(String path, RecipeLibrary library) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(library.encode());
  }

  @override
  Future<RecipeDocument> loadRecipeDocument(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      throw FormatException('Recipe file not found: $path');
    }
    return RecipeDocument.decode(await file.readAsString());
  }

  @override
  Future<void> saveRecipeDocument(String path, RecipeDocument document) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(document.encode());
  }

  @override
  String describeLocation(String databasePath) =>
      _resolveFile(databasePath).path;

  File _resolveFile(String databasePath) {
    final root = _rootOverride ?? _defaultRootDirectory();
    final encoded = base64Url
        .encode(utf8.encode(databasePath))
        .replaceAll('=', '');
    return File(p.join(root.path, '$encoded-recipes.json'));
  }

  Directory _defaultRootDirectory() {
    return Directory(AppSupportPaths.resolveWorkspaceStateDirectoryPath());
  }
}
