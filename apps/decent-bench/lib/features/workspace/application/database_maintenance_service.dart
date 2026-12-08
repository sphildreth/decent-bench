import 'dart:io';

import 'package:path/path.dart' as p;

import '../../../app/app_support_paths.dart';
import '../../workspace/domain/maintenance_models.dart' as workspace_domain;
import '../../workspace/domain/maintenance_models.dart' hide vacuumGuidance;
import '../infrastructure/decentdb_bridge.dart';

/// Read-only inspection and explicit maintenance actions for the open file.
class DatabaseMaintenanceService {
  DatabaseMaintenanceService({
    required this.gateway,
    this.workspaceStateDirectory,
  });

  final QueryExecutionGateway gateway;
  final Directory? workspaceStateDirectory;

  Directory get _stateDirectory =>
      workspaceStateDirectory ??
      Directory(AppSupportPaths.resolveWorkspaceStateDirectoryPath());

  Future<MaintenanceReport> inspect({
    required String databasePath,
    String? engineVersion,
    String? nativeLibraryPath,
    bool checkIntegrity = true,
  }) async {
    final dbFile = File(databasePath);
    final sizes = DatabaseFileSizes(
      databaseBytes: await _length(dbFile),
      walBytes: await _length(File('$databasePath-wal')),
      shmBytes: await _length(File('$databasePath-shm')),
    );
    final warnings = <String>[];
    var integrity = IntegrityCheckResult.notRun;
    if (checkIntegrity) {
      integrity = await _integrityCheck(warnings);
    }
    final sidecars = await _sidecars(databasePath);
    return MaintenanceReport(
      databasePath: databasePath,
      sizes: sizes,
      integrity: integrity,
      sidecars: sidecars,
      engineVersion: engineVersion,
      nativeLibraryPath: nativeLibraryPath,
      warnings: warnings,
    );
  }

  Future<void> analyze() async {
    await gateway.executeQueuedWrite(sql: 'ANALYZE', params: <Object?>[]);
  }

  Future<void> deleteSidecar(WorkspaceSidecar sidecar) async {
    final file = File(p.join(_stateDirectory.path, sidecar.fileName));
    if (await file.exists()) {
      await file.delete();
    }
  }

  String vacuumGuidance(String databasePath) =>
      workspace_domain.vacuumGuidance(databasePath);

  Future<IntegrityCheckResult> _integrityCheck(List<String> warnings) async {
    try {
      final page = await gateway.runQuery(
        sql: 'PRAGMA integrity_check',
        params: const <Object?>[],
        pageSize: 100,
      );
      final messages = <String>[
        for (final row in page.rows)
          row.values.map((value) => '$value').join(' ').trim(),
      ].where((message) => message.isNotEmpty).toList(growable: false);
      final ok = messages.isEmpty || messages.every((m) => m == 'ok');
      return IntegrityCheckResult(ok: ok, messages: messages);
    } on Object catch (error) {
      warnings.add('Integrity check could not run: $error');
      return IntegrityCheckResult(
        ok: true,
        messages: <String>['Integrity check unavailable: $error'],
      );
    }
  }

  Future<List<WorkspaceSidecar>> _sidecars(String databasePath) async {
    final directory = _stateDirectory;
    if (!await directory.exists()) {
      return const <WorkspaceSidecar>[];
    }
    final normalizedDatabase = p.normalize(databasePath);
    final sidecars = <WorkspaceSidecar>[];
    await for (final entity in directory.list()) {
      if (entity is! File) {
        continue;
      }
      final fileName = p.basename(entity.path);
      final decoded = decodeWorkspaceSidecarDatabasePath(fileName);
      if (decoded == null) {
        continue;
      }
      final databaseExists =
          p.normalize(decoded) == normalizedDatabase ||
          await File(decoded).exists();
      final stat = await entity.stat();
      sidecars.add(
        WorkspaceSidecar(
          fileName: fileName,
          databasePath: decoded,
          databaseExists: databaseExists,
          lastModified: stat.modified,
          sizeBytes: stat.size,
        ),
      );
    }
    sidecars.sort((a, b) => a.fileName.compareTo(b.fileName));
    return sidecars;
  }

  Future<int> _length(File file) async {
    if (!await file.exists()) {
      return 0;
    }
    return file.length();
  }
}
