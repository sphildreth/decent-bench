import 'dart:convert';

import 'package:decent_bench/features/workspace/domain/query_performance_baselines.dart';
import 'package:flutter_test/flutter_test.dart';

PerformanceEnvironment _environment() {
  return const PerformanceEnvironment(
    engineVersion: '2.18.0',
    platform: 'linux',
    machineLabel: 'ci-runner',
  );
}

QueryPerformanceBaseline _baseline({
  String id = 'baseline-1',
  String name = 'Tasks by status',
  String sql = "SELECT * FROM tasks WHERE status = 'Open'",
  String parameterJson = '[]',
  double medianMs = 100,
  int sampleCount = 3,
  double tolerancePercent = kDefaultPerformanceTolerancePercent,
  PerformanceEnvironment? environment,
  String datasetSignature = 'schema=1;rows=42',
  DateTime? recordedAt,
}) {
  return QueryPerformanceBaseline(
    id: id,
    name: name,
    sql: sql,
    parameterJson: parameterJson,
    medianMs: medianMs,
    sampleCount: sampleCount,
    tolerancePercent: tolerancePercent,
    environment: environment ?? _environment(),
    datasetSignature: datasetSignature,
    recordedAt: recordedAt ?? DateTime.utc(2026, 12, 8, 10, 30),
  );
}

