import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../domain/transform_presets.dart';

/// Persistence boundary for reusable transform presets.
abstract class TransformPresetStore {
  Future<TransformPresetLibrary> load();

  Future<void> save(TransformPresetLibrary library);

  String describeLocation();
}

/// File-backed preset library in the app config directory.
///
/// Presets are user-level because the recurring file shape is a property of
/// the workflow, not of one DecentDB database. See ADR-0077.
class FileTransformPresetStore implements TransformPresetStore {
  FileTransformPresetStore({this.rootOverride});

  final Directory? rootOverride;

  @override
  Future<TransformPresetLibrary> load() async {
    final file = _resolveFile();
    if (!await file.exists()) {
      return TransformPresetLibrary.empty;
    }
    return TransformPresetLibrary.decode(await file.readAsString());
  }

  @override
  Future<void> save(TransformPresetLibrary library) async {
    final file = _resolveFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(library.encode());
  }

  @override
  String describeLocation() => _resolveFile().path;

  File _resolveFile() {
    final root = rootOverride;
    if (root != null) {
      return File(p.join(root.path, 'transform-presets.json'));
    }
    return File(
      p.join(
        AppSupportPaths.resolveConfigDirectoryPath(),
        'transform-presets.json',
      ),
    );
  }
}
