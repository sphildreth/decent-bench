import 'package:decent_bench/features/import/domain/import_transforms.dart';
import 'package:decent_bench/features/import/domain/transform_presets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final createdAt = DateTime.utc(2026, 12, 8);

  ImportTransformPlan plan() {
    return const ImportTransformPlan(
      rowFilters: <ImportRowFilterTransform>[
        ImportRowFilterTransform(
          columnName: 'status',
          operator: ImportRowFilterOperator.equals,
          value: 'active',
        ),
      ],
      computedColumns: <ImportComputedColumnTransform>[
        ImportComputedColumnTransform(
          columnName: 'domain',
          targetType: 'TEXT',
          expression: ImportExpression.call('regexextract', <ImportExpression>[
            ImportExpression.column('email'),
            ImportExpression.literal(r'@(.+)$'),
            ImportExpression.literal(1),
          ]),
        ),
      ],
      deduplication: ImportDeduplicationTransform(
        keyColumns: <String>['email'],
      ),
    );
  }

  test('preset round-trips through JSON', () {
    final preset = TransformPreset(
      id: 'preset-1',
      name: 'Clean contacts',
      plan: plan(),
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    final decoded = TransformPreset.fromJson(preset.toJson());
    expect(decoded.id, 'preset-1');
    expect(decoded.plan.rowFilters.single.columnName, 'status');
    expect(decoded.plan.computedColumns.single.columnName, 'domain');
    expect(decoded.plan.deduplication!.keyColumns, <String>['email']);
    expect(decoded.createdAt, createdAt);
  });

  test('library upserts by id and encodes', () {
    final preset = TransformPreset(
      id: 'preset-1',
      name: 'Clean contacts',
      plan: plan(),
      createdAt: createdAt,
      updatedAt: createdAt,
    );
    final library = TransformPresetLibrary.empty
        .upsert(preset)
        .upsert(preset.copyWith(name: 'Clean contacts v2'));
    expect(library.presets, hasLength(1));
    expect(library.presets.single.name, 'Clean contacts v2');

    final decoded = TransformPresetLibrary.decode(library.encode());
    expect(decoded.presets.single.plan.rowFilters, hasLength(1));

    expect(decoded.remove('preset-1').presets, isEmpty);
  });

  test('rejects an unsupported library version', () {
    expect(
      () => TransformPresetLibrary.decode(
        '{"library_version": 2, "presets": []}',
      ),
      throwsFormatException,
    );
  });
}
