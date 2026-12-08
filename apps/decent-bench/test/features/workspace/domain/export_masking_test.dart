import 'package:decent_bench/features/workspace/domain/data_masking.dart';
import 'package:decent_bench/features/workspace/domain/export_masking.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const baseSql = 'SELECT email, phone, name FROM customers';

  test('wraps the query and masks only matching columns', () {
    final sql = buildMaskedExportSql(
      sql: baseSql,
      columns: const <String>['email', 'phone', 'name'],
      rules: const MaskingRuleSet(
        rules: <MaskingRule>[
          MaskingRule(
            column: 'email',
            kind: MaskingKind.hash,
            options: MaskingOptions(salt: 's3cret'),
          ),
          MaskingRule(column: 'phone', kind: MaskingKind.phone),
        ],
      ),
    );

    expect(sql, contains('FROM ('));
    expect(sql, contains(baseSql));
    expect(sql, contains('AS "__decent_bench_mask_source"'));
    expect(sql, contains("CONCAT('sha256:', SHA256("));
    expect(sql, contains("'s3cret'"));
    expect(sql, contains('AS "email"'));
    expect(sql, contains('REGEXP_REPLACE'));
    expect(sql, contains('AS "phone"'));
    // Unmasked columns are passed through.
    expect(sql, contains('"name"'));
    expect(sql, isNot(contains('AS "name"')));
  });

  test('returns the original SQL when no rule matches', () {
    expect(
      buildMaskedExportSql(
        sql: baseSql,
        columns: const <String>['email'],
        rules: const MaskingRuleSet(
          rules: <MaskingRule>[
            MaskingRule(column: 'other', kind: MaskingKind.redact),
          ],
        ),
      ),
      baseSql,
    );
  });

  test('every masking kind produces a null-preserving expression', () {
    for (final kind in MaskingKind.values) {
      final sql = buildMaskedExportSql(
        sql: 'SELECT value FROM t',
        columns: const <String>['value'],
        rules: MaskingRuleSet(
          rules: <MaskingRule>[
            MaskingRule(
              column: 'value',
              kind: kind,
              options: const MaskingOptions(salt: 'salt', keepPrefix: 1),
            ),
          ],
        ),
      );
      expect(sql, contains('CASE WHEN "value" IS NULL'), reason: kind.name);
    }
  });

  test('rejects an invalid rule set', () {
    expect(
      () => buildMaskedExportSql(
        sql: baseSql,
        columns: const <String>['email'],
        rules: const MaskingRuleSet(
          rules: <MaskingRule>[
            MaskingRule(column: '', kind: MaskingKind.redact),
          ],
        ),
      ),
      throwsArgumentError,
    );
  });

  test('describes the masking applied to export columns', () {
    final summary = describeExportMasking(
      const MaskingRuleSet(
        rules: <MaskingRule>[
          MaskingRule(
            column: 'email',
            kind: MaskingKind.hash,
            options: MaskingOptions(salt: 's3cret'),
          ),
        ],
      ),
      const <String>['email', 'name'],
    );
    expect(summary.single, 'email (hash, salted)');
  });
}
