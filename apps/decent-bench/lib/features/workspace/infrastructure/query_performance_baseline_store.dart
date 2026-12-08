import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/query_performance_baselines.dart';

/// Persistence boundary for per-workspace query performance baselines.
abstract class QueryPerformanceBaselineStore {
  Future<PerformanceBaselineLibrary> load(String databasePath);

  Future<void> save(String databasePath, PerformanceBaselineLibrary library);

  Future<PerformanceBaselineLibrary> loadFromFile(String path);

  Future<void> saveToFile(String path, PerformanceBaselineLibrary library);

  String describeLocation(String databasePath);
}

/// File-backed performance baseline library stored next to the workspace state
/// file.
///
/// The directory and file keying mirror the saved-query, recipe, and workflow
/// libraries so all workspace state lives in the same directory and survives
/// database renames the same way. The file name is
/// `<base64url(databasePath)>-performance-baselines.json`.
class FileQueryPerformanceBaselineStore
    implements QueryPerformanceBaselineStore {
  FileQueryPerformanceBaselineStore({this._rootOverride});

  final Directory? _rootOverride;

  @override
  Future<PerformanceBaselineLibrary> load(String databasePath) async {
    final file = _resolveFile(databasePath);
    if (!await file.exists()) {
      return PerformanceBaselineLibrary.empty;
    }
    return PerformanceBaselineLibrary.decode(await file.readAsString());
  }

  @override
  Future<void> save(
    String databasePath,
    PerformanceBaselineLibrary library,
  ) async {
    await saveToFile(_resolveFile(databasePath).path, library);
  }

  @override
  Future<PerformanceBaselineLibrary> loadFromFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return PerformanceBaselineLibrary.empty;
    }
    return PerformanceBaselineLibrary.decode(await file.readAsString());
  }

  @override
  Future<void> saveToFile(
    String path,
    PerformanceBaselineLibrary library,
  ) async {
    final file = File(path);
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
    return File(p.join(root.path, '$encoded-performance-baselines.json'));
  }

  Directory _defaultRootDirectory() {
    return Directory(AppSupportPaths.resolveWorkspaceStateDirectoryPath());
  }
}
