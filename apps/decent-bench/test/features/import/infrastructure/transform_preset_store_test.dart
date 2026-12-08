import 'dart:io';

import 'package:decent_bench/features/import/domain/import_transforms.dart';
import 'package:decent_bench/features/import/domain/transform_presets.dart';
import 'package:decent_bench/features/import/infrastructure/transform_preset_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late FileTransformPresetStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('transform-presets');
    store = FileTransformPresetStore(rootOverride: tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('missing file returns an empty library', () async {
    expect((await store.load()).presets, isEmpty);
  });

  test('saves and loads presets', () async {
    final now = DateTime.utc(2026, 12, 8);
    final library = TransformPresetLibrary.empty.upsert(
      TransformPreset(
        id: 'preset-1',
        name: 'Clean contacts',
        plan: const ImportTransformPlan(),
        createdAt: now,
        updatedAt: now,
      ),
    );
    await store.save(library);
    final loaded = await store.load();
    expect(loaded.presets.single.name, 'Clean contacts');
    expect(store.describeLocation(), endsWith('transform-presets.json'));
  });
}
