import 'package:decent_bench/features/import/domain/import_transforms.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Object? evaluate(
    String name,
    List<ImportExpression> arguments, {
    Map<String, Object?> row = const <String, Object?>{},
    List<String>? warnings,
  }) {
    return ImportExpression.call(
      name,
      arguments,
    ).evaluate(row, warnings: warnings, outputColumn: 'computed');
  }

  ImportExpression column(String name) => ImportExpression.column(name);
  ImportExpression literal(Object? value) => ImportExpression.literal(value);

  test('regexextract supports whole match and groups', () {
    final row = <String, Object?>{'email': 'Alice <alice@example.com>'};
    expect(
      evaluate('regexextract', <ImportExpression>[
        column('email'),
        literal(r'[a-z]+@[a-z.]+'),
      ], row: row),
      'alice@example.com',
    );
    expect(
      evaluate('regexextract', <ImportExpression>[
        column('email'),
        literal(r'([a-z]+)@([a-z.]+)'),
        literal(1),
      ], row: row),
      'alice',
    );
    expect(
      evaluate('regexextract', <ImportExpression>[
        column('email'),
        literal(r'([a-z]+)@([a-z.]+)'),
        literal(2),
      ], row: row),
      'example.com',
    );
  });

  test('regexextract reports invalid patterns and groups', () {
    final warnings = <String>[];
    expect(
      evaluate('regexextract', <ImportExpression>[
        literal('abc'),
        literal('(['),
      ], warnings: warnings),
      isNull,
    );
    expect(warnings.single, contains('invalid regular expression'));

    final groupWarnings = <String>[];
    expect(
      evaluate('regexextract', <ImportExpression>[
        literal('abc'),
        literal('(a)'),
        literal(4),
      ], warnings: groupWarnings),
      isNull,
    );
    expect(groupWarnings.single, contains('group'));
  });

  test('regexreplace replaces every match', () {
    expect(
      evaluate('regexreplace', <ImportExpression>[
        literal('a1b2c3'),
        literal(r'\d'),
        literal('#'),
      ]),
      'a#b#c#',
    );
  });

  test('splitpart uses one-based and negative indexes', () {
    expect(
      evaluate('splitpart', <ImportExpression>[
        literal('a,b,c'),
        literal(','),
        literal(1),
      ]),
      'a',
    );
    expect(
      evaluate('splitpart', <ImportExpression>[
        literal('a,b,c'),
        literal(','),
        literal(-1),
      ]),
      'c',
    );
    expect(
      evaluate('splitpart', <ImportExpression>[
        literal('a,b,c'),
        literal(','),
        literal(9),
      ]),
      isNull,
    );
  });

  test('join ignores nulls', () {
    expect(
      evaluate('join', <ImportExpression>[
        literal('-'),
        literal('a'),
        column('missing'),
        literal('b'),
      ]),
      'a-b',
    );
  });

  test('lookup maps keys and falls back to the trailing default', () {
    expect(
      evaluate('lookup', <ImportExpression>[
        literal('us'),
        literal('us'),
        literal('United States'),
        literal('ca'),
        literal('Canada'),
      ]),
      'United States',
    );
    expect(
      evaluate('lookup', <ImportExpression>[
        literal('xx'),
        literal('us'),
        literal('United States'),
        literal('unknown'),
      ]),
      'unknown',
    );
  });

  test('mapvalue applies a JSON object mapping', () {
    expect(
      evaluate('mapvalue', <ImportExpression>[
        literal('M'),
        literal('{"M":"Male","F":"Female"}'),
      ]),
      'Male',
    );
    expect(
      evaluate('mapvalue', <ImportExpression>[
        literal('X'),
        literal('{"M":"Male"}'),
      ]),
      'X',
    );
  });

  test('dateparse handles ISO, US, EU, Unix, and epoch millis', () {
    expect(
      evaluate('dateparse', <ImportExpression>[
        literal('2026-12-08T10:30:00Z'),
        literal('iso'),
      ]),
      '2026-12-08T10:30:00.000Z',
    );
    expect(
      evaluate('dateparse', <ImportExpression>[
        literal('12/08/2026'),
        literal('us'),
      ]),
      '2026-12-08T00:00:00.000Z',
    );
    expect(
      evaluate('dateparse', <ImportExpression>[
        literal('08.12.2026'),
        literal('eu'),
      ]),
      '2026-12-08T00:00:00.000Z',
    );
    expect(
      evaluate('dateparse', <ImportExpression>[
        literal('1765191600'),
        literal('unix'),
      ]),
      '2025-12-08T11:00:00.000Z',
    );
  });

  test('dateparse reports unparseable and unknown presets', () {
    final warnings = <String>[];
    expect(
      evaluate('dateparse', <ImportExpression>[
        literal('not-a-date'),
        literal('iso'),
      ], warnings: warnings),
      isNull,
    );
    expect(warnings.single, contains('could not parse'));

    final unknownWarnings = <String>[];
    expect(
      evaluate('dateparse', <ImportExpression>[
        literal('2026-12-08'),
        literal('klingon'),
      ], warnings: unknownWarnings),
      isNull,
    );
    expect(unknownWarnings.single, contains('unknown date preset'));
  });

  test('string helper functions', () {
    expect(evaluate('length', <ImportExpression>[literal('abcd')]), 4);
    expect(
      evaluate('contains', <ImportExpression>[
        literal('alice@example.com'),
        literal('@'),
      ]),
      isTrue,
    );
    expect(
      evaluate('startswith', <ImportExpression>[
        literal('alice'),
        literal('al'),
      ]),
      isTrue,
    );
    expect(
      evaluate('endswith', <ImportExpression>[literal('alice'), literal('ce')]),
      isTrue,
    );
  });
}
