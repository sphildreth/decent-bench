import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/import_type_profiles.dart';

/// Persistence boundary for reusable import type profiles.
abstract class ImportTypeProfileStore {
  Future<ImportTypeProfileLibrary> load();

  Future<void> save(ImportTypeProfileLibrary library);

  String describeLocation();
}

/// File-backed profile library stored in the app config directory.
///
/// Profiles are user-level rather than workspace-level: the point is to reuse
/// the same coercion choices for the next file with the same shape, even when
/// the user imports it into a different database. See ADR-0073.
class FileImportTypeProfileStore implements ImportTypeProfileStore {
  FileImportTypeProfileStore({this.rootOverride});

  final Directory? rootOverride;

  @override
  Future<ImportTypeProfileLibrary> load() async {
    final file = _resolveFile();
    if (!await file.exists()) {
      return ImportTypeProfileLibrary.empty;
    }
    return ImportTypeProfileLibrary.decode(await file.readAsString());
  }

  @override
  Future<void> save(ImportTypeProfileLibrary library) async {
    final file = _resolveFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(library.encode());
  }

  @override
  String describeLocation() => _resolveFile().path;

  File _resolveFile() {
    final root = rootOverride;
    if (root != null) {
      return File(p.join(root.path, 'type-profiles.json'));
    }
    return File(AppSupportPaths.resolveTypeProfilesFilePath());
  }
}
