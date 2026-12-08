import 'dart:math';

import 'package:decent_bench/features/workspace/domain/sql_lint.dart';
import 'package:flutter_test/flutter_test.dart';

SqlLintResult lint(
  String sql, {
  SqlLintContext context = const SqlLintContext(),
}) {
  return lintSql(sql, context: context);
}

List<String> ruleIds(
  String sql, {
  SqlLintContext context = const SqlLintContext(),
}) {
  return lint(
    sql,
    context: context,
  ).issues.map((issue) => issue.ruleId).toList();
}

List<SqlLintIssue> issuesForRule(
  String sql,
  String ruleId, {
  SqlLintContext context = const SqlLintContext(),
}) {
  return lint(sql, context: context).issuesForRule(ruleId);
}

String spanOf(String sql, SqlLintIssue issue) {
  return sql.substring(issue.offset, issue.offset + issue.length);
}

void main() {
  group('empty and malformed input', () {
    test('empty SQL produces no issues', () {
      expect(lint('').issues, isEmpty);
      expect(lint('').hasWarnings, isFalse);
      expect(lint('   \n\t  ').issues, isEmpty);
      expect(lint(';').issues, isEmpty);
      expect(lint(';;').issues, isEmpty);
      expect(lint('-- only a comment').issues, isEmpty);
      expect(lint('/* only a block comment */').issues, isEmpty);
    });

    test('malformed SQL does not throw', () {
      const malformed = <String>[
        'SELECT',
        'SELECT * FROM',
        'SELECT * FROM t WHERE (',
        'SELECT * FROM t WHERE id IN (',
        'UPDATE',
        'UPDATE users SET',
        'DELETE',
        "SELECT 'unterminated",
        'SELECT "unterminated FROM t',
        r'SELECT $tag$unterminated',
        r'SELECT $tag$ still open $other$',
        ') ) ( ;',
        "SELECT * FROM t WHERE id = '5",
        'SELECT a FROM t ;; SELECT b FROM t;',
      ];
      for (final sql in malformed) {
        expect(
          () => lintSql(sql),
          returnsNormally,
          reason: 'lintSql threw for: $sql',
        );
        final result = lintSql(sql);
        for (final issue in result.issues) {
          expect(issue.offset, greaterThanOrEqualTo(0), reason: sql);
          expect(issue.endOffset, lessThanOrEqualTo(sql.length), reason: sql);
        }
      }
    });

    test('random malformed buffers never throw and keep spans in bounds', () {
      final random = Random(20261208);
      const alphabet =
          'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 '
          ' _.,;()\'"`\$*/<>=-+%';
      for (var sample = 0; sample < 250; sample++) {
        final length = random.nextInt(120);
        final buffer = StringBuffer();
        for (var i = 0; i < length; i++) {
          buffer.write(alphabet[random.nextInt(alphabet.length)]);
        }
        final sql = buffer.toString();
        final result = lintSql(sql);
        var previousOffset = -1;
        for (final issue in result.issues) {
          expect(issue.offset, greaterThanOrEqualTo(0), reason: sql);
          expect(issue.endOffset, lessThanOrEqualTo(sql.length), reason: sql);
          expect(
            issue.offset,
            greaterThanOrEqualTo(previousOffset),
            reason: sql,
          );
          previousOffset = issue.offset;
        }
      }
    });

    test('all issues use a documented rule id', () {
      expect(SqlLintRuleIds.all, hasLength(5));
      expect(SqlLintRuleIds.all.toSet(), hasLength(5));

      const context = SqlLintContext(indexedColumns: <String>{'users.id'});
      final result = lint(
        'SELECT * FROM users WHERE id = \'42\'; '
        'DELETE FROM users; '
        'SELECT u.id FROM users u JOIN orders o ON u.id = o.user_id',
        context: context,
      );
      expect(result.issues, isNotEmpty);
      for (final issue in result.issues) {
        expect(SqlLintRuleIds.all, contains(issue.ruleId));
      }
    });
  });

  group('missing-where', () {
    test('UPDATE without WHERE is a warning at the keyword', () {
      const sql = 'UPDATE users SET name = \'x\'';
      final issues = issuesForRule(sql, SqlLintRuleIds.missingWhere);
      expect(issues, hasLength(1));
      expect(issues.single.severity, SqlLintSeverity.warning);
      expect(spanOf(sql, issues.single), 'UPDATE');
      expect(issues.single.suggestion, isNotNull);
    });

    test('DELETE without WHERE is a warning at the keyword', () {
      const sql = 'DELETE FROM users';
      final issues = issuesForRule(sql, SqlLintRuleIds.missingWhere);
      expect(issues, hasLength(1));
      expect(issues.single.severity, SqlLintSeverity.warning);
      expect(spanOf(sql, issues.single), 'DELETE');
    });

    test('UPDATE with WHERE is not flagged', () {
      const sql = 'UPDATE users SET name = \'x\' WHERE id = 1';
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), isEmpty);
    });

    test('DELETE with WHERE is not flagged', () {
      const sql = 'DELETE FROM users WHERE id = 1';
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), isEmpty);
    });

    test('WHERE inside a subquery does not satisfy the rule', () {
      const sql =
          'UPDATE users SET name = '
          '(SELECT name FROM archive WHERE archive.id = users.id)';
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), hasLength(1));
    });

    test('WHERE inside a CTE does not satisfy the rule', () {
      const sql =
          'WITH old AS (SELECT id FROM users WHERE id < 10) '
          'DELETE FROM users';
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), hasLength(1));
    });

    test('CTE-prefixed UPDATE with WHERE is not flagged', () {
      const sql =
          'WITH old AS (SELECT id FROM users) '
          'UPDATE users SET active = 0 WHERE id = 1';
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), isEmpty);
    });

    test('SELECT and INSERT are not flagged by this rule', () {
      expect(
        issuesForRule('SELECT * FROM users', SqlLintRuleIds.missingWhere),
        isEmpty,
      );
      expect(
        issuesForRule(
          'INSERT INTO users (id) VALUES (1)',
          SqlLintRuleIds.missingWhere,
        ),
        isEmpty,
      );
    });

    test('multiple statements are reported independently', () {
      const sql = 'UPDATE users SET name = 1;\nDELETE FROM users;';
      final issues = issuesForRule(sql, SqlLintRuleIds.missingWhere);
      expect(issues, hasLength(2));
      expect(spanOf(sql, issues[0]), 'UPDATE');
      expect(spanOf(sql, issues[1]), 'DELETE');
      expect(issues[1].offset, sql.indexOf('DELETE'));
    });

    test('hasWarnings reflects the warning severity', () {
      expect(lint('DELETE FROM users').hasWarnings, isTrue);
      expect(lint('SELECT id FROM users').hasWarnings, isFalse);
    });
  });

  group('select-star', () {
    test('SELECT * is info', () {
      const sql = 'SELECT * FROM users WHERE id = 1';
      final issues = issuesForRule(sql, SqlLintRuleIds.selectStar);
      expect(issues, hasLength(1));
      expect(issues.single.severity, SqlLintSeverity.info);
      expect(spanOf(sql, issues.single), '*');
    });

    test('qualified t.* is flagged', () {
      const sql = 'SELECT u.* FROM users u WHERE u.id = 1';
      final issues = issuesForRule(sql, SqlLintRuleIds.selectStar);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), '*');
    });

    test('COUNT(*) is not flagged', () {
      expect(
        issuesForRule(
          'SELECT COUNT(*) FROM users WHERE id = 1',
          SqlLintRuleIds.selectStar,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          'SELECT count(*) AS total FROM users',
          SqlLintRuleIds.selectStar,
        ),
        isEmpty,
      );
      expect(
        issuesForRule('SELECT COUNT(*) FROM users', SqlLintRuleIds.selectStar),
        isEmpty,
      );
    });

    test('explicit columns are not flagged', () {
      expect(
        issuesForRule(
          'SELECT id, name FROM users WHERE id = 1',
          SqlLintRuleIds.selectStar,
        ),
        isEmpty,
      );
    });

    test('multiplication is not mistaken for a star projection', () {
      expect(
        issuesForRule(
          'SELECT id * 2 FROM users WHERE id = 1',
          SqlLintRuleIds.selectStar,
        ),
        isEmpty,
      );
      expect(
        issuesForRule('SELECT 2 * 3 AS six', SqlLintRuleIds.selectStar),
        isEmpty,
      );
    });

    test('DISTINCT star is still flagged', () {
      expect(
        issuesForRule(
          'SELECT DISTINCT * FROM users',
          SqlLintRuleIds.selectStar,
        ),
        hasLength(1),
      );
    });

    test('star inside a string or comment is ignored', () {
      expect(
        issuesForRule(
          "SELECT 'a * b' AS label FROM users WHERE id = 1",
          SqlLintRuleIds.selectStar,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          'SELECT id FROM users -- * in a comment\nWHERE id = 1',
          SqlLintRuleIds.selectStar,
        ),
        isEmpty,
      );
    });

    test('nested subquery star is reported for the inner query', () {
      const sql = 'SELECT id FROM users WHERE id IN (SELECT * FROM orders)';
      final issues = issuesForRule(sql, SqlLintRuleIds.selectStar);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), '*');
      expect(issues.single.offset, sql.indexOf('*'));
    });
  });

  group('select-without-where', () {
    test('table SELECT without WHERE/JOIN/LIMIT is info at the table', () {
      const sql = 'SELECT id FROM users';
      final issues = issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere);
      expect(issues, hasLength(1));
      expect(issues.single.severity, SqlLintSeverity.info);
      expect(spanOf(sql, issues.single), 'users');
      expect(issues.single.message, contains('users'));
    });

    test('WHERE, JOIN, or LIMIT suppress the rule', () {
      expect(
        issuesForRule(
          'SELECT id FROM users WHERE id > 1',
          SqlLintRuleIds.selectWithoutWhere,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          'SELECT id FROM users LIMIT 10',
          SqlLintRuleIds.selectWithoutWhere,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          'SELECT id FROM users u JOIN orders o ON u.id = o.user_id',
          SqlLintRuleIds.selectWithoutWhere,
        ),
        isEmpty,
      );
    });

    test('SELECT without FROM is not flagged', () {
      expect(
        issuesForRule('SELECT 1', SqlLintRuleIds.selectWithoutWhere),
        isEmpty,
      );
      expect(
        issuesForRule('SELECT 1 + 1 AS two', SqlLintRuleIds.selectWithoutWhere),
        isEmpty,
      );
    });

    test('derived table does not hide a scanning base table', () {
      const sql = 'SELECT x.id FROM (SELECT id FROM users) AS x WHERE x.id > 1';
      final issues = issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), 'users');
    });

    test('CTE reference is not treated as a base table', () {
      const sql =
          'WITH recent AS (SELECT id FROM users WHERE id > 1) '
          'SELECT id FROM recent';
      expect(issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere), isEmpty);
    });

    test('table-valued functions are not flagged', () {
      expect(
        issuesForRule(
          'SELECT value FROM generate_series(1, 10)',
          SqlLintRuleIds.selectWithoutWhere,
        ),
        isEmpty,
      );
    });

    test('schema-qualified table is reported at the table name', () {
      const sql = 'SELECT id FROM main.users';
      final issues = issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), 'users');
      expect(issues.single.message, contains('users'));
      expect(
        issuesForRule(
          'SELECT id FROM main.users WHERE id > 1',
          SqlLintRuleIds.selectWithoutWhere,
        ),
        isEmpty,
      );
    });
  });

  group('implicit-coercion', () {
    test('quoted numeric literal compared to a column is info', () {
      const sql = "SELECT id FROM users WHERE id = '42'";
      final issues = issuesForRule(sql, SqlLintRuleIds.implicitCoercion);
      expect(issues, hasLength(1));
      expect(issues.single.severity, SqlLintSeverity.info);
      expect(spanOf(sql, issues.single), "'42'");
    });

    test('quoted date literal is flagged', () {
      const sql = "SELECT id FROM users WHERE created_at > '2024-01-01'";
      final issues = issuesForRule(sql, SqlLintRuleIds.implicitCoercion);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), "'2024-01-01'");
    });

    test('quoted timestamp literal is flagged', () {
      const sql = "SELECT id FROM users WHERE ts >= '2024-01-01 10:00:00'";
      expect(issuesForRule(sql, SqlLintRuleIds.implicitCoercion), hasLength(1));
    });

    test('literal on the left side is still flagged', () {
      const sql = "SELECT id FROM users WHERE '42' = id";
      final issues = issuesForRule(sql, SqlLintRuleIds.implicitCoercion);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), "'42'");
    });

    test('quoted text compared to a column is not flagged', () {
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE name = 'bob'",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
    });

    test('bare numeric comparison is not flagged', () {
      expect(
        issuesForRule(
          'SELECT id FROM users WHERE id = 42',
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
    });

    test('typed date literal is not flagged', () {
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE created_at = DATE '2024-01-01'",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
    });

    test('explicit casts and typed literals are not flagged', () {
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE created_at = DATE '2024-01-01'",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE created_at = '2024-01-01'::date",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE id = CAST('42' AS INTEGER)",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
    });

    test('SET assignments are not comparisons', () {
      expect(
        issuesForRule(
          "UPDATE users SET name = 'bob' WHERE id = 1",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          "UPDATE users SET score = '9' WHERE id = 1",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          "UPDATE users SET score = '9', name = 'bob'",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
    });

    test('quoted non-numeric compared to a bare number is flagged', () {
      const sql = "SELECT id FROM users WHERE 'abc' = 5";
      final issues = issuesForRule(sql, SqlLintRuleIds.implicitCoercion);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), "'abc'");
    });

    test('LIKE patterns are only flagged when numeric/date shaped', () {
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE name LIKE 'bo%'",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE id LIKE '42%'",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
    });

    test('comparison text inside a string is ignored', () {
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE note = 'a = 5'",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
    });

    test('inequality operators are covered', () {
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE x <> '7'",
          SqlLintRuleIds.implicitCoercion,
        ),
        hasLength(1),
      );
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE x <= '7.5'",
          SqlLintRuleIds.implicitCoercion,
        ),
        hasLength(1),
      );
    });

    test('escaped quotes inside strings are handled', () {
      expect(
        issuesForRule(
          "SELECT id FROM users WHERE name = 'O''Brien'",
          SqlLintRuleIds.implicitCoercion,
        ),
        isEmpty,
      );
    });
  });

  group('unindexed-join', () {
    const indexed = SqlLintContext(
      indexedColumns: <String>{'users.id', 'orders.user_id'},
    );

    test('fully indexed equality join is not flagged', () {
      const sql = 'SELECT u.id FROM users u JOIN orders o ON u.id = o.user_id';
      expect(issuesForRule(sql, SqlLintRuleIds.unindexedJoin), isEmpty);
      expect(
        issuesForRule(sql, SqlLintRuleIds.unindexedJoin, context: indexed),
        isEmpty,
      );
    });

    test('missing index on one side is flagged at that column', () {
      const sql = 'SELECT u.id FROM users u JOIN orders o ON u.id = o.user_id';
      const partial = SqlLintContext(indexedColumns: <String>{'users.id'});
      final issues = issuesForRule(
        sql,
        SqlLintRuleIds.unindexedJoin,
        context: partial,
      );
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), 'user_id');
      expect(issues.single.message, contains('orders.user_id'));
    });

    test('no indexed-column context disables the rule', () {
      const sql = 'SELECT u.id FROM users u JOIN orders o ON u.id = o.user_id';
      expect(issuesForRule(sql, SqlLintRuleIds.unindexedJoin), isEmpty);
    });

    test('qualified tables without aliases resolve', () {
      const sql =
          'SELECT id FROM users JOIN orders '
          'ON users.id = orders.user_id';
      const partial = SqlLintContext(indexedColumns: <String>{'users.id'});
      final issues = issuesForRule(
        sql,
        SqlLintRuleIds.unindexedJoin,
        context: partial,
      );
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), 'user_id');
    });

    test('context values are matched case-insensitively', () {
      const sql = 'SELECT u.id FROM users u JOIN orders o ON u.id = o.user_id';
      expect(
        issuesForRule(
          sql,
          SqlLintRuleIds.unindexedJoin,
          context: const SqlLintContext(
            indexedColumns: <String>{'Users.ID', 'Orders.USER_ID'},
          ),
        ),
        isEmpty,
      );
    });

    test('non-equality and unknown-table joins are not flagged', () {
      expect(
        issuesForRule(
          'SELECT u.id FROM users u JOIN orders o ON u.id > o.user_id',
          SqlLintRuleIds.unindexedJoin,
          context: const SqlLintContext(indexedColumns: <String>{'users.id'}),
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          'SELECT id FROM users JOIN orders ON id = user_id',
          SqlLintRuleIds.unindexedJoin,
          context: const SqlLintContext(indexedColumns: <String>{'users.id'}),
        ),
        isEmpty,
      );
      expect(
        issuesForRule(
          'SELECT u.id FROM users u JOIN orders o ON u.id = o.user_id',
          SqlLintRuleIds.unindexedJoin,
          context: const SqlLintContext(
            indexedColumns: <String>{'users.id'},
            knownTables: <String>{'users'},
          ),
        ),
        isEmpty,
      );
    });

    test('other ON predicates do not add join issues', () {
      const sql =
          'SELECT u.id FROM users u JOIN orders o '
          "ON u.id = o.user_id AND o.status = 'open'";
      final issues = issuesForRule(
        sql,
        SqlLintRuleIds.unindexedJoin,
        context: const SqlLintContext(indexedColumns: <String>{'users.id'}),
      );
      expect(issues, hasLength(1));
    });

    test('non-equality join conditions are ignored', () {
      const sql = 'SELECT u.id FROM users u JOIN orders o ON u.id = 5';
      expect(
        issuesForRule(
          sql,
          SqlLintRuleIds.unindexedJoin,
          context: const SqlLintContext(indexedColumns: <String>{'users.id'}),
        ),
        isEmpty,
      );
    });

    test('ON CONFLICT is not treated as a join condition', () {
      const sql =
          'INSERT INTO users (id, name) VALUES (1, \'a\') '
          "ON CONFLICT (id) DO UPDATE SET name = 'b'";
      expect(
        issuesForRule(
          sql,
          SqlLintRuleIds.unindexedJoin,
          context: const SqlLintContext(indexedColumns: <String>{'users.id'}),
        ),
        isEmpty,
      );
    });
  });

  group('offsets and statements', () {
    test('multi-statement star offsets point at each star', () {
      const sql = 'SELECT * FROM a;\nSELECT * FROM b;';
      final issues = issuesForRule(sql, SqlLintRuleIds.selectStar);
      expect(issues, hasLength(2));
      expect(issues[0].offset, sql.indexOf('*'));
      expect(issues[1].offset, sql.indexOf('*', issues[0].offset + 1));
      expect(spanOf(sql, issues[0]), '*');
      expect(spanOf(sql, issues[1]), '*');
    });

    test('semicolon inside a string does not split statements', () {
      const sql = "SELECT 'a;b' AS label; SELECT id FROM users";
      final issues = issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), 'users');
    });

    test('semicolon inside a block comment does not split statements', () {
      const sql = 'SELECT * FROM a /* ; */ ; SELECT 1';
      expect(issuesForRule(sql, SqlLintRuleIds.selectStar), hasLength(1));
      expect(
        issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere),
        hasLength(1),
      );
    });

    test('top-level statement offsets are absolute', () {
      const sql = 'SELECT 1;\n\nDELETE FROM users;\n';
      final issues = issuesForRule(sql, SqlLintRuleIds.missingWhere);
      expect(issues, hasLength(1));
      expect(issues.single.offset, sql.indexOf('DELETE'));
      expect(spanOf(sql, issues.single), 'DELETE');
    });

    test('nested statements keep absolute offsets', () {
      const sql = 'SELECT id FROM users WHERE id IN (SELECT id FROM orders)';
      final issues = issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere);
      expect(issues, hasLength(1));
      expect(issues.single.offset, sql.indexOf('orders'));
    });
  });

  group('strings, comments, and quoting', () {
    test('keywords inside single-quoted strings are ignored', () {
      expect(lint("SELECT 'UPDATE users SET x = 1' AS s").issues, isEmpty);
    });

    test('double-quoted identifiers are not keywords or strings', () {
      const sql = 'SELECT "select" FROM "users"';
      expect(issuesForRule(sql, SqlLintRuleIds.selectStar), isEmpty);
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), isEmpty);
      final issues = issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), '"users"');
    });

    test('backtick identifiers are handled', () {
      const sql = 'SELECT `select` FROM `users`';
      expect(issuesForRule(sql, SqlLintRuleIds.selectStar), isEmpty);
      expect(
        issuesForRule(sql, SqlLintRuleIds.selectWithoutWhere),
        hasLength(1),
      );
    });

    test('quoted identifiers work with DELETE and comparisons', () {
      expect(
        issuesForRule('DELETE FROM "users"', SqlLintRuleIds.missingWhere),
        hasLength(1),
      );
      const sql = 'SELECT id FROM "users" WHERE "id" = \'42\'';
      final issues = issuesForRule(sql, SqlLintRuleIds.implicitCoercion);
      expect(issues, hasLength(1));
      expect(spanOf(sql, issues.single), "'42'");
    });

    test('WHERE inside a line comment does not suppress missing-where', () {
      const sql = 'DELETE FROM users -- WHERE id = 1';
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), hasLength(1));
    });

    test('WHERE inside a block comment does not suppress missing-where', () {
      const sql = 'DELETE FROM users /* WHERE id = 1 */';
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), hasLength(1));
    });

    test('literals inside comments are ignored', () {
      const sql = "SELECT id FROM users WHERE id = 1 /* '42' */";
      expect(issuesForRule(sql, SqlLintRuleIds.implicitCoercion), isEmpty);
    });

    test('dollar-quoted strings are ignored', () {
      const sql = r'SELECT $body$ DELETE FROM users $body$ AS payload';
      expect(lint(sql).issues, isEmpty);
      expect(issuesForRule(sql, SqlLintRuleIds.missingWhere), isEmpty);
    });
  });

  group('result model', () {
    test('JSON round trip preserves issues', () {
      final result = lint("UPDATE users SET name = 'x'; SELECT * FROM users");
      expect(result.issues, isNotEmpty);
      final restored = SqlLintResult.fromJson(result.toJson());
      expect(restored.issues, result.issues);
      expect(restored.hasWarnings, result.hasWarnings);
      final json = result.toJson();
      final rawIssues = json['issues']! as List<Object?>;
      final first = rawIssues.first! as Map<String, Object?>;
      expect(first['severity'], anyOf('info', 'warning'));
      expect(first.keys, contains('offset'));
      expect(first.keys, contains('length'));
    });

    test('issuesForRule filters by rule id', () {
      final result = lint('SELECT * FROM users');
      expect(result.issuesForRule(SqlLintRuleIds.selectStar), hasLength(1));
      expect(result.issuesForRule(SqlLintRuleIds.missingWhere), isEmpty);
    });

    test('issue equality and endOffset behave', () {
      const issue = SqlLintIssue(
        ruleId: SqlLintRuleIds.selectStar,
        message: 'm',
        severity: SqlLintSeverity.info,
        offset: 2,
        length: 3,
      );
      expect(issue.endOffset, 5);
      expect(
        issue,
        const SqlLintIssue(
          ruleId: SqlLintRuleIds.selectStar,
          message: 'm',
          severity: SqlLintSeverity.info,
          offset: 2,
          length: 3,
        ),
      );
      expect(issue.toString(), contains('select-star'));
    });
  });
}