void main() {
  group('PerformanceEnvironment', () {
    test('round-trips through JSON', () {
      final environment = _environment();
      final restored = PerformanceEnvironment.fromJson(environment.toJson());

      expect(restored, environment);
      expect(restored.engineVersion, '2.18.0');
      expect(restored.platform, 'linux');
      expect(restored.machineLabel, 'ci-runner');
    });

    test('tolerates missing JSON fields', () {
      final restored = PerformanceEnvironment.fromJson(
        const <String, Object?>{},
      );
      expect(restored.isEmpty, isTrue);
      expect(restored.label, 'Unknown environment');
    });

    test('joins the populated parts for display', () {
      expect(_environment().label, '2.18.0 · linux · ci-runner');
      expect(const PerformanceEnvironment(platform: 'macos').label, 'macos');
    });
  });

  group('QueryPerformanceBaseline', () {
    test('round-trips every field through JSON', () {
      final baseline = _baseline(
        parameterJson: '[7]',
        medianMs: 123.45,
        sampleCount: 5,
        tolerancePercent: 15,
        datasetSignature: 'schema=2;rows=1000',
      );
      final restored = QueryPerformanceBaseline.fromJson(baseline.toJson());

      expect(restored.id, baseline.id);
      expect(restored.name, baseline.name);
      expect(restored.sql, baseline.sql);
      expect(restored.parameterJson, '[7]');
      expect(restored.medianMs, 123.45);
      expect(restored.sampleCount, 5);
      expect(restored.tolerancePercent, 15);
      expect(restored.environment, _environment());
      expect(restored.datasetSignature, 'schema=2;rows=1000');
      expect(restored.recordedAt, baseline.recordedAt);
    });

    test('writes snake_case JSON keys and a UTC timestamp', () {
      final baseline = _baseline(recordedAt: DateTime.utc(2026, 12, 8, 16, 45));
      final json = baseline.toJson();

      expect(json['median_ms'], 100);
      expect(json['sample_count'], 3);
      expect(json['tolerance_percent'], 25);
      expect(json['parameter_json'], '[]');
      expect(json['dataset_signature'], 'schema=1;rows=42');
      expect(json['recorded_at'], '2026-12-08T16:45:00.000Z');
      expect(json['environment'], isA<Map<String, Object?>>());
    });

    test('defaults tolerated values when JSON fields are absent', () {
      final restored = QueryPerformanceBaseline.fromJson(
        const <String, Object?>{'id': 'b', 'sql': 'SELECT 1'},
      );
      expect(restored.name, 'b');
      expect(restored.medianMs, 0);
      expect(restored.sampleCount, 1);
      expect(restored.tolerancePercent, kDefaultPerformanceTolerancePercent);
      expect(restored.environment.isEmpty, isTrue);
      expect(
        restored.recordedAt,
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      );
    });

    test('copyWith replaces only the supplied fields', () {
      final baseline = _baseline();
      final updated = baseline.copyWith(name: 'Renamed', medianMs: 80);

      expect(updated.name, 'Renamed');
      expect(updated.medianMs, 80);
      expect(updated.id, baseline.id);
      expect(updated.sql, baseline.sql);
      expect(updated.recordedAt, baseline.recordedAt);
    });
  });

  group('PerformanceBaselineLibrary', () {
    test('round-trips through encode/decode', () {
      final library = PerformanceBaselineLibrary.empty
          .upsert(_baseline(id: 'one', name: 'One'))
          .upsert(_baseline(id: 'two', name: 'Two', medianMs: 250));
      final restored = PerformanceBaselineLibrary.decode(library.encode());

      expect(restored.version, kPerformanceBaselineLibraryVersion);
      expect(restored.baselines, hasLength(2));
      expect(restored.byId('one')?.name, 'One');
      expect(restored.byId('two')?.medianMs, 250);
    });

    test('rejects an unsupported library version', () {
      expect(
        () => PerformanceBaselineLibrary.fromJson(const <String, Object?>{
          'library_version': 99,
          'baselines': [],
        }),
        throwsFormatException,
      );
    });

    test('rejects a non-array baselines field', () {
      expect(
        () => PerformanceBaselineLibrary.fromJson(const <String, Object?>{
          'library_version': 1,
          'baselines': <String, Object?>{},
        }),
        throwsFormatException,
      );
    });

    test('upsert replaces a baseline with the same id', () {
      final library = PerformanceBaselineLibrary.empty
          .upsert(_baseline(id: 'one', medianMs: 100))
          .upsert(_baseline(id: 'one', medianMs: 75));

      expect(library.baselines, hasLength(1));
      expect(library.byId('one')?.medianMs, 75);
    });

    test('upsert keeps the collection sorted by name', () {
      final library = PerformanceBaselineLibrary.empty
          .upsert(_baseline(id: 'c', name: 'Charlie'))
          .upsert(_baseline(id: 'a', name: 'Alpha'))
          .upsert(_baseline(id: 'b', name: 'Bravo'));

      expect(library.baselines.map((baseline) => baseline.name), <String>[
        'Alpha',
        'Bravo',
        'Charlie',
      ]);
    });

    test('remove drops the matching baseline and ignores unknown ids', () {
      final library = PerformanceBaselineLibrary.empty
          .upsert(_baseline(id: 'one'))
          .upsert(_baseline(id: 'two'));

      final removed = library.remove('one').remove('missing');
      expect(removed.byId('one'), isNull);
      expect(removed.byId('two'), isNotNull);
      expect(removed.baselines, hasLength(1));
    });

    test('findByQuery normalizes SQL whitespace and case', () {
      final library = PerformanceBaselineLibrary.empty.upsert(
        _baseline(sql: "SELECT * FROM tasks\nWHERE status = 'Open'"),
      );

      expect(
        library.findByQuery(
          "select *\n  from tasks where status = 'Open'",
          '[]',
        ),
        isNotNull,
      );
    });

    test('findByQuery preserves string literal case', () {
      final library = PerformanceBaselineLibrary.empty.upsert(
        _baseline(sql: "SELECT * FROM tasks WHERE status = 'Open'"),
      );

      expect(
        library.findByQuery("select * from tasks where status = 'open'", '[]'),
        isNull,
      );
    });

    test('findByQuery canonicalizes parameter JSON', () {
      final library = PerformanceBaselineLibrary.empty.upsert(
        _baseline(parameterJson: '{"b": 2, "a": 1}'),
      );

      expect(
        library.findByQuery(_baseline().sql, '{ "a": 1, "b": 2 }'),
        isNotNull,
      );
    });

    test('findByQuery returns the most recently recorded match', () {
      final library = PerformanceBaselineLibrary.empty
          .upsert(
            _baseline(
              id: 'old',
              name: 'Old',
              medianMs: 200,
              recordedAt: DateTime.utc(2026, 12, 1),
            ),
          )
          .upsert(
            _baseline(
              id: 'new',
              name: 'New',
              medianMs: 100,
              recordedAt: DateTime.utc(2026, 12, 8),
            ),
          );

      expect(library.findByQuery(_baseline().sql, '[]')?.id, 'new');
    });

    test('retains at most the 200 most recent baselines', () {
      var library = PerformanceBaselineLibrary.empty;
      final start = DateTime.utc(2026, 1, 1);
      for (var index = 0; index < 205; index++) {
        library = library.upsert(
          _baseline(
            id: 'baseline-$index',
            name: 'Baseline $index',
            recordedAt: start.add(Duration(minutes: index)),
          ),
        );
      }

      expect(library.baselines, hasLength(kPerformanceBaselineLibraryCap));
      for (var index = 0; index < 5; index++) {
        expect(library.byId('baseline-$index'), isNull);
      }
      expect(library.byId('baseline-5'), isNotNull);
      expect(library.byId('baseline-204'), isNotNull);
    });

    test('decode enforces the retention cap for over-cap documents', () {
      final start = DateTime.utc(2026, 1, 1);
      final document = <String, Object?>{
        'library_version': kPerformanceBaselineLibraryVersion,
        'baselines': <Map<String, Object?>>[
          for (var index = 0; index < 205; index++)
            _baseline(
              id: 'decoded-$index',
              name: 'Decoded $index',
              recordedAt: start.add(Duration(minutes: index)),
            ).toJson(),
        ],
      };

      final decoded = PerformanceBaselineLibrary.decode(jsonEncode(document));

      expect(decoded.baselines, hasLength(kPerformanceBaselineLibraryCap));
      expect(decoded.byId('decoded-0'), isNull);
      expect(decoded.byId('decoded-204'), isNotNull);
    });
  });

  group('compareToBaseline', () {
    test('reports withinTolerance inside the band', () {
      final comparison = compareToBaseline(
        baseline: _baseline(medianMs: 100),
        currentMs: 110,
      );

      expect(comparison.status, BaselineComparisonStatus.withinTolerance);
      expect(comparison.baselineMs, 100);
      expect(comparison.currentMs, 110);
      expect(comparison.deltaPercent, closeTo(10, 0.0001));
      expect(comparison.message, contains('Within tolerance'));
      expect(comparison.isRegression, isFalse);
    });

    test('treats the tolerance boundary as within tolerance', () {
      final slower = compareToBaseline(
        baseline: _baseline(medianMs: 100),
        currentMs: 125,
      );
      final faster = compareToBaseline(
        baseline: _baseline(medianMs: 100),
        currentMs: 75,
      );

      expect(slower.status, BaselineComparisonStatus.withinTolerance);
      expect(faster.status, BaselineComparisonStatus.withinTolerance);
    });

    test('reports a regression just outside the band', () {
      final comparison = compareToBaseline(
        baseline: _baseline(medianMs: 100),
        currentMs: 125.1,
      );

      expect(comparison.status, BaselineComparisonStatus.regression);
      expect(comparison.deltaPercent, closeTo(25.1, 0.0001));
      expect(comparison.isRegression, isTrue);
      expect(comparison.message, contains('Regression'));
      expect(comparison.message, contains('125.1 ms'));
      expect(comparison.message, contains('100 ms'));
    });

    test('reports an improvement just outside the band', () {
      final comparison = compareToBaseline(
        baseline: _baseline(medianMs: 100),
        currentMs: 74.9,
      );

      expect(comparison.status, BaselineComparisonStatus.improvement);
      expect(comparison.deltaPercent, closeTo(-25.1, 0.0001));
      expect(comparison.isImprovement, isTrue);
      expect(comparison.message, contains('Improvement'));
    });

    test('handles a zero baseline median without dividing by zero', () {
      final comparison = compareToBaseline(
        baseline: _baseline(medianMs: 0),
        currentMs: 10,
      );

      expect(comparison.status, BaselineComparisonStatus.newBaseline);
      expect(comparison.deltaPercent, 0);
      expect(comparison.message, contains('No usable baseline'));
      expect(comparison.isComparable, isFalse);
    });

    test('handles a negative baseline median', () {
      final comparison = compareToBaseline(
        baseline: _baseline(medianMs: -5),
        currentMs: 10,
      );

      expect(comparison.status, BaselineComparisonStatus.newBaseline);
      expect(comparison.deltaPercent, 0);
    });

    test('rejects non-finite or negative current measurements', () {
      for (final current in <double>[
        double.nan,
        double.infinity,
        double.negativeInfinity,
        -1,
      ]) {
        final comparison = compareToBaseline(
          baseline: _baseline(medianMs: 100),
          currentMs: current,
        );
        expect(
          comparison.status,
          BaselineComparisonStatus.newBaseline,
          reason: 'current=$current',
        );
        expect(comparison.deltaPercent, 0);
      }
    });

    test('supports a zero tolerance band', () {
      final equal = compareToBaseline(
        baseline: _baseline(medianMs: 100, tolerancePercent: 0),
        currentMs: 100,
      );
      final slower = compareToBaseline(
        baseline: _baseline(medianMs: 100, tolerancePercent: 0),
        currentMs: 100.01,
      );
      final faster = compareToBaseline(
        baseline: _baseline(medianMs: 100, tolerancePercent: 0),
        currentMs: 99.99,
      );

      expect(equal.status, BaselineComparisonStatus.withinTolerance);
      expect(slower.status, BaselineComparisonStatus.regression);
      expect(faster.status, BaselineComparisonStatus.improvement);
    });

    test('honors a custom tolerance', () {
      final within = compareToBaseline(
        baseline: _baseline(medianMs: 100, tolerancePercent: 50),
        currentMs: 140,
      );
      final outside = compareToBaseline(
        baseline: _baseline(medianMs: 100, tolerancePercent: 50),
        currentMs: 160,
      );

      expect(within.status, BaselineComparisonStatus.withinTolerance);
      expect(outside.status, BaselineComparisonStatus.regression);
    });

    test('falls back to the default band for a non-finite tolerance', () {
      final comparison = compareToBaseline(
        baseline: _baseline(medianMs: 100, tolerancePercent: double.nan),
        currentMs: 130,
      );

      expect(comparison.status, BaselineComparisonStatus.regression);
    });

    test('a zero current measurement is a full improvement', () {
      final comparison = compareToBaseline(
        baseline: _baseline(medianMs: 100),
        currentMs: 0,
      );

      expect(comparison.status, BaselineComparisonStatus.improvement);
      expect(comparison.deltaPercent, -100);
    });
  });

  group('medianMs', () {
    test('returns the middle value for odd counts', () {
      expect(medianMs(<double>[30, 10, 20]), 20);
      expect(medianMs(<double>[5]), 5);
      expect(medianMs(<double>[0]), 0);
    });

    test('averages the two middle values for even counts', () {
      expect(medianMs(<double>[40, 10, 30, 20]), 25);
      expect(medianMs(<double>[1, 2]), 1.5);
    });

    test('returns zero for an empty list', () {
      expect(medianMs(const <double>[]), 0);
    });

    test('ignores non-finite and negative samples', () {
      expect(medianMs(<double>[1, double.nan, -1, double.infinity, 3]), 2);
      expect(medianMs(<double>[-1, double.nan]), 0);
    });
  });

  group('baselineKey', () {
    test('ignores whitespace and case outside literals', () {
      expect(
        baselineKey('SELECT *\n  FROM tasks WHERE id = 1', '[]'),
        baselineKey('select * from tasks where id = 1', '[ ]'),
      );
    });

    test('preserves string literal case', () {
      expect(
        baselineKey("SELECT * FROM tasks WHERE status = 'Open'", '[]'),
        isNot(baselineKey("select * from tasks where status = 'open'", '[]')),
      );
    });

    test('preserves whitespace inside string literals', () {
      expect(
        baselineKey("SELECT * FROM tasks WHERE name = 'A B'", '[]'),
        isNot(baselineKey("select * from tasks where name = 'A  B'", '[]')),
      );
    });

    test('canonicalizes parameter JSON object key order', () {
      expect(
        baselineKey('SELECT 1', '{"b": 2, "a": 1}'),
        baselineKey('select 1', '{ "a": 1, "b": 2 }'),
      );
    });

    test('preserves parameter string values', () {
      expect(
        baselineKey('SELECT ?', '["Open"]'),
        isNot(baselineKey('select ?', '["open"]')),
      );
    });

    test('falls back to trimmed text for invalid parameter JSON', () {
      expect(
        baselineKey('SELECT 1', ' {not json} '),
        baselineKey('select 1', '{not json}'),
      );
    });

    test('treats absent and whitespace-only parameters the same', () {
      expect(baselineKey('SELECT 1', ''), baselineKey('select 1', '   '));
    });

    test('handles escaped and doubled quotes inside literals', () {
      expect(
        baselineKey("SELECT 'it''s', 'a\\'b'", '[]'),
        baselineKey("  select   'it''s',   'a\\'b'  ", '[]'),
      );
    });
  });
}
