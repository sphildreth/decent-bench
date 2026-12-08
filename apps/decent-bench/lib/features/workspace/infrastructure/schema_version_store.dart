import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/schema_evolution_models.dart';

/// Persistence boundary for recorded schema versions.
abstract class SchemaVersionStore {
  Future<SchemaVersionLibrary> load(String databasePath);

  Future<void> save(String databasePath, SchemaVersionLibrary library);

  String describeLocation(String databasePath);
}

/// File-backed schema-version library stored next to the workspace state.
class FileSchemaVersionStore implements SchemaVersionStore {
  FileSchemaVersionStore({this.rootOverride});

  final Directory? rootOverride;

  @override
  Future<SchemaVersionLibrary> load(String databasePath) async {
    final file = _resolveFile(databasePath);
    if (!await file.exists()) {
      return SchemaVersionLibrary();
    }
    return SchemaVersionLibrary.decode(await file.readAsString());
  }

  @override
  Future<void> save(String databasePath, SchemaVersionLibrary library) async {
    final file = _resolveFile(databasePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(library.encode());
  }

  @override
  String describeLocation(String databasePath) =>
      _resolveFile(databasePath).path;

  File _resolveFile(String databasePath) {
    final root = rootOverride ?? _defaultRootDirectory();
    final encoded = base64Url
        .encode(utf8.encode(databasePath))
        .replaceAll('=', '');
    return File(p.join(root.path, '$encoded-schema-versions.json'));
  }

  Directory _defaultRootDirectory() {
    return Directory(AppSupportPaths.resolveWorkspaceStateDirectoryPath());
  }
}
