import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/domain/import_transforms.dart';
import 'package:decent_bench/features/import/domain/recipe_models.dart';
import 'package:decent_bench/features/workspace/domain/data_masking.dart';
import 'package:decent_bench/features/workspace/domain/import_lineage.dart';
import 'package:decent_bench/features/workspace/domain/provenance_models.dart';
import 'package:flutter_test/flutter_test.dart';

const ImportTransformPlan _transformedPlan = ImportTransformPlan(
  rowFilters: <ImportRowFilterTransform>[
    ImportRowFilterTransform(
      columnName: 'age',
      operator: ImportRowFilterOperator.greaterThanOrEqual,
      value: 18,
    ),
    ImportRowFilterTransform(
      columnName: 'status',
      operator: ImportRowFilterOperator.equals,
      value: 'active',
    ),
  ],
  defaultValues: <ImportDefaultValueTransform>[
    ImportDefaultValueTransform(columnName: 'country', value: 'US'),
  ],
  computedColumns: <ImportComputedColumnTransform>[
    ImportComputedColumnTransform(
      columnName: 'full_name',
      targetType: 'TEXT',
      expression: ImportExpression.call('concat', <ImportExpression>[
        ImportExpression.column('first_name'),
        ImportExpression.literal(' '),
        ImportExpression.column('last_name'),
      ]),
    ),
  ],
  deduplication: ImportDeduplicationTransform(
    keyColumns: <String>['email'],
    keep: ImportDeduplicationKeep.last,
  ),
  maskingRuleSet: MaskingRuleSet(
    rules: <MaskingRule>[
      MaskingRule(
        column: 'email',
        kind: MaskingKind.hash,
        options: MaskingOptions(salt: 'top-secret-salt'),
      ),
      MaskingRule(
        column: 'phone',
        kind: MaskingKind.redact,
        options: MaskingOptions(replacement: '[redacted]'),
      ),
    ],
  ),
);

ImportColumnDraft _column(String name) {
  return ImportColumnDraft(
    sourceName: name,
    targetName: name,
    inferredTargetType: 'TEXT',
    targetType: 'TEXT',
    containsNulls: false,
  );
}

ImportTableDraft _table({
  required String sourceName,
  String? targetName,
  bool selected = true,
  int rowCount = 100,
  ImportTransformPlan transformPlan = const ImportTransformPlan(),
}) {
  final name = targetName ?? sourceName;
  return ImportTableDraft(
    sourceId: sourceName,
    sourceName: sourceName,
    targetName: name,
    selected: selected,
    rowCount: rowCount,
    columns: <ImportColumnDraft>[_column('id'), _column('name')],
    previewRows: const <Map<String, Object?>>[],
    transformPlan: transformPlan,
  );
}

ImportRecipe _recipe({
  String id = 'recipe-1',
  String sourcePath = '/data/customers.xlsx',
  ImportFormatKey formatKey = ImportFormatKey.xlsx,
  List<ImportTableDraft> tables = const <ImportTableDraft>[],
}) {
  return ImportRecipe(
    id: id,
    name: 'customers',
    createdAt: DateTime.utc(2026, 12, 8),
    updatedAt: DateTime.utc(2026, 12, 8),
    replayMode: ImportRecipeReplayMode.generic,
    sourcePath: sourcePath,
    formatKey: formatKey,
    options: defaultGenericImportOptionsFor(formatKey),
    targetPath: '/data/warehouse.ddb',
    importIntoExistingTarget: false,
    replaceExistingTarget: false,
    runQualityAfterImport: false,
    tables: tables,
  );
}

ProvenanceRecord _provenance({
  List<ProvenanceTableRecord> tables = const <ProvenanceTableRecord>[],
  String? formatLabel,
}) {
  return ProvenanceRecord(
    id: 'prov-1',
    kind: ProvenanceEventKind.import,
    occurredAt: DateTime.utc(2026, 12, 8),
    databasePath: '/data/warehouse.ddb',
    summary: 'Imported customers',
    formatLabel: formatLabel,
    tables: tables,
  );
}

