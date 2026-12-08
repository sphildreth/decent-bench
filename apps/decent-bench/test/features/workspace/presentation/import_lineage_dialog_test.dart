import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/domain/import_transforms.dart';
import 'package:decent_bench/features/import/domain/recipe_models.dart';
import 'package:decent_bench/features/workspace/domain/provenance_models.dart';
import 'package:decent_bench/features/workspace/presentation/import_lineage_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

ImportColumnDraft _column(String name) {
  return ImportColumnDraft(
    sourceName: name,
    targetName: name,
    inferredTargetType: 'TEXT',
    targetType: 'TEXT',
    containsNulls: false,
  );
}

ImportTableDraft _table() {
  return ImportTableDraft(
    sourceId: 'people',
    sourceName: 'people',
    targetName: 'people',
    selected: true,
    rowCount: 42,
    columns: <ImportColumnDraft>[_column('id'), _column('name')],
    previewRows: const <Map<String, Object?>>[],
    transformPlan: const ImportTransformPlan(
      rowFilters: <ImportRowFilterTransform>[
        ImportRowFilterTransform(
          columnName: 'age',
          operator: ImportRowFilterOperator.greaterThanOrEqual,
          value: 18,
        ),
      ],
      deduplication: ImportDeduplicationTransform(keyColumns: <String>['id']),
    ),
  );
}

ImportRecipe _recipe() {
  return ImportRecipe(
    id: 'recipe-1',
    name: 'People import',
    createdAt: DateTime.utc(2026, 12, 8),
    updatedAt: DateTime.utc(2026, 12, 8),
    replayMode: ImportRecipeReplayMode.generic,
    sourcePath: '/data/people.csv',
    formatKey: ImportFormatKey.csv,
    options: defaultGenericImportOptionsFor(ImportFormatKey.csv),
    targetPath: '/data/warehouse.ddb',
    importIntoExistingTarget: false,
    replaceExistingTarget: false,
    runQualityAfterImport: false,
    tables: <ImportTableDraft>[_table()],
  );
}

ProvenanceRecord _provenance() {
  return ProvenanceRecord(
    id: 'prov-1',
    kind: ProvenanceEventKind.import,
    occurredAt: DateTime.utc(2026, 12, 8),
    databasePath: '/data/warehouse.ddb',
    summary: 'Imported people',
    tables: const <ProvenanceTableRecord>[
      ProvenanceTableRecord(name: 'people', rowCount: 42),
    ],
  );
}

void main() {
  testWidgets('renders source, transforms, and target labels', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ImportLineageDialog(
            recipes: <ImportRecipe>[_recipe()],
            provenanceByRecipeId: <String, ProvenanceRecord?>{
              'recipe-1': _provenance(),
            },
          ),
        ),
      ),
    );

    expect(find.text('people.csv'), findsOneWidget);
    expect(find.text('Row filters'), findsOneWidget);
    expect(find.text('Deduplication'), findsOneWidget);
    expect(find.text('people'), findsOneWidget);
    expect(find.text('42 rows'), findsOneWidget);
    expect(find.text('Read-only · no import is executed'), findsOneWidget);
  });

  testWidgets('shows an empty state when no imports were recorded', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ImportLineageDialog(
            recipes: <ImportRecipe>[],
            provenanceByRecipeId: <String, ProvenanceRecord?>{},
          ),
        ),
      ),
    );

    expect(find.text('No recorded imports'), findsOneWidget);
    expect(find.text('No recorded imports to visualize'), findsOneWidget);
  });
}
