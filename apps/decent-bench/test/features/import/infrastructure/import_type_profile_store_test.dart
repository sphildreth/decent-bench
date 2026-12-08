import 'dart:io';

import 'package:decent_bench/features/import/domain/import_type_profiles.dart';
import 'package:decent_bench/features/import/infrastructure/import_type_profile_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tempDir;
  late FileImportTypeProfileStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('type-profiles-test');
    store = FileImportTypeProfileStore(rootOverride: tempDir);
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('returns an empty library when the file does not exist', () async {
    final library = await store.load();
    expect(library.profiles, isEmpty);
  });

  test('saves and loads profiles from the configured directory', () async {
    final now = DateTime.utc(2026, 12, 8);
    final library = ImportTypeProfileLibrary.empty.upsert(
      ImportTypeProfile(
        id: 'profile-1',
        name: 'Sales export',
        createdAt: now,
        updatedAt: now,
        rules: const <ImportTypeProfileRule>[
          ImportTypeProfileRule(
            columnPattern: 'amount',
            targetType: 'DECIMAL(18,2)',
          ),
        ],
      ),
    );

    await store.save(library);
    expect(File(store.describeLocation()).existsSync(), isTrue);

    final loaded = await store.load();
    expect(loaded.profiles, hasLength(1));
    expect(loaded.byId('profile-1')!.name, 'Sales export');
    expect(loaded.byId('profile-1')!.targetTypeFor('amount'), 'DECIMAL(18,2)');
  });

  test('reports a stable location under the override root', () {
    expect(store.describeLocation(), endsWith('type-profiles.json'));
  });
}
