import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/profiling_history_models.dart';

/// Persistence boundary for per-workspace profiling history.
abstract class ProfilingHistoryStore {
  Future<ProfilingHistory> load(String databasePath);

  Future<void> save(String databasePath, ProfilingHistory history);

  Future<ProfilingHistory> loadFromFile(String path);

  Future<void> saveToFile(String path, ProfilingHistory history);

  String describeLocation(String databasePath);
}

/// File-backed profiling history stored next to the workspace state file.
///
/// The directory and file keying mirror the recipe and saved-query libraries,
/// so history survives database renames in the same way.
class FileProfilingHistoryStore implements ProfilingHistoryStore {
  FileProfilingHistoryStore({this._rootOverride});

  final Directory? _rootOverride;

  @override
  Future<ProfilingHistory> load(String databasePath) async {
    final file = _resolveFile(databasePath);
    if (!await file.exists()) {
      return ProfilingHistory.empty;
    }
    return ProfilingHistory.decode(await file.readAsString());
  }

  @override
  Future<void> save(String databasePath, ProfilingHistory history) {
    return saveToFile(_resolveFile(databasePath).path, history);
  }

  @override
  Future<ProfilingHistory> loadFromFile(String path) async {
    final file = File(path);
    if (!await file.exists()) {
      return ProfilingHistory.empty;
    }
    return ProfilingHistory.decode(await file.readAsString());
  }

  @override
  Future<void> saveToFile(String path, ProfilingHistory history) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(history.encode());
  }

  @override
  String describeLocation(String databasePath) =>
      _resolveFile(databasePath).path;

  File _resolveFile(String databasePath) {
    final root = _rootOverride ?? _defaultRootDirectory();
    final encoded = base64Url
        .encode(utf8.encode(databasePath))
        .replaceAll('=', '');
    return File(p.join(root.path, '$encoded-profiling-history.json'));
  }

  Directory _defaultRootDirectory() {
    return Directory(AppSupportPaths.resolveWorkspaceStateDirectoryPath());
  }
}
