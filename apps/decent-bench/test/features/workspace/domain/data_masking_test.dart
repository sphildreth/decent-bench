import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:decent_bench/features/workspace/domain/data_masking.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MaskingRule ruleFor(
    MaskingKind kind, {
    MaskingOptions options = const MaskingOptions(),
    String column = 'value',
  }) {
    return MaskingRule(column: column, kind: kind, options: options);
  }

  group('masking kinds', () {
    test('every kind preserves null', () {
      for (final kind in MaskingKind.values) {
        expect(applyMaskingRule(ruleFor(kind), null), isNull, reason: '$kind');
      }
    });

    test('redact replaces strings and non-strings', () {
      final rule = ruleFor(MaskingKind.redact);
      expect(applyMaskingRule(rule, 'secret'), '***');
      expect(applyMaskingRule(rule, 42), '***');
      expect(applyMaskingRule(rule, true), '***');
      expect(applyMaskingRule(rule, ''), '***');
    });

    test('redact honors a custom replacement', () {
      final rule = ruleFor(
        MaskingKind.redact,
        options: const MaskingOptions(replacement: '[redacted]'),
      );
      expect(applyMaskingRule(rule, 'secret'), '[redacted]');
    });
  });

  group('hash', () {
    test('hashes salt+value as sha256:<hex> deterministically', () {
      const options = MaskingOptions(salt: 'pepper');
      final rule = ruleFor(MaskingKind.hash, options: options);
      final expected =
          'sha256:'
          '${sha256.convert(utf8.encode('pepperalice')).toString()}';

      final first = applyMaskingRule(rule, 'alice');
      final second = applyMaskingRule(rule, 'alice');

      expect(first, expected);
      expect(second, first);
      expect(first, matches(RegExp(r'^sha256:[0-9a-f]{64}$')));
    });

    test('changing the salt changes the digest', () {
      final unsalted = applyMaskingRule(ruleFor(MaskingKind.hash), 'alice');
      final peppered = applyMaskingRule(
        ruleFor(
          MaskingKind.hash,
          options: const MaskingOptions(salt: 'pepper'),
        ),
        'alice',
      );
      expect(unsalted, isNot(peppered));
      expect(unsalted, 'sha256:${sha256.convert(utf8.encode('alice'))}');
    });

    test('empty salt is allowed but reported as not using salt', () {
      final rule = ruleFor(MaskingKind.hash);
      expect(rule.options.salt, isEmpty);
      expect(rule.hashUsesSalt, isFalse);
      expect(
        applyMaskingRule(rule, 'alice'),
        'sha256:${sha256.convert(utf8.encode('alice'))}',
      );
    });

    test('non-strings are hashed via formatCellValue', () {
      final rule = ruleFor(
        MaskingKind.hash,
        options: const MaskingOptions(salt: 'pepper'),
      );
      expect(
        applyMaskingRule(rule, 42),
        'sha256:${sha256.convert(utf8.encode('pepper42'))}',
      );
    });

    test('hashUsesSalt is true for salted hash and pseudonymize only', () {
      const salted = MaskingOptions(salt: 'pepper');
      expect(ruleFor(MaskingKind.hash, options: salted).hashUsesSalt, isTrue);
      expect(
        ruleFor(MaskingKind.pseudonymize, options: salted).hashUsesSalt,
        isTrue,
      );
      expect(ruleFor(MaskingKind.hash).hashUsesSalt, isFalse);
      expect(ruleFor(MaskingKind.pseudonymize).hashUsesSalt, isFalse);
      expect(
        ruleFor(MaskingKind.redact, options: salted).hashUsesSalt,
        isFalse,
      );
      expect(ruleFor(MaskingKind.email, options: salted).hashUsesSalt, isFalse);
    });
  });

  group('pseudonymize', () {
    test('is MASKED- plus the first 8 hex chars of the salted digest', () {
      const options = MaskingOptions(salt: 'pepper');
      final rule = ruleFor(MaskingKind.pseudonymize, options: options);
      final digest = sha256.convert(utf8.encode('pepperalice')).toString();
      final masked = applyMaskingRule(rule, 'alice');

      expect(masked, 'MASKED-${digest.substring(0, 8)}');
      expect(masked, startsWith('MASKED-'));
      expect((masked! as String).length, 'MASKED-'.length + 8);
      expect(applyMaskingRule(rule, 'alice'), masked);
    });

    test('salt and value both affect the pseudonym', () {
      final plain = ruleFor(MaskingKind.pseudonymize);
      final peppered = ruleFor(
        MaskingKind.pseudonymize,
        options: const MaskingOptions(salt: 'pepper'),
      );
      expect(
        applyMaskingRule(plain, 'alice'),
        isNot(applyMaskingRule(plain, 'bob')),
      );
      expect(
        applyMaskingRule(plain, 'alice'),
        isNot(applyMaskingRule(peppered, 'alice')),
      );
    });

    test('non-strings use formatCellValue', () {
      final rule = ruleFor(
        MaskingKind.pseudonymize,
        options: const MaskingOptions(salt: 'pepper'),
      );
      final digest = sha256.convert(utf8.encode('pepper42')).toString();
      expect(applyMaskingRule(rule, 42), 'MASKED-${digest.substring(0, 8)}');
    });
  });

  group('partial', () {
    test('keeps prefix and suffix and masks the middle', () {
      final rule = ruleFor(
        MaskingKind.partial,
        options: const MaskingOptions(keepPrefix: 2, keepSuffix: 2),
      );
      expect(applyMaskingRule(rule, 'abcdef'), 'ab**ef');
    });

    test('zero prefix/suffix masks the whole value', () {
      final rule = ruleFor(MaskingKind.partial);
      expect(applyMaskingRule(rule, 'abcdef'), '******');
      expect(applyMaskingRule(rule, 'a'), '*');
    });

    test('never reveals more than the input', () {
      final rule = ruleFor(
        MaskingKind.partial,
        options: const MaskingOptions(keepPrefix: 5, keepSuffix: 5),
      );
      expect(applyMaskingRule(rule, 'abc'), '***');
      expect(applyMaskingRule(rule, 'a'), '*');
      expect((applyMaskingRule(rule, 'abc')! as String).length, 3);

      final oneEach = ruleFor(
        MaskingKind.partial,
        options: const MaskingOptions(keepPrefix: 1, keepSuffix: 1),
      );
      for (final input in <String>['', 'a', 'ab', 'abc', 'abcdef']) {
        final masked = applyMaskingRule(oneEach, input)! as String;
        expect(masked.length, input.length, reason: input);
      }
    });

    test('empty string stays empty and short strings are fully masked', () {
      final rule = ruleFor(
        MaskingKind.partial,
        options: const MaskingOptions(keepPrefix: 1, keepSuffix: 1),
      );
      expect(applyMaskingRule(rule, ''), '');
      expect(applyMaskingRule(rule, 'a'), '*');
    });

    test('negative counts are clamped to zero', () {
      final rule = ruleFor(
        MaskingKind.partial,
        options: const MaskingOptions(keepPrefix: -2, keepSuffix: 1),
      );
      expect(applyMaskingRule(rule, 'abcdef'), '*****f');
    });

    test('non-strings are masked via formatCellValue', () {
      final rule = ruleFor(
        MaskingKind.partial,
        options: const MaskingOptions(keepPrefix: 1, keepSuffix: 1),
      );
      expect(applyMaskingRule(rule, 123456), '1****6');
    });
  });

  group('email', () {
    test('keeps the first local character and the full domain', () {
      final rule = ruleFor(MaskingKind.email);
      expect(applyMaskingRule(rule, 'alice@example.com'), 'a***@example.com');
      expect(applyMaskingRule(rule, 'a@example.com'), 'a***@example.com');
      expect(
        applyMaskingRule(rule, 'first.last+tag@sub.example.co.uk'),
        'f***@sub.example.co.uk',
      );
    });

    test('invalid emails fall back to redaction', () {
      final rule = ruleFor(MaskingKind.email);
      for (final invalid in <String>[
        'not-an-email',
        'a@b',
        'a@ example.com',
        '@example.com',
        'a@.com',
        '',
      ]) {
        expect(applyMaskingRule(rule, invalid), '***', reason: invalid);
      }
    });

    test('non-strings fall back to redaction, custom replacement honored', () {
      final rule = ruleFor(
        MaskingKind.email,
        options: const MaskingOptions(replacement: '[invalid]'),
      );
      expect(applyMaskingRule(rule, 42), '[invalid]');
      expect(applyMaskingRule(rule, 'not-an-email'), '[invalid]');
    });
  });

  group('name', () {
    test('keeps the first character of every word', () {
      final rule = ruleFor(MaskingKind.name);
      expect(applyMaskingRule(rule, 'Ada Lovelace'), 'A*** L***');
      expect(applyMaskingRule(rule, 'Madonna'), 'M***');
      expect(
        applyMaskingRule(rule, '  grace   brewster  murray '),
        'g*** b*** m***',
      );
    });

    test(
      'empty or word-less values and non-strings fall back to redaction',
      () {
        final rule = ruleFor(MaskingKind.name);
        expect(applyMaskingRule(rule, ''), '***');
        expect(applyMaskingRule(rule, '   '), '***');
        expect(applyMaskingRule(rule, 7), '***');
      },
    );
  });

  group('phone', () {
    test('keeps only the last two digits in ***-**-NN style', () {
      final rule = ruleFor(MaskingKind.phone);
      expect(applyMaskingRule(rule, '555-123-4567'), '***-**-67');
      expect(applyMaskingRule(rule, '+1 (555) 987-6543'), '***-**-43');
      expect(applyMaskingRule(rule, '(555) 000-0001'), '***-**-01');
    });

    test('one digit survives without inventing a second', () {
      final rule = ruleFor(MaskingKind.phone);
      expect(applyMaskingRule(rule, '5'), '***-**-*5');
      expect(applyMaskingRule(rule, 'call 5'), '***-**-*5');
    });

    test('values without digits and non-strings fall back to redaction', () {
      final rule = ruleFor(MaskingKind.phone);
      expect(applyMaskingRule(rule, 'no digits'), '***');
      expect(applyMaskingRule(rule, 5551234567), '***');
    });
  });

  group('MaskingRuleSet', () {
    test('empty set defaults to version 1 and is not irreversible', () {
      expect(MaskingRuleSet.empty.version, MaskingRuleSet.currentVersion);
      expect(MaskingRuleSet.empty.isEmpty, isTrue);
      expect(MaskingRuleSet.empty.isValid, isTrue);
      expect(MaskingRuleSet.empty.isIrreversible, isFalse);
      expect(MaskingRuleSet.empty.byColumn('email'), isNull);
    });

    test('add/remove are immutable and add replaces the same column', () {
      final original = MaskingRuleSet.empty.add(
        const MaskingRule(column: 'email', kind: MaskingKind.email),
      );
      final added = original.add(
        const MaskingRule(column: 'ssn', kind: MaskingKind.redact),
      );

      expect(original.rules.map((rule) => rule.column), <String>['email']);
      expect(added.rules.map((rule) => rule.column), <String>['email', 'ssn']);

      final replaced = added.add(
        const MaskingRule(column: 'ssn', kind: MaskingKind.hash),
      );
      expect(replaced.rules, hasLength(2));
      expect(replaced.byColumn('ssn')!.kind, MaskingKind.hash);
      expect(added.byColumn('ssn')!.kind, MaskingKind.redact);

      final removed = replaced.remove('ssn');
      expect(removed.byColumn('ssn'), isNull);
      expect(removed.rules.map((rule) => rule.column), <String>['email']);
      expect(replaced.remove('missing'), same(replaced));
    });

    test('add rejects an invalid rule', () {
      expect(
        () => MaskingRuleSet.empty.add(
          const MaskingRule(column: '  ', kind: MaskingKind.redact),
        ),
        throwsArgumentError,
      );
    });

    test('validation reports empty columns, duplicates, and bad options', () {
      final set = MaskingRuleSet(
        rules: const <MaskingRule>[
          MaskingRule(column: '  ', kind: MaskingKind.redact),
          MaskingRule(
            column: 'bad-hash',
            kind: MaskingKind.hash,
            options: MaskingOptions(hashAlgorithm: 'md5'),
          ),
          MaskingRule(
            column: 'partial',
            kind: MaskingKind.partial,
            options: MaskingOptions(keepPrefix: -1),
          ),
          MaskingRule(column: 'partial', kind: MaskingKind.phone),
        ],
      );

      expect(set.isValid, isFalse);
      expect(set.validationErrors, hasLength(4));
      expect(set.validationErrors, contains('column must not be empty.'));
      expect(
        set.validationErrors,
        contains(
          'bad-hash: unsupported hashAlgorithm `md5` (only sha256 is supported).',
        ),
      );
      expect(
        set.validationErrors,
        contains('partial: keepPrefix must be >= 0.'),
      );
      expect(
        set.validationErrors,
        contains('Duplicate masking rule for column `partial`.'),
      );
    });

    test('empty salt is valid for hash and pseudonymize', () {
      final set = MaskingRuleSet(
        rules: <MaskingRule>[
          const MaskingRule(column: 'a', kind: MaskingKind.hash),
          const MaskingRule(column: 'b', kind: MaskingKind.pseudonymize),
        ],
      );
      expect(set.isValid, isTrue);
      expect(set.isIrreversible, isTrue);
      for (final rule in set.rules) {
        expect(rule.hashUsesSalt, isFalse);
      }
    });

    test('JSON round-trips all rule and option fields', () {
      const set = MaskingRuleSet(
        rules: <MaskingRule>[
          MaskingRule(column: 'email', kind: MaskingKind.email),
          MaskingRule(
            column: 'ssn',
            kind: MaskingKind.hash,
            options: MaskingOptions(
              replacement: '[redacted]',
              salt: 'pepper',
              keepPrefix: 2,
              keepSuffix: 3,
              hashAlgorithm: 'sha256',
            ),
          ),
        ],
      );

      final encoded = set.encode();
      final decoded = MaskingRuleSet.decode(encoded);

      expect(decoded.version, set.version);
      expect(decoded.rules, hasLength(2));
      expect(decoded.rules.first.column, 'email');
      expect(decoded.rules.first.kind, MaskingKind.email);
      final ssn = decoded.byColumn('ssn')!;
      expect(ssn.kind, MaskingKind.hash);
      expect(ssn.options.replacement, '[redacted]');
      expect(ssn.options.salt, 'pepper');
      expect(ssn.options.keepPrefix, 2);
      expect(ssn.options.keepSuffix, 3);
      expect(ssn.options.hashAlgorithm, 'sha256');
      expect(decoded.encode(), encoded);
      expect(decoded.isValid, isTrue);
    });

    test('decode fills option defaults and tolerates missing rules', () {
      final decoded = MaskingRuleSet.fromJson(<String, Object?>{
        'version': 1,
        'rules': <Object?>[
          <String, Object?>{'column': 'x', 'kind': 'redact'},
        ],
      });
      final options = decoded.byColumn('x')!.options;
      expect(options.replacement, '***');
      expect(options.salt, '');
      expect(options.keepPrefix, 0);
      expect(options.keepSuffix, 0);
      expect(options.hashAlgorithm, 'sha256');

      final empty = MaskingRuleSet.fromJson(<String, Object?>{
        'version': 1,
        'rules': <Object?>[],
      });
      expect(empty.isEmpty, isTrue);
    });

    test('decode rejects unsupported versions, kinds, and shapes', () {
      expect(
        () => MaskingRuleSet.decode('{"version":99,"rules":[]}'),
        throwsFormatException,
      );
      expect(
        () => MaskingRuleSet.decode(
          '{"version":1,"rules":[{"column":"x","kind":"rot13"}]}',
        ),
        throwsFormatException,
      );
      expect(
        () =>
            MaskingRuleSet.decode('{"version":1,"rules":[{"kind":"redact"}]}'),
        throwsFormatException,
      );
      expect(
        () => MaskingRuleSet.decode('{"version":1,"rules":{}}'),
        throwsFormatException,
      );
      expect(() => MaskingRuleSet.decode('[]'), throwsFormatException);
    });
  });

  group('applyMaskingRuleSet', () {
    test('masks matching columns without mutating the input row', () {
      const set = MaskingRuleSet(
        rules: <MaskingRule>[
          MaskingRule(column: 'email', kind: MaskingKind.email),
          MaskingRule(column: 'name', kind: MaskingKind.name),
          MaskingRule(column: 'missing', kind: MaskingKind.redact),
        ],
      );
      final row = <String, Object?>{
        'id': 7,
        'email': 'alice@example.com',
        'name': null,
        'other': 'alice@example.com',
      };

      final masked = applyMaskingRuleSet(set, row);

      expect(masked['email'], 'a***@example.com');
      expect(masked['name'], isNull);
      expect(masked['id'], 7);
      expect(masked['other'], 'alice@example.com');
      expect(masked.containsKey('missing'), isFalse);
      expect(row['email'], 'alice@example.com');
      expect(identical(masked, row), isFalse);
    });

    test('returns a copy even when the set is empty', () {
      final row = <String, Object?>{'a': 1};
      final masked = applyMaskingRuleSet(MaskingRuleSet.empty, row);
      expect(masked, row);
      expect(identical(masked, row), isFalse);
    });

    test('later rules for the same column win', () {
      final set = MaskingRuleSet(
        rules: const <MaskingRule>[
          MaskingRule(column: 'x', kind: MaskingKind.redact),
          MaskingRule(
            column: 'x',
            kind: MaskingKind.redact,
            options: MaskingOptions(replacement: 'last'),
          ),
        ],
      );
      expect(
        applyMaskingRuleSet(set, <String, Object?>{'x': 'v'})['x'],
        'last',
      );
    });
  });

  group('describeMasking', () {
    test('filters to requested columns and reports algorithms', () {
      const set = MaskingRuleSet(
        rules: <MaskingRule>[
          MaskingRule(column: 'email', kind: MaskingKind.email),
          MaskingRule(
            column: 'token',
            kind: MaskingKind.hash,
            options: MaskingOptions(salt: 'pepper'),
          ),
          MaskingRule(column: 'phone', kind: MaskingKind.phone),
          MaskingRule(column: 'unused', kind: MaskingKind.redact),
        ],
      );

      final entries = describeMasking(set, <String>['phone', 'email', 'token']);

      expect(entries.map((entry) => entry.column), <String>[
        'email',
        'token',
        'phone',
      ]);
      expect(entries.map((entry) => entry.kind), <MaskingKind>[
        MaskingKind.email,
        MaskingKind.hash,
        MaskingKind.phone,
      ]);
      expect(entries[0].algorithm, 'email');
      expect(entries[1].algorithm, 'sha256');
      expect(entries[2].algorithm, 'phone');
      expect(entries[0].saltUsed, isFalse);
      expect(entries[1].saltUsed, isTrue);
      expect(entries[2].saltUsed, isFalse);
      expect(entries.every((entry) => entry.irreversible), isTrue);
      expect(entries[1].toJson(), <String, Object?>{
        'column': 'token',
        'kind': 'hash',
        'algorithm': 'sha256',
        'saltUsed': true,
        'irreversible': true,
      });
    });

    test('unsalted hash reports saltUsed false', () {
      final entries = describeMasking(
        MaskingRuleSet(
          rules: <MaskingRule>[
            const MaskingRule(column: 'token', kind: MaskingKind.pseudonymize),
          ],
        ),
        <String>['token'],
      );
      expect(entries.single.saltUsed, isFalse);
      expect(entries.single.algorithm, 'sha256');
    });

    test('empty columns or an empty set produce no entries', () {
      expect(describeMasking(MaskingRuleSet.empty, <String>['email']), isEmpty);
      expect(
        describeMasking(
          MaskingRuleSet(
            rules: <MaskingRule>[
              const MaskingRule(column: 'email', kind: MaskingKind.email),
            ],
          ),
          const <String>[],
        ),
        isEmpty,
      );
    });
  });

  test('1000-row deterministic map produces identical pseudonyms', () {
    const set = MaskingRuleSet(
      rules: <MaskingRule>[
        MaskingRule(
          column: 'email',
          kind: MaskingKind.pseudonymize,
          options: MaskingOptions(salt: 'pepper'),
        ),
      ],
    );
    const inputs = <String>[
      'alice@example.com',
      'bob@example.com',
      'carol@example.com',
    ];
    final pseudonyms = <String, String>{};

    for (var index = 0; index < 1000; index++) {
      final email = inputs[index % inputs.length];
      final masked =
          applyMaskingRuleSet(set, <String, Object?>{'email': email})['email']!
              as String;
      final previous = pseudonyms[email];
      if (previous == null) {
        pseudonyms[email] = masked;
      } else {
        expect(masked, previous, reason: 'row $index for $email');
      }
      expect(masked, startsWith('MASKED-'));
    }

    expect(pseudonyms, hasLength(inputs.length));
    expect(pseudonyms.values.toSet(), hasLength(inputs.length));
    expect(
      pseudonyms['alice@example.com'],
      applyMaskingRuleSet(set, <String, Object?>{
        'email': 'alice@example.com',
      })['email'],
    );
  });
}
