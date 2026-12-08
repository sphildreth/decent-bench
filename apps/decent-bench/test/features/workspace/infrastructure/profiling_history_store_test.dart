import 'dart:convert';
import 'dart:io';

import 'package:decent_bench/features/workspace/domain/profiling_history_models.dart';
import 'package:decent_bench/features/workspace/infrastructure/profiling_history_store.dart';
import 'package:flutter_test/flutter_test.dart';

ProfilingHistory _history() {
  return ProfilingHistory.empty.add(
    ProfilingSnapshot(
      id: 'snapshot-1',
      recordedAt: DateTime.utc(2026, 12, 8, 10),
      table: 'orders',
      rowCount: 120,
      schemaFingerprint: 'fingerprint-a',
      duplicateGroupCount: 2,
      columns: const <ProfilingColumnSnapshot>[
        ProfilingColumnSnapshot(
          column: 'email',
          nullPercent: 2.5,
          distinctCount: 110,
          minValue: 'a@example.com',
          maxValue: 'z@example.com',
        ),
      ],
    ),
  );
}

void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('profiling-history-store-');
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test('missing file loads an empty history', () async {
    final store = FileProfilingHistoryStore(rootOverride: root);
    final loaded = await store.load('/tmp/workspace.ddb');
    expect(loaded.snapshots, isEmpty);
    expect(loaded.version, ProfilingHistory.currentVersion);
  });

  test('saves and loads a per-database history', () async {
    final store = FileProfilingHistoryStore(rootOverride: root);
    final history = _history();

    await store.save('/tmp/workspace.ddb', history);
    final restored = await store.load('/tmp/workspace.ddb');

    expect(restored.snapshots, history.snapshots);
    expect(restored.forTable('orders').single.rowCount, 120);
    expect(restored.forTable('orders').single.duplicateGroupCount, 2);
    expect(
      await File(store.describeLocation('/tmp/workspace.ddb')).exists(),
      isTrue,
    );
  });

  test('keys the file by base64url of the database path', () async {
    final store = FileProfilingHistoryStore(rootOverride: root);
    final location = store.describeLocation('/tmp/workspace.ddb');
    final fileName = location.split(Platform.pathSeparator).last;

    expect(fileName, endsWith('-profiling-history.json'));
    final encoded = base64Url
        .encode(utf8.encode('/tmp/workspace.ddb'))
        .replaceAll('=', '');
    expect(fileName, '$encoded-profiling-history.json');
    expect(await File(location).parent.exists(), isTrue);
  });

  test('creates the root directory when saving', () async {
    final nested = Directory('${root.path}/nested/root');
    final store = FileProfilingHistoryStore(rootOverride: nested);

    await store.save('/tmp/other.ddb', _history());

    expect(
      await File(store.describeLocation('/tmp/other.ddb')).exists(),
      isTrue,
    );
  });

  test('supports explicit file paths for import and export hooks', () async {
    final store = FileProfilingHistoryStore(rootOverride: root);
    final path = '${root.path}/exported-history.json';

    await store.saveToFile(path, _history());
    final restored = await store.loadFromFile(path);

    expect(restored.snapshots.single.id, 'snapshot-1');
    expect(
      await store
          .loadFromFile('${root.path}/missing.json')
          .then((value) => value.snapshots),
      isEmpty,
    );
  });
}
