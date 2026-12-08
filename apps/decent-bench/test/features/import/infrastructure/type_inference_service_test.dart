import 'dart:typed_data';

import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/domain/import_type_profiles.dart';
import 'package:decent_bench/features/import/infrastructure/type_inference_service.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime _epoch = DateTime.utc(2026, 12, 8);

void main() {
  const service = TypeInferenceService();

  test('infers common DecentDB target types', () {
    expect(service.inferTargetType(<Object?>['1', '2', '3']), 'INTEGER');
    expect(service.inferTargetType(<Object?>['true', 'false']), 'BOOLEAN');
    expect(
      service.inferTargetType(<Object?>['2026-03-11T04:00:00Z']),
      'TIMESTAMP',
    );
    expect(
      service.inferTargetType(<Object?>[
        'd290f1ee-6c54-4b01-90e6-d701748f0851',
      ]),
      'UUID',
    );
    expect(service.inferTargetType(<Object?>[Uint8List(2)]), 'BLOB');
  });

  test('keeps leading-zero identifiers as text', () {
    expect(service.inferTargetType(<Object?>['0012', '0013']), 'TEXT');
  });

  test('uses column-name hints for booleans and timestamps', () {
    expect(
      service.inferTargetType(<Object?>[
        '0',
        '1',
        '0',
      ], columnName: 'bool_flag'),
      'BOOLEAN',
    );
    expect(
      service.inferTargetType(<Object?>['0', '0', '0'], columnName: 'zero'),
      'INTEGER',
    );
    expect(
      service.inferTargetType(<Object?>[
        '1705315800',
        '1708437930',
      ], columnName: 'unix_timestamp'),
      'TIMESTAMP',
    );
    expect(
      service.inferTargetType(<Object?>[
        '01/15/2024',
        '02/20/2024',
      ], columnName: 'us_date'),
      'TIMESTAMP',
    );
    expect(
      service.inferTargetType(<Object?>[
        '15.01.2024',
        '20.02.2024',
      ], columnName: 'eu_date'),
      'TIMESTAMP',
    );
    expect(
      service.inferTargetType(<Object?>[
        '10:30:00',
        '14:45:30',
      ], columnName: 'time_col'),
      'TIMESTAMP',
    );
  });

  test('infers decimal and float edge-case columns safely', () {
    expect(
      service.inferTargetType(<Object?>[
        '98066.01',
        '13944.24',
        '0.00',
      ], columnName: 'numeric_col'),
      'DECIMAL(18,6)',
    );
    expect(
      service.inferTargetType(<Object?>[
        'Infinity',
        'INF',
        '1.79E+308',
        '1.0E+999',
      ], columnName: 'infinity'),
      'FLOAT64',
    );
    expect(
      service.inferTargetType(<Object?>['NaN', '#NUM!'], columnName: 'nan'),
      'FLOAT64',
    );
  });

  test('sanitizes and deduplicates identifiers', () {
    expect(
      service.distinctTargetNames(<String>[
        'Order ID',
        'Order ID',
        '2nd value',
      ], fallbackPrefix: 'column'),
      <String>['Order_ID', 'Order_ID_2', 'column_2nd_value'],
    );
  });

  test('infers ISO date-only columns as DATE', () {
    expect(
      service.inferTargetType(<Object?>['2026-03-11', '2026-12-01']),
      'DATE',
    );
    expect(
      service.inferTargetType(<Object?>['2026-03-11T04:00:00Z']),
      'TIMESTAMP',
    );
  });

  test('infers currency notation as decimal and normalizes it', () {
    expect(
      service.inferTargetType(<Object?>[r'$1,234.56', r'($20.00)', 'USD 5']),
      'DECIMAL(18,2)',
    );
    expect(service.coerceValue(r'$1,234.56', 'DECIMAL(18,2)'), '1234.56');
    expect(service.coerceValue(r'($20.00)', 'DECIMAL(18,2)'), '-20.00');
    expect(service.coerceValue('1.234,56 EUR', 'DECIMAL(18,2)'), '1234.56');
  });

  test('infers low-cardinality categorical columns as ENUM', () {
    final values = <Object?>[
      for (var i = 0; i < 6; i++) ...[
        'pending',
        'completed',
        'cancelled',
        'shipped',
      ],
    ];
    final inference = service.inferColumnType(
      values,
      columnName: 'order_status',
    );
    expect(
      inference.targetType,
      "ENUM('cancelled','completed','pending','shipped')",
    );
    expect(inference.suggestions, <String>[
      'cancelled',
      'completed',
      'pending',
      'shipped',
    ]);
    // Enum is surfaced as a recommendation; the safe default stays TEXT.
    expect(service.inferTargetType(values, columnName: 'order_status'), 'TEXT');
    expect(
      service.coerceValue('pending', "ENUM('pending','shipped')"),
      'pending',
    );
  });

  test('detects geo notation without forcing a lossy spatial cast', () {
    final wkt = service.inferColumnType(<Object?>[
      'POINT(1 2)',
      'LINESTRING(0 0, 1 1)',
    ]);
    expect(wkt.targetType, 'TEXT');
    expect(wkt.kind, 'geo');
    expect(wkt.suggestions, contains('WKT'));

    final geoJson = service.inferColumnType(<Object?>[
      '{"type":"Point","coordinates":[1,2]}',
    ]);
    expect(geoJson.kind, 'geo');
    expect(geoJson.suggestions, contains('GeoJSON'));
  });

  test('uses column-name patterns to keep identifiers as text', () {
    expect(
      service.inferColumnType(<Object?>[
        '5551234567',
      ], columnName: 'phone').targetType,
      'TEXT',
    );
    expect(
      service.inferColumnType(<Object?>[
        '00501',
      ], columnName: 'postal_code').targetType,
      'TEXT',
    );
    expect(
      service.inferColumnType(<Object?>[
        'a@example.com',
      ], columnName: 'email').kind,
      'email',
    );
  });

  test('reports reason and confidence on inferred columns', () {
    final columns = service.inferColumns(
      <Map<String, Object?>>[
        <String, Object?>{'amount': r'$5.00'},
        <String, Object?>{'amount': r'$7.50'},
      ],
      <String>{'amount'},
    );
    expect(columns, hasLength(1));
    expect(columns.single.inferredTargetType, 'DECIMAL(18,2)');
    expect(columns.single.inferenceReason, contains('currency'));
    expect(columns.single.inferenceConfidence, greaterThan(0.5));
  });

  test('applies a saved type profile without hiding the inference', () {
    final columns = service.inferColumns(
      <Map<String, Object?>>[
        <String, Object?>{'created_at': '2026-03-11', 'amount': '5'},
        <String, Object?>{'created_at': '2026-03-12', 'amount': '7'},
      ],
      <String>{'created_at', 'amount'},
    );
    final profile = ImportTypeProfile(
      id: 'p1',
      name: 'Sales export',
      rules: <ImportTypeProfileRule>[
        ImportTypeProfileRule(
          columnPattern: '*_at',
          targetType: 'TIMESTAMP',
          priority: 1,
        ),
        ImportTypeProfileRule(
          columnPattern: 'amount',
          targetType: 'DECIMAL(18,2)',
        ),
      ],
      createdAt: _epoch,
      updatedAt: _epoch,
    );
    final applied = service.applyTypeProfile(
      columns: columns,
      profile: profile,
    );
    final byName = <String, ImportColumnDraft>{
      for (final column in applied) column.sourceName: column,
    };
    expect(byName['created_at']!.targetType, 'TIMESTAMP');
    expect(byName['created_at']!.inferredTargetType, 'DATE');
    expect(byName['amount']!.targetType, 'DECIMAL(18,2)');
    expect(byName['amount']!.inferenceReason, contains('Sales export'));
  });
}
