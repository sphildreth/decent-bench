import 'package:decent_bench/features/workspace/domain/query_performance_baselines.dart';
import 'package:decent_bench/features/workspace/presentation/performance_baseline_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

QueryPerformanceBaseline _baseline({
  String id = 'baseline-1',
  String name = 'Tasks by status',
  String sql = "SELECT * FROM tasks WHERE status = 'Open';",
  String parameterJson = '[]',
  double medianMs = 100,
  int sampleCount = 4,
  double tolerancePercent = 25,
}) {
  return QueryPerformanceBaseline(
    id: id,
    name: name,
    sql: sql,
    parameterJson: parameterJson,
    medianMs: medianMs,
    sampleCount: sampleCount,
    tolerancePercent: tolerancePercent,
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
  TestWidgetsFlutterBinding.ensureInitialized();

  void useLargeSurface(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('shows an empty state and records the active query', (
    tester,
  ) async {
    useLargeSurface(tester);

    var library = PerformanceBaselineLibrary.empty;
    var visible = <QueryPerformanceBaseline>[];
    final measureCalls = <(String, String)>[];
    QueryPerformanceBaseline? saved;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return PerformanceBaselineDialog(
                library: library,
                visibleBaselines: visible,
                activeSql: 'SELECT 1;',
                activeParameterJson: '[7]',
                environment: const PerformanceEnvironment(
                  engineVersion: '2.18.0',
                  platform: 'linux',
                  machineLabel: 'test-host',
                ),
                datasetSignature: 'schema=1;rows=10',
                onMeasure: (sql, parameterJson) async {
                  measureCalls.add((sql, parameterJson));
                  return 100.0;
                },
                onSave: (baseline) async {
                  saved = baseline;
                  library = library.upsert(baseline);
                  visible = <QueryPerformanceBaseline>[baseline];
                  setState(() {});
                },
                onDelete: (id) async {
                  library = library.remove(id);
                  visible = <QueryPerformanceBaseline>[];
                  setState(() {});
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.textContaining('No performance baselines recorded yet'),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('performanceBaseline.record')),
    );
    await tester.pumpAndSettle();

    expect(measureCalls, hasLength(1));
    expect(measureCalls.single.$1, 'SELECT 1;');
    expect(measureCalls.single.$2, '[7]');
    expect(saved, isNotNull);
    expect(saved!.sql, 'SELECT 1;');
    expect(saved!.parameterJson, '[7]');
    expect(saved!.medianMs, 100);
    expect(saved!.sampleCount, 1);
    expect(saved!.tolerancePercent, kDefaultPerformanceTolerancePercent);
    expect(saved!.environment.engineVersion, '2.18.0');
    expect(saved!.environment.machineLabel, 'test-host');
    expect(saved!.datasetSignature, 'schema=1;rows=10');

    expect(
      find.byKey(ValueKey<String>('performanceBaseline.item.${saved!.id}')),
      findsOneWidget,
    );
    expect(find.text('SELECT 1;'), findsOneWidget);
    expect(find.textContaining('Median 100 ms'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('performanceBaseline.status')),
      findsOneWidget,
    );
  });

  testWidgets('shows baseline metadata and reports compare outcomes', (
    tester,
  ) async {
    useLargeSurface(tester);

    final baseline = _baseline(tolerancePercent: 30);
    var current = 150.0;
    final measured = <(String, String)>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PerformanceBaselineDialog(
            library: PerformanceBaselineLibrary.empty.upsert(baseline),
            visibleBaselines: <QueryPerformanceBaseline>[baseline],
            activeSql: 'SELECT 2;',
            activeParameterJson: '[]',
            onMeasure: (sql, parameterJson) async {
              measured.add((sql, parameterJson));
              return current;
            },
            onSave: (baseline) async {},
            onDelete: (id) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tasks by status'), findsOneWidget);
    expect(
      find.text('Median 100 ms · ±30% tolerance · 4 samples'),
      findsOneWidget,
    );
    expect(find.text('2.18.0 · linux · ci-runner'), findsOneWidget);
    expect(find.text('Dataset: schema=1;rows=42'), findsOneWidget);

    final compare = find.byKey(
      const ValueKey<String>('performanceBaseline.compare.baseline-1'),
    );

    await tester.tap(compare);
    await tester.pumpAndSettle();

    expect(measured.last.$1, baseline.sql);
    expect(measured.last.$2, baseline.parameterJson);
    expect(find.textContaining('Regression:'), findsOneWidget);
    expect(
      find.byKey(
        const ValueKey<String>('performanceBaseline.comparison.baseline-1'),
      ),
      findsOneWidget,
    );

    current = 110;
    await tester.tap(compare);
    await tester.pumpAndSettle();
    expect(find.textContaining('Within tolerance:'), findsOneWidget);

    current = 50;
    await tester.tap(compare);
    await tester.pumpAndSettle();
    expect(find.textContaining('Improvement:'), findsOneWidget);
  });

  testWidgets('deletes a baseline through the injected callback', (
    tester,
  ) async {
    useLargeSurface(tester);

    final baseline = _baseline();
    var library = PerformanceBaselineLibrary.empty.upsert(baseline);
    var visible = <QueryPerformanceBaseline>[baseline];
    String? deleted;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              return PerformanceBaselineDialog(
                library: library,
                visibleBaselines: visible,
                activeSql: baseline.sql,
                activeParameterJson: baseline.parameterJson,
                onMeasure: (sql, parameterJson) async => 100.0,
                onSave: (baseline) async {},
                onDelete: (id) async {
                  deleted = id;
                  library = library.remove(id);
                  visible = <QueryPerformanceBaseline>[];
                  setState(() {});
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('performanceBaseline.item.baseline-1')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(
        const ValueKey<String>('performanceBaseline.delete.baseline-1'),
      ),
    );
    await tester.pumpAndSettle();

    expect(deleted, 'baseline-1');
    expect(
      find.byKey(const ValueKey<String>('performanceBaseline.item.baseline-1')),
      findsNothing,
    );
    expect(
      find.textContaining('No performance baselines recorded yet'),
      findsOneWidget,
    );
  });

  testWidgets('refuses to record an empty active query', (tester) async {
    useLargeSurface(tester);

    var measureCalls = 0;
    var saveCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PerformanceBaselineDialog(
            library: PerformanceBaselineLibrary.empty,
            visibleBaselines: const <QueryPerformanceBaseline>[],
            activeSql: '   ',
            activeParameterJson: '[]',
            onMeasure: (sql, parameterJson) async {
              measureCalls++;
              return 10;
            },
            onSave: (baseline) async {
              saveCalls++;
            },
            onDelete: (id) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('performanceBaseline.record')),
    );
    await tester.pumpAndSettle();

    expect(measureCalls, 0);
    expect(saveCalls, 0);
    expect(find.textContaining('The active query has no SQL'), findsOneWidget);
  });

  testWidgets('reports measurement failures without saving', (tester) async {
    useLargeSurface(tester);

    var saveCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PerformanceBaselineDialog(
            library: PerformanceBaselineLibrary.empty,
            visibleBaselines: const <QueryPerformanceBaseline>[],
            activeSql: 'SELECT 1;',
            activeParameterJson: '[]',
            onMeasure: (sql, parameterJson) async {
              throw StateError('boom');
            },
            onSave: (baseline) async {
              saveCalls++;
            },
            onDelete: (id) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('performanceBaseline.record')),
    );
    await tester.pumpAndSettle();

    expect(saveCalls, 0);
    expect(
      find.textContaining('Could not record the baseline'),
      findsOneWidget,
    );
  });

  testWidgets('rejects an unusable measured duration', (tester) async {
    useLargeSurface(tester);

    var saveCalls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PerformanceBaselineDialog(
            library: PerformanceBaselineLibrary.empty,
            visibleBaselines: const <QueryPerformanceBaseline>[],
            activeSql: 'SELECT 1;',
            activeParameterJson: '[]',
            onMeasure: (sql, parameterJson) async => double.nan,
            onSave: (baseline) async {
              saveCalls++;
            },
            onDelete: (id) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey<String>('performanceBaseline.record')),
    );
    await tester.pumpAndSettle();

    expect(saveCalls, 0);
    expect(find.textContaining('unusable duration'), findsOneWidget);
  });
}