void main() {
  group('buildImportLineageGraph structure', () {
    test('labels the source basename and the detected format', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(sourcePath: '/data/Customers 2026.xlsx'),
      );

      expect(graph.nodes, hasLength(2));
      final source = graph.nodes[0];
      expect(source.kind, LineageNodeKind.source);
      expect(source.label, 'Customers 2026.xlsx');
      expect(source.detail, 'Excel (.xlsx)');
      expect(source.tableName, isNull);
      expect(source.rowCount, isNull);

      final format = graph.nodes[1];
      expect(format.kind, LineageNodeKind.format);
      expect(format.label, 'Excel (.xlsx)');
      expect(format.detail, 'xlsx');

      expect(graph.edges, hasLength(1));
      expect(graph.edges.single.fromId, source.id);
      expect(graph.edges.single.toId, format.id);
      expect(graph.edges.single.label, 'parse');

      expect(graph.layoutFor(source.id)!.x, kLineageCanvasPadding);
      expect(
        graph.layoutFor(format.id)!.x,
        greaterThan(graph.layoutFor(source.id)!.x),
      );
      expect(graph.width, greaterThan(0));
      expect(graph.height, greaterThan(0));
      expect(graph.hasOverlappingLayouts, isFalse);
    });

    test('uses a recorded format label when provenance has one', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(),
        provenance: _provenance(formatLabel: 'Excel workbook'),
      );

      final format = graph.nodesOfKind(LineageNodeKind.format).single;
      expect(format.label, 'Excel workbook');
      expect(format.detail, 'xlsx');
      expect(
        graph.nodesOfKind(LineageNodeKind.source).single.detail,
        'Excel (.xlsx)',
      );
    });

    test('handles an empty source path', () {
      final graph = buildImportLineageGraph(recipe: _recipe(sourcePath: '  '));
      expect(
        graph.nodesOfKind(LineageNodeKind.source).single.label,
        'Unknown source',
      );
    });

    test('a recipe with no selected tables only shows source and format', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            _table(sourceName: 'ignored', selected: false),
          ],
        ),
      );

      expect(graph.nodesOfKind(LineageNodeKind.transform), isEmpty);
      expect(graph.nodesOfKind(LineageNodeKind.target), isEmpty);
      expect(graph.nodesOfKind(LineageNodeKind.source), hasLength(1));
      expect(graph.nodesOfKind(LineageNodeKind.format), hasLength(1));
      expect(graph.hasOverlappingLayouts, isFalse);
      expect(graph.height, greaterThanOrEqualTo(kLineageNodeHeight));
    });
  });

  group('transform and masking nodes', () {
    test('creates one node per transform category with counts and columns', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            _table(sourceName: 'people', transformPlan: _transformedPlan),
          ],
        ),
      );

      final transforms = graph
          .nodesOfKind(LineageNodeKind.transform)
          .toList(growable: false);
      expect(transforms.map((node) => node.label), <String>[
        'Row filters',
        'Default values',
        'Computed columns',
        'Deduplication',
        'Masking',
      ]);
      expect(transforms[0].detail, contains('2 row filters'));
      expect(transforms[0].detail, contains('age, status'));
      expect(transforms[1].detail, contains('1 default'));
      expect(transforms[1].detail, contains('country'));
      expect(transforms[2].detail, contains('1 expression'));
      expect(transforms[2].detail, contains('full_name'));
      expect(transforms[3].detail, contains('1 key column'));
      expect(transforms[3].detail, contains('keep last'));
      expect(transforms[4].detail, contains('2 mask rules'));
      expect(transforms[4].detail, contains('hash'));
      expect(transforms[4].detail, contains('redact'));

      for (final node in transforms) {
        expect(node.kind, LineageNodeKind.transform);
        expect(node.tableName, isNull);
        expect(node.rowCount, isNull);
      }
    });

    test('never records filter values, default values, or masking secrets', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            _table(sourceName: 'people', transformPlan: _transformedPlan),
          ],
        ),
      );

      for (final node in graph.nodes) {
        final text = '${node.label} ${node.detail}';
        expect(text, isNot(contains('top-secret-salt')));
        expect(text, isNot(contains('[redacted]')));
        expect(text, isNot(contains('active')));
        expect(text, isNot(contains('US')));
      }
    });

    test('orders edges from source through every transform to the target', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            _table(sourceName: 'people', transformPlan: _transformedPlan),
          ],
        ),
      );

      expect(
        graph.edges.map((edge) => '${edge.fromId}->${edge.toId}').toList(),
        <String>[
          'source->format',
          'format->table-0-filters',
          'table-0-filters->table-0-defaults',
          'table-0-defaults->table-0-computed',
          'table-0-computed->table-0-dedupe',
          'table-0-dedupe->table-0-masking',
          'table-0-masking->table-0-target',
        ],
      );
      expect(graph.edges.map((edge) => edge.label).toList(), <String>[
        'parse',
        'filter',
        'defaults',
        'compute',
        'dedupe',
        'mask',
        'load',
      ]);
    });

    test('target nodes describe the table and its column count', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            _table(sourceName: 'people_raw', targetName: 'people'),
          ],
        ),
      );

      final target = graph.nodesOfKind(LineageNodeKind.target).single;
      expect(target.label, 'people');
      expect(target.tableName, 'people');
      expect(target.detail, contains('2 columns'));
      expect(target.detail, contains('from people_raw'));
      expect(target.rowCount, isNull);
    });
  });

  group('provenance row counts', () {
    test('takes the target row count from a matching provenance table', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            _table(sourceName: 'people', rowCount: 999),
          ],
        ),
        provenance: _provenance(
          tables: const <ProvenanceTableRecord>[
            ProvenanceTableRecord(name: 'People', rowCount: 42),
          ],
        ),
      );

      final target = graph.nodesOfKind(LineageNodeKind.target).single;
      expect(target.rowCount, 42);
      expect(target.hasRowCount, isTrue);
    });

    test('matches schema-qualified provenance table names', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[_table(sourceName: 'people')],
        ),
        provenance: _provenance(
          tables: const <ProvenanceTableRecord>[
            ProvenanceTableRecord(name: 'main.people', rowCount: 7),
          ],
        ),
      );

      expect(graph.nodesOfKind(LineageNodeKind.target).single.rowCount, 7);
    });

    test('falls back to the source name for target matches', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            _table(sourceName: 'people', targetName: 'people_copy'),
          ],
        ),
        provenance: _provenance(
          tables: const <ProvenanceTableRecord>[
            ProvenanceTableRecord(name: 'people', rowCount: 11),
          ],
        ),
      );

      expect(graph.nodesOfKind(LineageNodeKind.target).single.rowCount, 11);
    });

    test('leaves the count null when provenance has no count or no match', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[_table(sourceName: 'people')],
        ),
        provenance: _provenance(
          tables: const <ProvenanceTableRecord>[
            ProvenanceTableRecord(name: 'people'),
            ProvenanceTableRecord(name: 'other', rowCount: 5),
          ],
        ),
      );

      expect(graph.nodesOfKind(LineageNodeKind.target).single.rowCount, isNull);
    });
  });

  group('multiple tables and layout', () {
    test('builds a target per selected table and skips unselected tables', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            _table(sourceName: 'alpha'),
            _table(sourceName: 'beta', selected: false),
            _table(sourceName: 'gamma', transformPlan: _transformedPlan),
          ],
        ),
      );

      final targets = graph
          .nodesOfKind(LineageNodeKind.target)
          .toList(growable: false);
      expect(targets.map((node) => node.label), <String>['alpha', 'gamma']);
      expect(graph.nodesOfKind(LineageNodeKind.transform), hasLength(5));
      expect(graph.nodesOfKind(LineageNodeKind.target), hasLength(2));
      expect(graph.edges.first.label, 'parse');
      expect(graph.hasOverlappingLayouts, isFalse);
    });

    test('lays nodes out in deterministic layers without overlap', () {
      final graph = buildImportLineageGraph(
        recipe: _recipe(
          tables: <ImportTableDraft>[
            for (var index = 0; index < 12; index++)
              _table(
                sourceName: 'table_$index',
                transformPlan: _transformedPlan,
              ),
          ],
        ),
      );

      expect(graph.hasOverlappingLayouts, isFalse);
      final source = graph.layoutsOfKind(LineageNodeKind.source).single;
      final format = graph.layoutsOfKind(LineageNodeKind.format).single;
      expect(source.x, lessThan(format.x));
      for (final layout in graph.layoutsOfKind(LineageNodeKind.transform)) {
        expect(layout.x, greaterThan(format.x));
        expect(layout.x, lessThan(layout.x + kLineageNodeWidth));
      }
      for (final layout in graph.layoutsOfKind(LineageNodeKind.target)) {
        expect(
          layout.x,
          kLineageCanvasPadding + 3 * (kLineageNodeWidth + kLineageLayerGap),
        );
        expect(
          layout.x,
          greaterThan(graph.layoutsOfKind(LineageNodeKind.transform).first.x),
        );
      }
      expect(
        graph.width,
        kLineageCanvasPadding * 2 +
            4 * kLineageNodeWidth +
            3 * kLineageLayerGap,
      );
      for (final layout in graph.layouts) {
        expect(layout.x, greaterThanOrEqualTo(0));
        expect(layout.y, greaterThanOrEqualTo(0));
        expect(layout.right, lessThanOrEqualTo(graph.width));
        expect(layout.bottom, lessThanOrEqualTo(graph.height));
      }
      final targetY = graph
          .layoutsOfKind(LineageNodeKind.target)
          .map((layout) => layout.y)
          .toList(growable: false);
      expect(targetY, orderedEquals(<double>[...targetY]..sort()));
    });

    test('repeated builds produce identical node ids and bounds', () {
      final recipe = _recipe(
        tables: <ImportTableDraft>[
          _table(sourceName: 'alpha', transformPlan: _transformedPlan),
          _table(sourceName: 'beta'),
        ],
      );

      final first = buildImportLineageGraph(recipe: recipe);
      final second = buildImportLineageGraph(recipe: recipe);

      expect(
        first.nodes.map((node) => node.id).toList(),
        second.nodes.map((node) => node.id).toList(),
      );
      expect(
        first.nodes.map((node) => node.detail).toList(),
        second.nodes.map((node) => node.detail).toList(),
      );
      expect(first.width, second.width);
      expect(first.height, second.height);
      for (var index = 0; index < first.layouts.length; index++) {
        final left = first.layouts[index];
        final right = second.layouts[index];
        expect(left.node.id, right.node.id);
        expect(left.x, right.x);
        expect(left.y, right.y);
        expect(left.width, right.width);
        expect(left.height, right.height);
      }
    });
  });

  group('format labels', () {
    test('maps common import format keys to readable labels', () {
      expect(importFormatLabelForKey(ImportFormatKey.csv), 'CSV');
      expect(importFormatLabelForKey(ImportFormatKey.tsv), 'TSV');
      expect(importFormatLabelForKey(ImportFormatKey.json), 'JSON');
      expect(importFormatLabelForKey(ImportFormatKey.sqlDump), 'SQL Dump');
      expect(importFormatLabelForKey(ImportFormatKey.parquet), 'Parquet');
      expect(importFormatLabelForKey(ImportFormatKey.unknown), 'Unknown');
    });
  });
}
