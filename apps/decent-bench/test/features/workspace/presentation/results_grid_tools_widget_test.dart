import 'package:decent_bench/app/theme.dart';
import 'package:decent_bench/app/theme_system/theme_presets.dart';
import 'package:decent_bench/features/workspace/domain/query_tab_models.dart';
import 'package:decent_bench/features/workspace/domain/workspace_shell_preferences.dart';
import 'package:decent_bench/features/workspace/domain/results_grid_tools.dart';
import 'package:decent_bench/features/workspace/presentation/shell/results_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  QueryTabState tab() {
    return QueryTabState.initial(id: 'query-tab-1', title: 'Query 1').copyWith(
      lastSql: 'SELECT id, name FROM people',
      resultColumns: const <String>['id', 'name'],
      resultRows: const <Map<String, Object?>>[
        <String, Object?>{'id': 1, 'name': 'Ada'},
        <String, Object?>{'id': 2, 'name': 'Lin'},
      ],
    );
  }

  Widget harness({
    required ResultsGridInteractionState state,
    ValueChanged<String>? onFindChanged,
  }) {
    final verticalScrollController = ScrollController();
    final horizontalScrollController = ScrollController();
    addTearDown(() {
      verticalScrollController.dispose();
      horizontalScrollController.dispose();
    });
    return MaterialApp(
      theme: buildDecentBenchTheme(buildEmergencyTheme()),
      home: Scaffold(
        body: SizedBox(
          width: 1200,
          height: 600,
          child: ResultsPane(
            activeTab: tab(),
            activeResultsTab: ResultsPaneTab.results,
            verticalScrollController: verticalScrollController,
            horizontalScrollController: horizontalScrollController,
            interactionState: state,
            onResultsTabChanged: (_) {},
            onLoadNextPage: () {},
            onSelectCell: (_, _) {},
            onShowCellMenu: (_, _, _) {},
            onSelectRow: (_) {},
            onTogglePinnedColumn: (_) {},
            onShowColumnStatistics: (_) {},
            onResultsFindChanged: onFindChanged,
            onResultsFindNext: () {},
            onResultsFindPrevious: () {},
            onClearResultsFilter: () {},
            onClearResultsSort: () {},
            onOpenResultsConditionalFormat: () {},
            usePlaceholderContent: false,
            tableEditabilityLabel: 'Read-only results',
          ),
        ),
      ),
    );
  }

  testWidgets('renders only rows that match the page filter', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      harness(
        state: const ResultsGridInteractionState(
          pageFilter: ResultsPageFilter(column: 'name', value: 'Ada'),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Ada'), findsWidgets);
    expect(find.text('Lin'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('results.filter.chip')),
      findsOneWidget,
    );
    expect(find.textContaining('Filter name = Ada'), findsOneWidget);
  });

  testWidgets('reverses row order for a descending page sort', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      harness(
        state: const ResultsGridInteractionState(
          pageSort: ResultsPageSort(column: 'id', ascending: false),
        ),
      ),
    );
    await tester.pump();

    final ada = tester.getTopLeft(find.text('Ada')).dy;
    final lin = tester.getTopLeft(find.text('Lin')).dy;
    expect(ada, greaterThan(lin));
    expect(
      find.byKey(const ValueKey<String>('results.sort.chip')),
      findsOneWidget,
    );
    expect(find.textContaining('Sort id DESC'), findsOneWidget);
  });

  testWidgets('find field reports changes', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    String? changed;
    await tester.pumpWidget(
      harness(
        state: const ResultsGridInteractionState(),
        onFindChanged: (value) => changed = value,
      ),
    );
    await tester.pump();

    await tester.enterText(
      find.byKey(const ValueKey<String>('results.find.field')),
      'Ada',
    );
    expect(changed, 'Ada');
  });

  testWidgets('exposes cell and row semantics', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      harness(state: const ResultsGridInteractionState()),
    );
    await tester.pump();

    expect(find.bySemanticsLabel(RegExp('name')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp(r'Row\s*1')), findsOneWidget);
    handle.dispose();
  });
}
