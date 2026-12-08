import 'dart:io';

import 'package:decent_bench/features/workspace/domain/provenance_models.dart';
import 'package:decent_bench/features/workspace/infrastructure/provenance_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late FileProvenanceStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('provenance-test');
    store = FileProvenanceStore(rootOverride: tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('returns an empty log when no file exists', () async {
    expect((await store.load('/tmp/app.ddb')).records, isEmpty);
  });

  test('saves and loads a log per database path', () async {
    final at = DateTime.utc(2026, 12, 8);
    final log = ProvenanceLog.empty.add(
      ProvenanceRecord(
        id: 'prov-1',
        kind: ProvenanceEventKind.import,
        occurredAt: at,
        databasePath: '/tmp/app.ddb',
        summary: 'Imported 1 row',
        tables: const <ProvenanceTableRecord>[
          ProvenanceTableRecord(name: 'orders', rowCount: 1),
        ],
      ),
    );
    await store.save('/tmp/app.ddb', log);

    final loaded = await store.load('/tmp/app.ddb');
    expect(loaded.records, hasLength(1));
    expect(loaded.records.single.summary, 'Imported 1 row');
    expect(await store.load('/tmp/other.ddb'), isA<ProvenanceLog>());
    expect((await store.load('/tmp/other.ddb')).records, isEmpty);
  });

  test('reports location beside the workspace state', () {
    expect(
      store.describeLocation('/tmp/app.ddb'),
      endsWith('-provenance.json'),
    );
  });
}
