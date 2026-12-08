import 'package:decent_bench/features/workspace/domain/explain_plan_visualization.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('summarizes scans, joins, sorts, and aggregates', () {
    final visualization = buildExplainPlanVisualization(<Map<String, Object?>>[
      <String, Object?>{
        'query_plan': 'SCAN customers\n  FILTER city = \'London\'\n  NESTED LOOP JOIN orders\n  SORT\n  AGGREGATE',
      },
    ], 'query_plan');
    final summary = explainPlanSummary(visualization);
    expect(summary, contains('step(s)'));
    expect(summary, contains('customers'));
    expect(summary, contains('join'));
    expect(summary, contains('sorts'));
    expect(summary, contains('aggregates'));
    expect(summary, contains('full scan'));
    expect(summary, contains('nested-loop'));
  });

  test('recognizes index access', () {
    final visualization = buildExplainPlanVisualization(<Map<String, Object?>>[
      <String, Object?>{
        'query_plan': 'SEARCH orders USING INDEX idx_orders_customer_id',
      },
    ], 'query_plan');
    final summary = explainPlanSummary(visualization);
    expect(summary, contains('idx_orders_customer_id'));
    expect(summary, isNot(contains('full scan')));
  });

  test('handles empty plans', () {
    final visualization = buildExplainPlanVisualization(
      const <Map<String, Object?>>[],
      'query_plan',
    );
    expect(explainPlanSummary(visualization), contains('No execution plan'));
  });
}
