import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/provenance_models.dart';

/// Persistence boundary for the per-workspace provenance log.
abstract class ProvenanceStore {
  Future<ProvenanceLog> load(String databasePath);

  Future<void> save(String databasePath, ProvenanceLog log);

  String describeLocation(String databasePath);
}

/// File-backed log stored next to the workspace state and query library.
///
/// The location mirrors the recipe and query stores so it survives database
/// renames the same way. See ADR-0075.
class FileProvenanceStore implements ProvenanceStore {
  FileProvenanceStore({this.rootOverride});

  final Directory? rootOverride;

  @override
  Future<ProvenanceLog> load(String databasePath) async {
    final file = _resolveFile(databasePath);
    if (!await file.exists()) {
      return ProvenanceLog.empty;
    }
    return ProvenanceLog.decode(await file.readAsString());
  }

  @override
  Future<void> save(String databasePath, ProvenanceLog log) async {
    final file = _resolveFile(databasePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(log.encode());
  }

  @override
  String describeLocation(String databasePath) =>
      _resolveFile(databasePath).path;

  File _resolveFile(String databasePath) {
    final root = rootOverride ?? _defaultRootDirectory();
    final encoded = base64Url
        .encode(utf8.encode(databasePath))
        .replaceAll('=', '');
    return File(p.join(root.path, '$encoded-provenance.json'));
  }

  Directory _defaultRootDirectory() {
    return Directory(AppSupportPaths.resolveWorkspaceStateDirectoryPath());
  }
}
