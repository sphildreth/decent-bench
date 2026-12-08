import 'dart:convert';

/// File sizes for the open database and its sidecars.
class DatabaseFileSizes {
  const DatabaseFileSizes({
    required this.databaseBytes,
    required this.walBytes,
    required this.shmBytes,
  });

  final int databaseBytes;
  final int walBytes;
  final int shmBytes;

  int get totalBytes => databaseBytes + walBytes + shmBytes;
}

/// One workspace state file whose database path is known.
class WorkspaceSidecar {
  const WorkspaceSidecar({
    required this.fileName,
    required this.databasePath,
    required this.databaseExists,
    required this.lastModified,
    required this.sizeBytes,
  });

  final String fileName;
  final String databasePath;
  final bool databaseExists;
  final DateTime? lastModified;
  final int sizeBytes;

  bool get isStale => !databaseExists;
}

/// Result of `PRAGMA integrity_check`.
class IntegrityCheckResult {
  const IntegrityCheckResult({required this.ok, required this.messages});

  final bool ok;
  final List<String> messages;

  static const IntegrityCheckResult notRun = IntegrityCheckResult(
    ok: true,
    messages: <String>['Not checked yet.'],
  );
}

/// Read-only snapshot shown by the maintenance panel.
class MaintenanceReport {
  const MaintenanceReport({
    required this.databasePath,
    required this.sizes,
    required this.integrity,
    required this.sidecars,
    required this.engineVersion,
    required this.nativeLibraryPath,
    required this.warnings,
  });

  final String databasePath;
  final DatabaseFileSizes sizes;
  final IntegrityCheckResult integrity;
  final List<WorkspaceSidecar> sidecars;
  final String? engineVersion;
  final String? nativeLibraryPath;
  final List<String> warnings;

  List<WorkspaceSidecar> get staleSidecars =>
      sidecars.where((sidecar) => sidecar.isStale).toList(growable: false);
}

const Set<String> workspaceSidecarSuffixes = <String>{
  '-recipes.json',
  '-queries.toml',
  '-provenance.json',
  '-workflows.json',
  '-schema-versions.json',
  '-profiling-history.json',
  '-performance-baselines.json',
  '-project.toml',
};

/// Decodes a workspace state file name into its original database path.
///
/// Returns `null` when [fileName] is not a recognized sidecar. The database
/// path is base64url-encoded without padding by the workspace stores.
String? decodeWorkspaceSidecarDatabasePath(String fileName) {
  final suffix = workspaceSidecarSuffixes.firstWhere(
    (candidate) => fileName.endsWith(candidate),
    orElse: () => '',
  );
  if (suffix.isEmpty) {
    return null;
  }
  final encoded = fileName.substring(0, fileName.length - suffix.length);
  if (encoded.isEmpty) {
    return null;
  }
  final padded = encoded.padRight((encoded.length + 3) & ~3, '=');
  try {
    return utf8.decode(base64Url.decode(padded));
  } on FormatException {
    return null;
  }
}

/// Safe command shown for the CLI-based compaction workflow.
///
/// VACUUM writes a new file and cannot run against the open database from
/// inside the app; the panel shows this command instead of replacing the open
/// file underneath the workspace.
String vacuumGuidance(String databasePath) {
  final escaped = databasePath.replaceAll('"', '\\"');
  return 'decentdb vacuum --db "$escaped" --output "$escaped.vacuum.ddb"\n'
      '# Then close the workspace, replace the original with the output, '
      'and reopen.';
}
