import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/query_workflow_models.dart';

/// Persistence boundary for per-workspace query workflows.
abstract class QueryWorkflowStore {
  Future<QueryWorkflowLibrary> load(String databasePath);

  Future<void> save(String databasePath, QueryWorkflowLibrary library);

  String describeLocation(String databasePath);
}

/// File-backed workflow library stored next to the workspace state file.
///
/// The directory and file keying mirror the saved-query and recipe libraries so
/// all workspace state lives in the same directory and survives database
/// renames the same way.
class FileQueryWorkflowStore implements QueryWorkflowStore {
  FileQueryWorkflowStore({this._rootOverride});

  final Directory? _rootOverride;

  @override
  Future<QueryWorkflowLibrary> load(String databasePath) async {
    final file = _resolveFile(databasePath);
    if (!await file.exists()) {
      return QueryWorkflowLibrary.empty;
    }
    return QueryWorkflowLibrary.decode(await file.readAsString());
  }

  @override
  Future<void> save(String databasePath, QueryWorkflowLibrary library) async {
    final file = _resolveFile(databasePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(library.encode());
  }

  @override
  String describeLocation(String databasePath) =>
      _resolveFile(databasePath).path;

  File _resolveFile(String databasePath) {
    final root = _rootOverride ?? _defaultRootDirectory();
    final encoded = base64Url
        .encode(utf8.encode(databasePath))
        .replaceAll('=', '');
    return File(p.join(root.path, '$encoded-workflows.json'));
  }

  Directory _defaultRootDirectory() {
    return Directory(AppSupportPaths.resolveWorkspaceStateDirectoryPath());
  }
}
