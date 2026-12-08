import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/domain/import_type_profiles.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 8, 12);

  ImportTypeProfile profile() {
    return ImportTypeProfile(
      id: 'profile-1',
      name: 'Sales export',
      createdAt: createdAt,
      updatedAt: createdAt,
      rules: const <ImportTypeProfileRule>[
        ImportTypeProfileRule(
          columnPattern: '*_at',
          targetType: 'TIMESTAMP',
          priority: 2,
        ),
        ImportTypeProfileRule(
          columnPattern: 'amount',
          targetType: 'DECIMAL(18,2)',
          priority: 1,
        ),
        ImportTypeProfileRule(
          columnPattern: '*',
          targetType: 'TEXT',
          priority: 0,
        ),
      ],
    );
  }

  test('matches exact and glob patterns case-insensitively', () {
    const exact = ImportTypeProfileRule(
      columnPattern: 'Amount',
      targetType: 'DECIMAL(18,2)',
    );
    expect(exact.matches('amount'), isTrue);
    expect(exact.matches('amount_usd'), isFalse);

    const glob = ImportTypeProfileRule(
      columnPattern: '*_at',
      targetType: 'TIMESTAMP',
    );
    expect(glob.matches('created_at'), isTrue);
    expect(glob.matches('Updated At'), isFalse);
    expect(glob.matches('created_on'), isFalse);

    const spaced = ImportTypeProfileRule(
      columnPattern: 'Updated *',
      targetType: 'TIMESTAMP',
    );
    expect(spaced.matches('Updated At'), isTrue);
  });

  test('selects the highest-priority matching rule', () {
    final value = profile();
    expect(value.targetTypeFor('created_at'), 'TIMESTAMP');
    expect(value.targetTypeFor('amount'), 'DECIMAL(18,2)');
    expect(value.targetTypeFor('notes'), 'TEXT');
    expect(value.targetTypeFor(''), isNull);
  });

  test('round-trips through JSON', () {
    final encoded = profile().toJson();
    final decoded = ImportTypeProfile.fromJson(encoded);
    expect(decoded.id, 'profile-1');
    expect(decoded.name, 'Sales export');
    expect(decoded.rules, hasLength(3));
    expect(decoded.targetTypeFor('updated_at'), 'TIMESTAMP');
    expect(decoded.createdAt, createdAt);
  });

  test('library upserts, encodes, and decodes profiles', () {
    final library = ImportTypeProfileLibrary.empty
        .upsert(profile())
        .upsert(
          ImportTypeProfile(
            id: 'profile-2',
            name: '  ',
            createdAt: createdAt,
            updatedAt: createdAt,
            rules: const <ImportTypeProfileRule>[
              ImportTypeProfileRule(columnPattern: 'id', targetType: 'INTEGER'),
            ],
          ),
        );

    expect(library.profiles, hasLength(2));
    expect(library.byId('profile-2')!.name, 'Untitled profile');

    final decoded = ImportTypeProfileLibrary.decode(library.encode());
    expect(decoded.profiles, hasLength(2));
    expect(decoded.byId('profile-2')!.targetTypeFor('id'), 'INTEGER');

    final removed = decoded.remove('profile-1');
    expect(removed.profiles, hasLength(1));
    expect(removed.byId('profile-1'), isNull);
  });

  test('rejects an unsupported library version', () {
    expect(
      () => ImportTypeProfileLibrary.decode(
        '{"library_version": 99, "profiles": []}',
      ),
      throwsFormatException,
    );
  });

  test(
    'ImportColumnDraft carries inference metadata through serialization',
    () {
      const column = ImportColumnDraft(
        sourceName: 'order_status',
        targetName: 'order_status',
        inferredTargetType: "ENUM('pending','shipped')",
        targetType: "ENUM('pending','shipped')",
        containsNulls: false,
        inferenceReason: 'Low-cardinality categorical column.',
        inferenceConfidence: 0.6,
        inferenceSuggestions: <String>['pending', 'shipped'],
      );
      final decoded = ImportColumnDraft.fromMap(column.toMap());
      expect(decoded.inferenceReason, column.inferenceReason);
      expect(decoded.inferenceConfidence, 0.6);
      expect(decoded.inferenceSuggestions, <String>['pending', 'shipped']);
    },
  );

  test('older column maps without inference metadata still decode', () {
    final decoded = ImportColumnDraft.fromMap(<String, Object?>{
      'sourceName': 'id',
      'targetName': 'id',
      'inferredTargetType': 'INTEGER',
      'targetType': 'INTEGER',
      'containsNulls': false,
    });
    expect(decoded.inferenceReason, isNull);
    expect(decoded.inferenceConfidence, isNull);
    expect(decoded.inferenceSuggestions, isEmpty);
  });
}
