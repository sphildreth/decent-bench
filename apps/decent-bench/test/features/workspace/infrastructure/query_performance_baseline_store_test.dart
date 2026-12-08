import 'dart:convert';
import 'dart:io';

import 'package:decent_bench/features/workspace/domain/query_performance_baselines.dart';
import 'package:decent_bench/features/workspace/infrastructure/query_performance_baseline_store.dart';
import 'package:flutter_test/flutter_test.dart';

QueryPerformanceBaseline _baseline(String id, {double medianMs = 100}) {
  return QueryPerformanceBaseline(
    id: id,
    name: 'Baseline $id',
    sql: 'SELECT * FROM tasks WHERE id = $id;',
    parameterJson: '[$id]',
    medianMs: medianMs,
    sampleCount: 3,
    environment: const PerformanceEnvironment(
      engineVersion: '2.18.0',
      platform: 'linux',
      machineLabel: 'ci-runner',
    ),
    datasetSignature: 'schema=1;rows=42',
    recordedAt: DateTime.utc(2026, 12, 8, 10, 30),
  );
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('performance-baseline-');
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('missing file loads an empty library', () async {
    final store = FileQueryPerformanceBaselineStore(rootOverride: root);
    final loaded = await store.load('/tmp/workspace.ddb');

    expect(loaded.baselines, isEmpty);
    expect(loaded.version, kPerformanceBaselineLibraryVersion);
  });

  test('saves and loads a per-workspace library', () async {
    final store = FileQueryPerformanceBaselineStore(rootOverride: root);
    final library = PerformanceBaselineLibrary.empty
        .upsert(_baseline('1'))
        .upsert(_baseline('2', medianMs: 250));

    await store.save('/tmp/workspace.ddb', library);
    final restored = await store.load('/tmp/workspace.ddb');

    expect(restored.baselines, hasLength(2));
    expect(restored.byId('1')?.medianMs, 100);
    expect(restored.byId('2')?.medianMs, 250);
    expect(restored.byId('1')?.environment.engineVersion, '2.18.0');
    expect(
      await File(store.describeLocation('/tmp/workspace.ddb')).exists(),
      isTrue,
    );
  });

  test('keys the file by base64url of the database path', () async {
    final store = FileQueryPerformanceBaselineStore(rootOverride: root);
    final location = store.describeLocation('/tmp/workspace.ddb');
    final fileName = location.split(Platform.pathSeparator).last;

    expect(fileName, endsWith('-performance-baselines.json'));
    final encoded = base64Url
        .encode(utf8.encode('/tmp/workspace.ddb'))
        .replaceAll('=', '');
    expect(fileName, '$encoded-performance-baselines.json');
    expect(await File(location).parent.exists(), isTrue);
  });

  test('creates the root directory when saving', () async {
    final nested = Directory('${root.path}/nested/root');
    final store = FileQueryPerformanceBaselineStore(rootOverride: nested);

    await store.save('/tmp/other.ddb', PerformanceBaselineLibrary.empty);

    expect(
      await File(store.describeLocation('/tmp/other.ddb')).exists(),
      isTrue,
    );
  });

  test('keeps libraries isolated per database path', () async {
    final store = FileQueryPerformanceBaselineStore(rootOverride: root);
    await store.save(
      '/tmp/one.ddb',
      PerformanceBaselineLibrary.empty.upsert(_baseline('one')),
    );
    await store.save(
      '/tmp/two.ddb',
      PerformanceBaselineLibrary.empty.upsert(_baseline('two')),
    );

    expect((await store.load('/tmp/one.ddb')).baselines.single.id, 'one');
    expect((await store.load('/tmp/two.ddb')).baselines.single.id, 'two');
  });

  test('round-trips an explicit file path', () async {
    final store = FileQueryPerformanceBaselineStore(rootOverride: root);
    final path = '${root.path}/exported-baselines.json';

    await store.saveToFile(
      path,
      PerformanceBaselineLibrary.empty.upsert(_baseline('shared')),
    );
    final restored = await store.loadFromFile(path);

    expect(restored.baselines.single.id, 'shared');
  });

  test('throws a FormatException for a corrupt document', () async {
    final store = FileQueryPerformanceBaselineStore(rootOverride: root);
    final file = File(store.describeLocation('/tmp/broken.ddb'));
    await file.parent.create(recursive: true);
    await file.writeAsString('not json');

    await expectLater(
      store.load('/tmp/broken.ddb'),
      throwsA(isA<FormatException>()),
    );
  });

  test('throws a FormatException for an unsupported version', () async {
    final store = FileQueryPerformanceBaselineStore(rootOverride: root);
    final file = File(store.describeLocation('/tmp/future.ddb'));
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode(<String, Object?>{
        'library_version': 99,
        'baselines': <Object?>[],
      }),
    );

    await expectLater(
      store.load('/tmp/future.ddb'),
      throwsA(isA<FormatException>()),
    );
  });
}
