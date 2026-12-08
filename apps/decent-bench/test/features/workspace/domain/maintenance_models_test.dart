import 'dart:convert';

import 'package:decent_bench/features/workspace/domain/maintenance_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String sidecarName(String databasePath, String suffix) {
    return '${base64Url.encode(utf8.encode(databasePath)).replaceAll('=', '')}$suffix';
  }

  test('decodes recognized sidecar names', () {
    final name = sidecarName('/tmp/app.ddb', '-recipes.json');
    expect(decodeWorkspaceSidecarDatabasePath(name), '/tmp/app.ddb');
    expect(
      decodeWorkspaceSidecarDatabasePath(
        sidecarName('/tmp/app.ddb', '-queries.toml'),
      ),
      '/tmp/app.ddb',
    );
  });

  test('ignores unknown or malformed sidecar names', () {
    expect(decodeWorkspaceSidecarDatabasePath('random.json'), isNull);
    expect(decodeWorkspaceSidecarDatabasePath('-recipes.json'), isNull);
    expect(decodeWorkspaceSidecarDatabasePath('***-recipes.json'), isNull);
  });

  test('reports stale sidecars from the report', () {
    const report = MaintenanceReport(
      databasePath: '/tmp/app.ddb',
      sizes: DatabaseFileSizes(databaseBytes: 10, walBytes: 2, shmBytes: 1),
      integrity: IntegrityCheckResult(ok: true, messages: <String>['ok']),
      sidecars: <WorkspaceSidecar>[
        WorkspaceSidecar(
          fileName: 'a-recipes.json',
          databasePath: '/tmp/app.ddb',
          databaseExists: true,
          lastModified: null,
          sizeBytes: 1,
        ),
        WorkspaceSidecar(
          fileName: 'b-recipes.json',
          databasePath: '/tmp/gone.ddb',
          databaseExists: false,
          lastModified: null,
          sizeBytes: 2,
        ),
      ],
      engineVersion: '2.18.0',
      nativeLibraryPath: '/tmp/libdecentdb.so',
      warnings: <String>[],
    );
    expect(report.sizes.totalBytes, 13);
    expect(report.staleSidecars.single.fileName, 'b-recipes.json');
  });

  test('vacuum guidance quotes the database path', () {
    final command = vacuumGuidance('/tmp/a "b".ddb');
    expect(command, contains('decentdb vacuum --db'));
    expect(command, contains('--output'));
    expect(command, contains('/tmp/a \\"b\\".ddb'));
  });
}
