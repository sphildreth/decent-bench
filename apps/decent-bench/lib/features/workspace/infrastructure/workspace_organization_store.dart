import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/workspace_organization.dart';

/// Persistence for sessions, bookmarks, collections, and templates.
abstract class WorkspaceOrganizationStore {
  Future<WorkspaceOrganization> load(String databasePath);

  Future<void> save(String databasePath, WorkspaceOrganization organization);

  String describeLocation(String databasePath);
}

class FileWorkspaceOrganizationStore implements WorkspaceOrganizationStore {
  FileWorkspaceOrganizationStore({this.rootOverride});

  final Directory? rootOverride;

  @override
  Future<WorkspaceOrganization> load(String databasePath) async {
    final file = _resolveFile(databasePath);
    if (!await file.exists()) {
      return WorkspaceOrganization.empty;
    }
    return WorkspaceOrganization.decode(await file.readAsString());
  }

  @override
  Future<void> save(
    String databasePath,
    WorkspaceOrganization organization,
  ) async {
    final file = _resolveFile(databasePath);
    await file.parent.create(recursive: true);
    await file.writeAsString(organization.encode());
  }

  @override
  String describeLocation(String databasePath) =>
      _resolveFile(databasePath).path;

  File _resolveFile(String databasePath) {
    final root = rootOverride ?? _defaultRootDirectory();
    final encoded = base64Url
        .encode(utf8.encode(databasePath))
        .replaceAll('=', '');
    return File(p.join(root.path, '$encoded-workspace-organization.json'));
  }

  Directory _defaultRootDirectory() {
    return Directory(AppSupportPaths.resolveWorkspaceStateDirectoryPath());
  }
}
