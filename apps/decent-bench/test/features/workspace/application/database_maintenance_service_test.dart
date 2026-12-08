import 'dart:convert';
import 'dart:io';

import 'package:decent_bench/features/workspace/application/database_maintenance_service.dart';
import 'package:decent_bench/features/workspace/domain/query_phase_models.dart';
import 'package:decent_bench/features/workspace/domain/query_result_models.dart';
import 'package:decent_bench/features/workspace/infrastructure/decentdb_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _FakeGateway implements QueryExecutionGateway {
  _FakeGateway(this.integrityRows);

  final List<Map<String, Object?>> integrityRows;
  final List<String> queries = <String>[];
  final List<String> writes = <String>[];

  @override
  Future<QueryResultPage> runQuery({
    required String sql,
    required List<Object?> params,
    required int pageSize,
    Duration? timeout,
  }) async {
    queries.add(sql);
    return QueryResultPage(
      cursorId: null,
      columns: const <String>['integrity_check'],
      rows: integrityRows,
      done: true,
      rowsAffected: null,
      elapsed: Duration.zero,
    );
  }

  @override
  Future<QueuedWriteResult> executeQueuedWrite({
    required String sql,
    required List<Object?> params,
    int? timeoutMs,
  }) async {
    writes.add(sql);
    return const QueuedWriteResult(rowsAffected: 0);
  }

  @override
  Future<QueryResultPage> fetchNextPage({
    required String cursorId,
    required int pageSize,
    Duration? timeout,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<void> cancelQuery(String cursorId) async {}
}

void main() {
  late Directory tempDir;
  late String databasePath;
  late File databaseFile;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('maintenance-test');
    databasePath = p.join(tempDir.path, 'app.ddb');
    databaseFile = File(databasePath);
    await databaseFile.writeAsBytes(List<int>.filled(100, 1));
    await File('$databasePath-wal').writeAsBytes(List<int>.filled(25, 1));
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  String sidecar(String databasePath, String suffix) {
    return '${base64Url.encode(utf8.encode(databasePath)).replaceAll('=', '')}$suffix';
  }

  test('inspects sizes, integrity, and sidecars', () async {
    final stateDir = Directory(p.join(tempDir.path, 'workspaces'));
    await stateDir.create();
    final currentSidecar = File(
      p.join(stateDir.path, sidecar(databasePath, '-recipes.json')),
    );
    await currentSidecar.writeAsString('{}');
    final missingPath = p.join(tempDir.path, 'gone.ddb');
    final staleSidecar = File(
      p.join(stateDir.path, sidecar(missingPath, '-provenance.json')),
    );
    await staleSidecar.writeAsString('{}');

    final gateway = _FakeGateway(<Map<String, Object?>>[
      <String, Object?>{'integrity_check': 'ok'},
    ]);
    final service = DatabaseMaintenanceService(
      gateway: gateway,
      workspaceStateDirectory: stateDir,
    );
    final report = await service.inspect(
      databasePath: databasePath,
      engineVersion: '2.18.0',
      nativeLibraryPath: '/tmp/libdecentdb.so',
    );

    expect(report.sizes.databaseBytes, 100);
    expect(report.sizes.walBytes, 25);
    expect(report.integrity.ok, isTrue);
    expect(report.sidecars, hasLength(2));
    expect(report.staleSidecars.single.databasePath, missingPath);
    expect(gateway.queries.single, contains('integrity_check'));

    await service.analyze();
    expect(gateway.writes.single, 'ANALYZE');

    await service.deleteSidecar(report.staleSidecars.single);
    expect(await staleSidecar.exists(), isFalse);
  });

  test('integrity problems are reported', () async {
    final stateDir = Directory(p.join(tempDir.path, 'workspaces'));
    await stateDir.create();
    final service = DatabaseMaintenanceService(
      gateway: _FakeGateway(<Map<String, Object?>>[
        <String, Object?>{'integrity_check': 'page 3 is corrupt'},
      ]),
      workspaceStateDirectory: stateDir,
    );
    final report = await service.inspect(databasePath: databasePath);
    expect(report.integrity.ok, isFalse);
    expect(report.integrity.messages.single, contains('corrupt'));
  });
}
