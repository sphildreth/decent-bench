import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/infrastructure/import_execution_service.dart';
import 'package:decent_bench/features/import/infrastructure/import_format_registry.dart';
import 'package:decent_bench/features/import/infrastructure/import_preview_service.dart';
import 'package:decent_bench/features/workspace/domain/excel_import_models.dart';
import 'package:decent_bench/features/workspace/domain/sql_dump_import_models.dart';
import 'package:decent_bench/features/workspace/domain/sqlite_import_models.dart';
import 'package:decent_bench/features/workspace/domain/workspace_models.dart';
import 'package:decent_bench/features/workspace/infrastructure/decentdb_bridge.dart';
import 'package:decent_bench/features/workspace/infrastructure/decentdb_native_release_asset.dart';
import 'package:decent_bench/features/workspace/infrastructure/native_library_resolver.dart';
import 'package:excel_community/excel_community.dart' as xls;
import 'package:flutter_test/flutter_test.dart';

import '../../../support/decentdb_test_constants.dart';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;

class _FixedResolver extends NativeLibraryResolver {
  _FixedResolver(this.path);

  final String path;

  @override
  Future<String> resolve() async => path;
}

String? _resolveNativeLib() {
  final resolver = NativeLibraryResolver();
  for (final candidate in resolver.candidatePaths()) {
    if (File(candidate).existsSync()) {
      return candidate;
    }
  }
  return null;
}

Future<String?> _resolveNativeLibOrDownload() async {
  final cached = _resolveNativeLib();
  if (cached != null) {
    return cached;
  }
  try {
    return await DecentDbNativeReleaseAsset.ensureAvailableForCurrentProject();
  } catch (_) {
    return null;
  }
}

void main() async {
  final nativeLib = await _resolveNativeLibOrDownload();
  final requireNative = Platform.environment['REQUIRE_NATIVE'] == '1';
  if (nativeLib == null && requireNative) {
    throw StateError(
      'REQUIRE_NATIVE=1 is set but the pinned DecentDB native library could '
      'not be resolved or downloaded. The engine-backed smoke tests must not '
      'be skipped in CI.',
    );
  }
  final skipReason = nativeLib == null
      ? 'DecentDB native library is unavailable'
      : null;

  group('DecentDbBridge smoke tests', () {
    late DecentDbBridge bridge;
    late Directory tempDir;
    late String dbPath;

    Future<QueryResultPage> runQuery(
      String sql, {
      List<Object?> params = const <Object?>[],
      int pageSize = 64,
    }) {
      return bridge.runQuery(sql: sql, params: params, pageSize: pageSize);
    }

    Future<void> exec(
      String sql, {
      List<Object?> params = const <Object?>[],
    }) async {
      await runQuery(sql, params: params);
    }

    Future<List<Map<String, Object?>>> queryAllRows(
      String sql, {
      List<Object?> params = const <Object?>[],
      int pageSize = 64,
    }) async {
      final firstPage = await runQuery(sql, params: params, pageSize: pageSize);
      final rows = <Map<String, Object?>>[...firstPage.rows];
      var cursorId = firstPage.cursorId;

      while (cursorId != null) {
        final nextPage = await bridge.fetchNextPage(
          cursorId: cursorId,
          pageSize: pageSize,
        );
        rows.addAll(nextPage.rows);
        cursorId = nextPage.cursorId;
      }

      return rows;
    }

    Future<GenericImportSummary> runGenericImport(
      GenericImportRequest request,
    ) async {
      final lib = nativeLib;
      if (lib == null) {
        throw Exception(skipReason);
      }
      final service = ImportExecutionService(resolver: _FixedResolver(lib));
      final updates = await service.execute(request: request).toList();
      final terminal = updates.last;

      expect(terminal.kind, GenericImportUpdateKind.completed);
      expect(terminal.summary, isNotNull);

      return terminal.summary!;
    }

    Future<void> expectBridgeFailure(
      Future<Object?> Function() action, {
      String? containsMessage,
    }) async {
      await expectLater(
        action,
        throwsA(
          isA<BridgeFailure>().having(
            (error) => error.message,
            'message',
            containsMessage == null ? isNotEmpty : contains(containsMessage),
          ),
        ),
      );
    }

    String createSqliteSource(String filename) {
      final sourcePath = p.join(tempDir.path, filename);
      final source = sqlite.sqlite3.open(sourcePath);
      try {
        source.execute('PRAGMA foreign_keys = ON;');
        source.execute('''
CREATE TABLE users (
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE
)
''');
        source.execute('''
CREATE TABLE notes (
  id INTEGER PRIMARY KEY,
  user_id INTEGER NOT NULL REFERENCES users(id),
  title TEXT
)
''');
        source.execute('''
CREATE TABLE feature_flags (
  id INTEGER PRIMARY KEY,
  enabled BOOL NOT NULL DEFAULT 1
)
''');
        source.execute('''
CREATE TABLE blob_samples (
  id INTEGER PRIMARY KEY,
  price NUMERIC(10,2),
  payload BLOB
)
''');
        source.execute(
          'CREATE TABLE strict_flags (id INTEGER PRIMARY KEY, enabled INTEGER NOT NULL) STRICT',
        );
        source.execute(
          'CREATE TABLE tag_codes (code TEXT PRIMARY KEY) WITHOUT ROWID',
        );
        source.execute('CREATE INDEX idx_notes_title ON notes (title)');
        source.execute("INSERT INTO users VALUES (1, 'Ada')");
        source.execute("INSERT INTO users VALUES (2, 'Grace')");
        source.execute("INSERT INTO notes VALUES (1, 1, 'Alpha')");
        source.execute("INSERT INTO notes VALUES (2, 2, 'Beta')");
        source.execute('INSERT INTO feature_flags VALUES (1, 1)');
        source.execute("INSERT INTO blob_samples VALUES (1, 19.95, x'414243')");
        source.execute('INSERT INTO strict_flags VALUES (1, 1)');
        source.execute("INSERT INTO tag_codes VALUES ('demo')");
      } finally {
        source.close();
      }
      return sourcePath;
    }

    String createSqliteTextDateSource(String filename) {
      final sourcePath = p.join(tempDir.path, filename);
      final source = sqlite.sqlite3.open(sourcePath);
      try {
        source.execute('''
CREATE TABLE events (
  id INTEGER PRIMARY KEY,
  event_date TEXT NOT NULL,
  created_at TEXT NOT NULL,
  note TEXT
)
''');
        source.execute(
          "INSERT INTO events VALUES (1, '2026-03-10', '2026-03-10T14:30:00Z', 'Alpha')",
        );
        source.execute(
          "INSERT INTO events VALUES (2, '2026-03-11', '2026-03-11T09:45:00Z', 'Beta')",
        );
      } finally {
        source.close();
      }
      return sourcePath;
    }

    String createSqliteHighPrecisionTimestampSource(String filename) {
      final sourcePath = p.join(tempDir.path, filename);
      final source = sqlite.sqlite3.open(sourcePath);
      try {
        source.execute('''
CREATE TABLE events (
  id INTEGER PRIMARY KEY,
  created_at DATETIME NOT NULL,
  updated_at DATETIME NOT NULL
)
''');
        source.execute('''
INSERT INTO events VALUES
  (1, '2024-12-30T10:02:04.901481207-06:00', '2024-12-29T10:00:03.033627726-06:00'),
  (2, '2025-01-01 11:00:42.24883752-06:00', '2024-10-14 16:04:46')
''');
      } finally {
        source.close();
      }
      return sourcePath;
    }

    String createSqliteImplicitFkSource(String filename) {
      final sourcePath = p.join(tempDir.path, filename);
      final source = sqlite.sqlite3.open(sourcePath);
      try {
        source.execute('PRAGMA foreign_keys = ON;');
        source.execute('''
CREATE TABLE users (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL
)
''');
        source.execute('''
CREATE TABLE playlists (
  id TEXT PRIMARY KEY,
  owner_id TEXT NOT NULL REFERENCES users,
  name TEXT NOT NULL
)
''');
        source.execute("INSERT INTO users VALUES ('u1', 'Ada')");
        source.execute(
          "INSERT INTO playlists VALUES ('p1', 'u1', 'Favorites')",
        );
      } finally {
        source.close();
      }
      return sourcePath;
    }

    String createSqliteAdvancedSchemaSource(String filename) {
      final sourcePath = p.join(tempDir.path, filename);
      final source = sqlite.sqlite3.open(sourcePath);
      try {
        source.execute('PRAGMA foreign_keys = ON;');
        source.execute('''
CREATE TABLE parent (
  id INTEGER PRIMARY KEY,
  code TEXT NOT NULL UNIQUE,
  status TEXT DEFAULT 'active',
  amount NUMERIC(10,2) NOT NULL CONSTRAINT amount_nonneg CHECK (amount >= 0),
  doubled NUMERIC GENERATED ALWAYS AS (amount * 2) STORED,
  CONSTRAINT status_valid CHECK (status IN ('active', 'inactive'))
)
''');
        source.execute('''
CREATE TABLE child (
  id INTEGER PRIMARY KEY,
  parent_id INTEGER REFERENCES parent(id) ON DELETE CASCADE ON UPDATE RESTRICT,
  code_ref TEXT REFERENCES parent(code) ON DELETE CASCADE ON UPDATE CASCADE,
  value INTEGER DEFAULT 5 CHECK (value > 0),
  CONSTRAINT child_positive CHECK (id > 0)
)
''');
        source.execute(
          'CREATE UNIQUE INDEX child_parent_code_uq ON child (parent_id, code_ref)',
        );
        source.execute(
          'CREATE INDEX child_parent_partial ON child (parent_id) WHERE parent_id IS NOT NULL',
        );
        source.execute(
          'CREATE INDEX child_code_lower_idx ON child ((LOWER(code_ref)))',
        );
        source.execute(
          "INSERT INTO parent (id, code, amount) VALUES (1, 'ADA-001', 10.5)",
        );
        source.execute(
          "INSERT INTO parent (id, code, status, amount) VALUES (2, 'GRACE-002', 'inactive', 20.0)",
        );
        source.execute(
          "INSERT INTO child (id, parent_id, code_ref, value) VALUES (1, 1, 'ADA-001', 7)",
        );
        source.execute(
          "INSERT INTO child (id, parent_id, code_ref) VALUES (2, 2, 'GRACE-002')",
        );
      } finally {
        source.close();
      }
      return sourcePath;
    }

    String createExcelSource(String filename) {
      final sourcePath = p.join(tempDir.path, filename);
      final workbook = xls.Excel.createExcel();
      workbook.rename('Sheet1', 'people');

      final people = workbook['people'];
      people.cell(xls.CellIndex.indexByString('A1')).value = xls.TextCellValue(
        'id',
      );
      people.cell(xls.CellIndex.indexByString('B1')).value = xls.TextCellValue(
        'name',
      );
      people.cell(xls.CellIndex.indexByString('C1')).value = xls.TextCellValue(
        'active',
      );
      people.cell(xls.CellIndex.indexByString('D1')).value = xls.TextCellValue(
        'created_at',
      );
      people.cell(xls.CellIndex.indexByString('A2')).value = xls.IntCellValue(
        1,
      );
      people.cell(xls.CellIndex.indexByString('B2')).value = xls.TextCellValue(
        'Ada',
      );
      people.cell(xls.CellIndex.indexByString('C2')).value = xls.BoolCellValue(
        true,
      );
      people.cell(xls.CellIndex.indexByString('D2')).value =
          xls.DateTimeCellValue.fromDateTime(DateTime.utc(2026, 3, 10, 12, 0));
      people.cell(xls.CellIndex.indexByString('A3')).value = xls.IntCellValue(
        2,
      );
      people.cell(xls.CellIndex.indexByString('B3')).value = xls.TextCellValue(
        'Grace',
      );
      people.cell(xls.CellIndex.indexByString('C3')).value = xls.BoolCellValue(
        false,
      );
      people.cell(xls.CellIndex.indexByString('D3')).value =
          xls.DateTimeCellValue.fromDateTime(DateTime.utc(2026, 3, 11, 9, 30));

      final metrics = workbook['metrics'];
      metrics.cell(xls.CellIndex.indexByString('A1')).value = xls.TextCellValue(
        'quarter',
      );
      metrics.cell(xls.CellIndex.indexByString('B1')).value = xls.TextCellValue(
        'revenue',
      );
      metrics.cell(xls.CellIndex.indexByString('C1')).value = xls.TextCellValue(
        'calculated',
      );
      metrics.cell(xls.CellIndex.indexByString('A2')).value = xls.TextCellValue(
        'Q1',
      );
      metrics.cell(xls.CellIndex.indexByString('B2')).value =
          xls.DoubleCellValue(1200.5);
      metrics.cell(xls.CellIndex.indexByString('C2')).value =
          const xls.FormulaCellValue('SUM(B2)');
      metrics.cell(xls.CellIndex.indexByString('A3')).value = xls.TextCellValue(
        'Q2',
      );
      metrics.cell(xls.CellIndex.indexByString('B3')).value =
          xls.DoubleCellValue(1800.25);
      metrics.cell(xls.CellIndex.indexByString('C3')).value =
          const xls.FormulaCellValue('SUM(B3)');

      final bytes = workbook.save();
      File(sourcePath).writeAsBytesSync(bytes!);
      return sourcePath;
    }

    String createSqlDumpSource(String filename) {
      final sourcePath = p.join(tempDir.path, filename);
      final dump = '''
SET NAMES latin1;
CREATE TABLE `people` (
  `id` INT NOT NULL,
  `name` VARCHAR(255) NOT NULL,
  `active` TINYINT(1) DEFAULT 1,
  PRIMARY KEY (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=latin1;
INSERT INTO `people` (`id`, `name`, `active`) VALUES
  (1, 'José', 1),
  (2, 'Ana', 0);
LOCK TABLES `people` WRITE;
UNLOCK TABLES;
CREATE TABLE `metrics` (
  `quarter` VARCHAR(16) NOT NULL,
  `revenue` DECIMAL(10,2),
  PRIMARY KEY (`quarter`)
);
INSERT INTO `metrics` VALUES ('Q1', 1200.50), ('Q2', 1800.25);
''';
      File(sourcePath).writeAsBytesSync(latin1.encode(dump));
      return sourcePath;
    }

    String resolveExcelFixturePackPath() {
      final candidates = <String>[
        p.normalize(
          p.join(
            Directory.current.path,
            '..',
            '..',
            'test-data',
            'excel-test-pack',
          ),
        ),
        p.normalize(
          p.join(Directory.current.path, '..', '..', 'test-data', 'excel'),
        ),
        p.normalize(
          p.join(Directory.current.path, 'test-data', 'excel-test-pack'),
        ),
        p.normalize(p.join(Directory.current.path, 'test-data', 'excel')),
      ];
      for (final candidate in candidates) {
        if (Directory(candidate).existsSync()) {
          return candidate;
        }
      }
      throw StateError(
        'Could not locate test-data/excel-test-pack from ${Directory.current.path}',
      );
    }

    String resolveJsonFixturePath(String filename) {
      final candidates = <String>[
        p.normalize(
          p.join(
            Directory.current.path,
            '..',
            '..',
            'test-data',
            'json',
            filename,
          ),
        ),
        p.normalize(
          p.join(Directory.current.path, 'test-data', 'json', filename),
        ),
      ];
      for (final candidate in candidates) {
        if (File(candidate).existsSync()) {
          return candidate;
        }
      }
      throw StateError(
        'Could not locate test-data/json/$filename from ${Directory.current.path}',
      );
    }

    String resolveSqlFixturePath(String filename) {
      final candidates = <String>[
        p.normalize(
          p.join(
            Directory.current.path,
            '..',
            '..',
            'test-data',
            'sql_related',
            filename,
          ),
        ),
        p.normalize(
          p.join(Directory.current.path, 'test-data', 'sql_related', filename),
        ),
      ];
      for (final candidate in candidates) {
        if (File(candidate).existsSync()) {
          return candidate;
        }
      }
      throw StateError(
        'Could not locate test-data/sql_related/$filename from ${Directory.current.path}',
      );
    }

    setUp(() async {
      final lib = nativeLib;
      if (lib == null) {
        throw Exception(skipReason);
      }
      tempDir = await Directory.systemTemp.createTemp('decent-bench-phase1-');
      dbPath = p.join(tempDir.path, 'phase1.ddb');
      bridge = DecentDbBridge(resolver: _FixedResolver(lib));
      await bridge.initialize();
      await bridge.openDatabase(dbPath);
    });

    tearDown(() async {
      await bridge.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('supports CSV export from query results', skip: skipReason, () async {
      await exec(
        'CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL)',
      );
      await exec("INSERT INTO users VALUES (1, 'Ada')");
      await exec("INSERT INTO users VALUES (2, 'Grace')");

      final exportPath = p.join(tempDir.path, 'users.csv');
      final export = await bridge.exportCsv(
        sql: 'SELECT id, name FROM users ORDER BY id',
        params: const <Object?>[],
        pageSize: 1,
        path: exportPath,
        delimiter: ',',
        includeHeaders: true,
      );

      expect(export.rowCount, 2);
      expect(
        await File(exportPath).readAsString(),
        allOf(contains('id,name'), contains('Ada'), contains('Grace')),
      );
    });

    test(
      'surfaces native v2.5 values and exports typed CSV/JSON/NDJSON values',
      skip: skipReason,
      () async {
        await exec(
          'CREATE TABLE native_values ('
          'id INT64 PRIMARY KEY, '
          "status ENUM('draft','published') NOT NULL, "
          'seen_date DATE, '
          'seen_time TIME, '
          'seen_at TIMESTAMPTZ, '
          'span INTERVAL, '
          'ip IPADDR, '
          'net CIDR, '
          'mac MACADDR, '
          'mac8 MACADDR8, '
          'geom GEOMETRY, '
          'geog GEOGRAPHY)',
        );
        await exec(
          'INSERT INTO native_values VALUES ('
          "1, 'published', '2026-05-01', '09:30:01', "
          "'2026-05-19T12:34:56Z', '1 day', "
          "'192.168.1.15', '10.0.0.0/24', '08:00:27:13:69:77', "
          "'08:00:27:13:69:77:aa:bb', "
          "ST_GeomFromText('POINT(1 2)'), ST_GeogPoint(-90.0, 38.0))",
        );

        final rows = await queryAllRows(
          'SELECT status, seen_date, seen_time, seen_at, span, ip, net, mac, '
          'mac8, geom, geog FROM native_values',
        );
        final row = rows.single;

        expect(row['status'], isA<NativeEnumCellValue>());
        expect(row['seen_date'], isA<DateTime>());
        expect(row['seen_time'], isA<Duration>());
        expect(row['seen_at'], isA<DateTime>());
        expect(row['span'], isA<NativeIntervalCellValue>());
        expect(row['ip'], '192.168.1.15');
        expect(row['net'], '10.0.0.0/24');
        expect(row['mac'], '08:00:27:13:69:77');
        expect(row['mac8'], '08:00:27:13:69:77:aa:bb');
        expect(row['geom'], isA<Uint8List>());
        expect(row['geog'], isA<Uint8List>());
        expect(
          formatTypedCellValue(row['geom'], typeName: 'GEOMETRY'),
          startsWith('GEOMETRY EWKB'),
        );

        final exportPath = p.join(tempDir.path, 'native-values.csv');
        final export = await bridge.exportCsv(
          sql:
              'SELECT status, seen_date, seen_time, seen_at, span, ip, net, mac, '
              'mac8, geom, geog FROM native_values',
          params: const <Object?>[],
          pageSize: 8,
          path: exportPath,
          delimiter: ',',
          includeHeaders: true,
        );
        final csv = await File(exportPath).readAsString();

        expect(export.rowCount, 1);
        expect(
          csv,
          contains('status,seen_date,seen_time,seen_at,span,ip,net,mac,mac8'),
        );
        expect(csv, isNot(contains('DecentDBEnumValue')));
        expect(csv, isNot(contains('DecentDBIntervalValue')));
        expect(csv, contains('192.168.1.15'));
        expect(csv, contains('10.0.0.0/24'));
        expect(csv, contains('2026-05-01'));
        expect(csv, contains('09:30:01'));
        expect(csv, contains('1d'));
        expect(csv, contains('08:00:27:13:69:77:aa:bb'));
        expect(csv, contains('GEOMETRY EWKB'));
        expect(csv, contains('GEOGRAPHY EWKB'));

        final jsonPath = p.join(tempDir.path, 'native-values.json');
        final jsonExport = await bridge.exportJson(
          sql:
              'SELECT status, seen_date, seen_time, seen_at, span, ip, net, mac, '
              'mac8, geom, geog FROM native_values',
          params: const <Object?>[],
          pageSize: 8,
          path: jsonPath,
          format: 'json',
          pretty: false,
          includeMetadata: true,
        );
        final jsonPayload = jsonDecode(
          await File(jsonPath).readAsString(),
        ) as Map<String, Object?>;
        final jsonRows = jsonPayload['rows']! as List<Object?>;
        final jsonRow = jsonRows.single! as Map<String, Object?>;
        final jsonMetadata = jsonPayload['metadata']! as Map<String, Object?>;

        expect(jsonExport.rowCount, 1);
        expect(jsonMetadata['columns'], isA<List<Object?>>());
        expect(jsonRow['status'], isA<Map<String, Object?>>());
        expect(jsonRow['span'], isA<Map<String, Object?>>());
        expect(jsonRow['geom'], isA<Map<String, Object?>>());
        expect(jsonRow['geog'], isA<Map<String, Object?>>());
        expect(jsonRow['seen_date'], '2026-05-01');
        expect(jsonRow['seen_time'], '09:30:01');
        expect(jsonRow['seen_at'], '2026-05-19T12:34:56.000Z');
        expect(jsonRow['ip'], '192.168.1.15');
        expect(jsonRow['net'], '10.0.0.0/24');
        expect(jsonRow['mac'], '08:00:27:13:69:77');
        expect(jsonRow['mac8'], '08:00:27:13:69:77:aa:bb');
        final jsonGeom = jsonRow['geom']! as Map<String, Object?>;
        final jsonGeog = jsonRow['geog']! as Map<String, Object?>;
        expect(jsonGeom['display'], contains('GEOMETRY EWKB'));
        expect(jsonGeom['ewkb_base64'], isA<String>());
        expect(jsonGeog['display'], contains('GEOGRAPHY EWKB'));
        expect(jsonGeog['ewkb_base64'], isA<String>());

        final ndjsonPath = p.join(tempDir.path, 'native-values.ndjson');
        final ndjsonExport = await bridge.exportJson(
          sql:
              'SELECT status, seen_date, seen_time, seen_at, span, ip, net, mac, '
              'mac8, geom, geog FROM native_values',
          params: const <Object?>[],
          pageSize: 1,
          path: ndjsonPath,
          format: 'ndjson',
          pretty: false,
          includeMetadata: false,
        );
        final ndjsonLines = (await File(
          ndjsonPath,
        ).readAsLines()).where((line) => line.trim().isNotEmpty).toList();

        expect(ndjsonExport.rowCount, 1);
        expect(ndjsonLines, hasLength(1));
        final ndjsonRow =
            jsonDecode(ndjsonLines.single)! as Map<String, Object?>;
        expect(ndjsonRow['status'], isA<Map<String, Object?>>());
        expect(ndjsonRow['seen_date'], '2026-05-01');
        expect(ndjsonRow['seen_time'], '09:30:01');
        expect(ndjsonRow['seen_at'], '2026-05-19T12:34:56.000Z');
        expect(ndjsonRow['span'], isA<Map<String, Object?>>());
        expect(ndjsonRow['ip'], '192.168.1.15');
        expect(ndjsonRow['net'], '10.0.0.0/24');
        expect(ndjsonRow['mac'], '08:00:27:13:69:77');
        expect(ndjsonRow['mac8'], '08:00:27:13:69:77:aa:bb');
        expect(ndjsonRow['geom'], isA<Map<String, Object?>>());
        expect(ndjsonRow['geog'], isA<Map<String, Object?>>());
        final ndjsonGeom = ndjsonRow['geom']! as Map<String, Object?>;
        final ndjsonGeog = ndjsonRow['geog']! as Map<String, Object?>;
        expect(ndjsonGeom['display'], contains('GEOMETRY EWKB'));
        expect(ndjsonGeom['ewkb_base64'], isA<String>());
        expect(ndjsonGeog['display'], contains('GEOGRAPHY EWKB'));
        expect(ndjsonGeog['ewkb_base64'], isA<String>());
      },
    );

    test('supports parameters and paged cursors', skip: skipReason, () async {
      await exec('CREATE TABLE nums (id INTEGER PRIMARY KEY, label TEXT)');
      for (var i = 1; i <= 5; i++) {
        await exec(
          'INSERT INTO nums VALUES (\$1, \$2)',
          params: <Object?>[i, 'n$i'],
        );
      }

      final firstPage = await runQuery(
        'SELECT id, label FROM nums WHERE id >= \$1 ORDER BY id',
        params: const <Object?>[2],
        pageSize: 2,
      );

      expect(firstPage.rows.length, 2);
      expect(firstPage.rows.first['id'], 2);
      expect(firstPage.rows.last['id'], 3);
      expect(firstPage.cursorId, isNotNull);

      final rows = <Map<String, Object?>>[...firstPage.rows];
      var cursorId = firstPage.cursorId;
      while (cursorId != null) {
        final nextPage = await bridge.fetchNextPage(
          cursorId: cursorId,
          pageSize: 2,
        );
        rows.addAll(nextPage.rows);
        cursorId = nextPage.cursorId;
      }

      expect(
        rows.map((row) => row['id']),
        orderedEquals(<Object?>[2, 3, 4, 5]),
      );
      expect(
        rows.map((row) => row['label']),
        orderedEquals(<Object?>['n2', 'n3', 'n4', 'n5']),
      );
    });

    test(
      'handles broader schema snapshots and larger paged result sets',
      skip: skipReason,
      () async {
        for (var i = 0; i < 24; i++) {
          await exec(
            'CREATE TABLE bulk_table_$i (id INTEGER PRIMARY KEY, label TEXT)',
          );
        }
        await exec(
          'CREATE TABLE large_rows (id INTEGER PRIMARY KEY, label TEXT NOT NULL)',
        );
        for (var i = 1; i <= 1500; i++) {
          await exec(
            'INSERT INTO large_rows VALUES (\$1, \$2)',
            params: <Object?>[i, 'row-$i'],
          );
        }

        final schema = await bridge.loadSchema();
        final rows = await queryAllRows(
          'SELECT id, label FROM large_rows ORDER BY id',
          pageSize: 128,
        );

        expect(
          schema.tables.where((table) => table.name.startsWith('bulk_table_')),
          hasLength(24),
        );
        expect(rows, hasLength(1500));
        expect(rows.first['id'], 1);
        expect(rows.last['id'], 1500);
      },
    );

    test('supports views and indexes', skip: skipReason, () async {
      await exec(
        'CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL)',
      );
      await exec("INSERT INTO users VALUES (1, 'Ada')");
      await exec("INSERT INTO users VALUES (2, 'Grace')");
      await exec('CREATE VIEW user_names AS SELECT id, name FROM users');
      await exec('CREATE INDEX idx_users_name ON users (name)');

      final viewRows = await queryAllRows(
        'SELECT id, name FROM user_names ORDER BY id',
      );
      final schema = await bridge.loadSchema();

      expect(viewRows.length, 2);
      expect(viewRows.first['name'], 'Ada');
      expect(schema.tables.any((item) => item.name == 'users'), isTrue);
      expect(schema.views.any((item) => item.name == 'user_names'), isTrue);
      expect(
        schema.indexes.any((item) => item.name == 'idx_users_name'),
        isTrue,
      );
      final users = schema.objectNamed('users');
      final userNames = schema.objectNamed('user_names');
      final userNameIndex = schema.indexes.firstWhere(
        (item) => item.name == 'idx_users_name',
      );
      expect(users, isNotNull);
      expect(users!.ddl, contains('CREATE TABLE "users"'));
      expect(users.temporary, isFalse);
      expect(userNames, isNotNull);
      expect(userNames!.ddl, contains('CREATE VIEW "user_names"'));
      expect(userNames.temporary, isFalse);
      expect(userNameIndex.ddl, contains('CREATE INDEX "idx_users_name"'));
      expect(userNameIndex.temporary, isFalse);
      expect(userNameIndex.predicateSql, anyOf(isNull, isEmpty));
    });

    test(
      'maps table-level foreign keys onto schema columns',
      skip: skipReason,
      () async {
        await exec(
          'CREATE TABLE "Artists" ('
          '"Id" INT64 NOT NULL PRIMARY KEY UNIQUE, '
          '"Name" TEXT NOT NULL'
          ')',
        );
        await exec(
          'CREATE TABLE "Albums" ('
          '"Id" INT64 NOT NULL PRIMARY KEY UNIQUE, '
          '"ArtistId" INT64 NOT NULL, '
          '"Name" TEXT NOT NULL, '
          'FOREIGN KEY ("ArtistId") REFERENCES "Artists" ("Id")'
          ')',
        );

        final schema = await bridge.loadSchema();
        final albums = schema.objectNamed('Albums');
        final artistId = albums!.columns.firstWhere(
          (column) => column.name == 'ArtistId',
        );

        expect(artistId.refTable, 'Artists');
        expect(artistId.refColumn, 'Id');
        expect(artistId.refOnDelete, 'NO ACTION');
        expect(artistId.refOnUpdate, 'NO ACTION');
      },
    );

    test(
      'exposes tooling metadata and query contracts',
      skip: skipReason,
      () async {
        await exec(
          'CREATE TABLE contract_users (id INT64 PRIMARY KEY, email TEXT NOT NULL)',
        );

        final metadata = await bridge.getToolingMetadata();
        final contract = await bridge.describeQueryContract(
          r'SELECT id, email FROM contract_users WHERE id = $1',
        );

        expect(metadata.metadataVersion, 1);
        expect(
          metadata.schemaFingerprintAlgorithm,
          'sha256:decentdb-tooling-schema-v1',
        );
        expect(metadata.schemaFingerprint, hasLength(64));
        expect(metadata.capabilities.queryDescribe, isTrue);
        expect(contract.contractVersion, 1);
        expect(contract.statementKind, 'query');
        expect(contract.readOnly, isTrue);
        expect(contract.schemaFingerprint, metadata.schemaFingerprint);
        expect(contract.parameters.single.name, r'$1');
        expect(contract.parameters.single.typeName, 'INT64');
        expect(contract.parameters.single.sourceColumn, 'id');
        expect(contract.resultColumns.map((column) => column.name), <String>[
          'id',
          'email',
        ]);
        expect(contract.resultColumns.last.typeName, 'TEXT');
      },
    );

    test(
      'supports recursive CTEs and cursor cancellation',
      skip: skipReason,
      () async {
        const recursiveSql = '''
WITH RECURSIVE cnt(x) AS (
  SELECT 1
  UNION ALL
  SELECT x + 1 FROM cnt WHERE x < 5
)
SELECT x FROM cnt
''';

        final firstPage = await runQuery(recursiveSql, pageSize: 2);
        expect(
          firstPage.rows.map((row) => row['x']),
          orderedEquals(<Object?>[1, 2]),
        );
        expect(firstPage.cursorId, isNotNull);

        await bridge.cancelQuery(firstPage.cursorId!);
        await expectBridgeFailure(
          () =>
              bridge.fetchNextPage(cursorId: firstPage.cursorId!, pageSize: 2),
          containsMessage: 'Query cursor is no longer available.',
        );

        final rows = await queryAllRows(recursiveSql, pageSize: 10);
        expect(
          rows.map((row) => row['x']),
          orderedEquals(<Object?>[1, 2, 3, 4, 5]),
        );
      },
    );

    test(
      'supports constraints and generated stored columns',
      skip: skipReason,
      () async {
        await exec('''
CREATE TABLE line_items (
  id INTEGER PRIMARY KEY,
  sku TEXT NOT NULL UNIQUE,
  price REAL NOT NULL CHECK (price > 0),
  qty INTEGER NOT NULL CHECK (qty > 0),
  status TEXT DEFAULT 'active',
  total REAL GENERATED ALWAYS AS (price * qty) STORED
)
''');

        await exec(
          'INSERT INTO line_items (id, sku, price, qty) VALUES (1, \$1, \$2, \$3)',
          params: const <Object?>['A-1', 9.5, 2],
        );

        final rows = await queryAllRows(
          'SELECT sku, status, total FROM line_items WHERE id = 1',
        );
        expect(rows.single['sku'], 'A-1');
        expect(rows.single['status'], 'active');
        expect(rows.single['total'], closeTo(19.0, 0.0001));

        await expectBridgeFailure(
          () => exec(
            'INSERT INTO line_items (id, sku, price, qty) VALUES (2, \$1, \$2, \$3)',
            params: const <Object?>['A-1', 5.0, 1],
          ),
        );
        await expectBridgeFailure(
          () => exec(
            'INSERT INTO line_items (id, sku, price, qty) VALUES (3, \$1, \$2, \$3)',
            params: const <Object?>['B-2', 5.0, 0],
          ),
        );

        await bridge.openDatabase(dbPath);
        final reopenedRows = await queryAllRows(
          'SELECT total FROM line_items WHERE id = 1',
        );
        final schema = await bridge.loadSchema();
        final lineItems = schema.objectNamed('line_items');
        final statusColumn = lineItems!.columns.firstWhere(
          (column) => column.name == 'status',
        );
        final totalColumn = lineItems.columns.firstWhere(
          (column) => column.name == 'total',
        );

        expect(reopenedRows.single['total'], closeTo(19.0, 0.0001));
        expect(lineItems.ddl, contains('CREATE TABLE "line_items"'));
        final checkExprs = lineItems.checks
            .map((check) => check.exprSql.replaceAll(' ', ''))
            .toList();
        expect(
          checkExprs,
          contains(
            predicate<String>(
              (expr) => expr.contains('price') && expr.contains('>0'),
            ),
          ),
        );
        expect(
          checkExprs,
          contains(
            predicate<String>(
              (expr) => expr.contains('qty') && expr.contains('>0'),
            ),
          ),
        );
        expect(statusColumn.defaultExpr, contains('active'));
        expect(totalColumn.generatedStored, isTrue);
        final generatedExpr = totalColumn.generatedExpr!.replaceAll(' ', '');
        expect(generatedExpr, contains('price'));
        expect(generatedExpr, contains('qty'));
        expect(generatedExpr, contains('*'));
      },
    );

    test('supports window and aggregate functions', skip: skipReason, () async {
      await exec(
        'CREATE TABLE payroll (id INTEGER PRIMARY KEY, dept TEXT, employee TEXT, salary INTEGER)',
      );
      await exec("INSERT INTO payroll VALUES (1, 'eng', 'Ada', 120)");
      await exec("INSERT INTO payroll VALUES (2, 'eng', 'Grace', 110)");
      await exec("INSERT INTO payroll VALUES (3, 'ops', 'Linus', 90)");
      await exec("INSERT INTO payroll VALUES (4, 'ops', 'Ken', 80)");

      final rankedRows = await queryAllRows('''
SELECT dept, employee, salary, ROW_NUMBER() OVER (
  PARTITION BY dept
  ORDER BY salary DESC
) AS rn
FROM payroll
ORDER BY dept, rn
''');
      final aggregateRows = await queryAllRows('''
SELECT dept, COUNT(*) AS members, SUM(salary) AS total_salary
FROM payroll
GROUP BY dept
ORDER BY dept
''');

      expect(rankedRows.first['employee'], 'Ada');
      expect(rankedRows.first['rn'], 1);
      expect(rankedRows[2]['employee'], 'Linus');
      expect(rankedRows[2]['rn'], 1);
      expect(aggregateRows.first['dept'], 'eng');
      expect(aggregateRows.first['members'], 2);
      expect(aggregateRows.first['total_salary'], 230);
      expect(aggregateRows.last['dept'], 'ops');
      expect(aggregateRows.last['total_salary'], 170);
    });

    test('supports JSON table-valued functions', skip: skipReason, () async {
      final eachRows = await queryAllRows(
        '''SELECT key, value, type FROM json_each('{"name":"Alice","age":30}') ORDER BY key''',
      );
      final treeRows = await queryAllRows(
        '''SELECT key, value, type, path FROM json_tree('{"a":1,"b":[2,3]}')''',
      );

      final ageRow = eachRows.firstWhere((row) => row['key'] == 'age');
      final nameRow = eachRows.firstWhere((row) => row['key'] == 'name');

      expect(eachRows.length, 2);
      expect(ageRow['type'], 'number');
      expect(ageRow['value'].toString(), '30');
      expect(nameRow['type'], 'string');
      expect(nameRow['value'].toString(), contains('Alice'));
      expect(
        treeRows.any(
          (row) => row['type'] == 'object' && row['path'].toString() == r'$',
        ),
        isTrue,
      );
      expect(
        treeRows.any(
          (row) =>
              row['key'] == 'a' &&
              row['type'] == 'number' &&
              row['path'].toString() == r'$.a',
        ),
        isTrue,
      );
    });

    test('supports transactions and savepoints', skip: skipReason, () async {
      await exec('CREATE TABLE txn_events (id INTEGER PRIMARY KEY, note TEXT)');
      await exec('BEGIN');
      await exec("INSERT INTO txn_events VALUES (1, 'kept')");
      await exec('SAVEPOINT sp1');
      await exec("INSERT INTO txn_events VALUES (2, 'rolled-back')");
      await exec('ROLLBACK TO SAVEPOINT sp1');
      await exec('COMMIT');

      final rows = await queryAllRows(
        'SELECT id, note FROM txn_events ORDER BY id',
      );
      expect(rows.length, 1);
      expect(rows.single['id'], 1);
      expect(rows.single['note'], 'kept');
    });

    test('supports row triggers', skip: skipReason, () async {
      await exec(
        'CREATE TABLE events (id INTEGER PRIMARY KEY, label TEXT NOT NULL)',
      );
      await exec('CREATE TABLE audit (tag TEXT)');
      await exec(
        "CREATE TRIGGER events_ins_audit AFTER INSERT ON events FOR EACH ROW EXECUTE FUNCTION decentdb_exec_sql('INSERT INTO audit(tag) VALUES (''I'')')",
      );
      await exec("INSERT INTO events VALUES (1, 'launch')");

      final auditRows = await queryAllRows('SELECT tag FROM audit');
      final schema = await bridge.loadSchema();
      final trigger = schema.triggers.singleWhere(
        (item) => item.name == 'events_ins_audit',
      );

      expect(auditRows.single['tag'], 'I');
      expect(trigger.targetName, 'events');
      expect(trigger.targetKind, 'table');
      expect(trigger.timing.toLowerCase(), 'after');
      expect(trigger.events, contains('insert'));
      expect(trigger.forEachRow, isTrue);
      expect(trigger.temporary, isFalse);
      expect(trigger.actionSql, contains('INSERT INTO audit(tag)'));
      expect(trigger.ddl, contains('CREATE TRIGGER "events_ins_audit"'));
    });

    test('supports temp tables and temp views', skip: skipReason, () async {
      await exec('CREATE TEMP TABLE temp_results (id INTEGER, value TEXT)');
      await exec("INSERT INTO temp_results VALUES (1, 'ephemeral')");
      await exec(
        'CREATE TEMP VIEW temp_summary AS SELECT value FROM temp_results',
      );

      final tempRows = await queryAllRows('SELECT value FROM temp_summary');
      final tempSchema = await bridge.loadSchema();
      final tempTable = tempSchema.objectNamed('temp_results');
      final tempView = tempSchema.objectNamed('temp_summary');

      expect(tempRows.single['value'], 'ephemeral');
      expect(tempTable, isNotNull);
      expect(tempTable!.temporary, isTrue);
      expect(tempTable.ddl, contains('CREATE TEMP TABLE "temp_results"'));
      expect(tempView, isNotNull);
      expect(tempView!.temporary, isTrue);
      expect(tempView.ddl, contains('CREATE TEMP VIEW "temp_summary"'));

      await bridge.openDatabase(dbPath);
      await expectBridgeFailure(
        () => queryAllRows('SELECT value FROM temp_summary'),
      );
      final reopenedSchema = await bridge.loadSchema();
      expect(reopenedSchema.objectNamed('temp_results'), isNull);
      expect(reopenedSchema.objectNamed('temp_summary'), isNull);
    });

    test(
      'supports v2.8 pragma probes and SQL parity inspection surfaces',
      skip: skipReason,
      () async {
        await exec(
          'CREATE TABLE parity_items (id INTEGER PRIMARY KEY, label TEXT NOT NULL)',
        );
        await exec("INSERT INTO parity_items VALUES (1, 'alpha')");
        await exec("INSERT INTO parity_items VALUES (2, 'beta')");
        await exec('PRAGMA user_version = 260');
        await exec('PRAGMA application_id = 26001');

        final userVersionRows = await queryAllRows('PRAGMA user_version');
        final applicationIdRows = await queryAllRows('PRAGMA application_id');
        final seriesRows = await queryAllRows(
          'SELECT value FROM generate_series(2, 4) ORDER BY value',
        );
        final sqliteSchemaRows = await queryAllRows(
          "SELECT name FROM sqlite_schema WHERE type = 'table' ORDER BY name",
        );
        final informationSchemaRows = await queryAllRows(
          'SELECT COUNT(*) AS row_count FROM information_schema.tables',
        );

        expect(userVersionRows, hasLength(1));
        expect(userVersionRows.single['user_version'], 260);
        expect(applicationIdRows, hasLength(1));
        expect(applicationIdRows.single['application_id'], 26001);
        expect(
          seriesRows.map((row) => row['value']),
          orderedEquals(<Object?>[2, 3, 4]),
        );
        expect(
          sqliteSchemaRows.map((row) => row['name']),
          contains('parity_items'),
        );
        expect(informationSchemaRows, hasLength(1));
        expect(informationSchemaRows.single['row_count'], isA<num>());
        expect(
          informationSchemaRows.single['row_count']! as num,
          greaterThanOrEqualTo(1),
        );
      },
    );

    test(
      'loads DecentDB sys inspection metrics through prepared paging',
      skip: skipReason,
      () async {
        final metrics = await bridge.loadOperationalMetrics();

        expect(metrics.view('native.write_queue_metrics'), isNotNull);
        for (final name in <String>[
          'sys.wal_metrics',
          'sys.storage_metrics',
          'sys.write_queue_metrics',
          'sys.sync_status',
          'sys.sync_retention',
          'sys.sync_peer_lag',
          'sys.sync_relay_status',
          'sys.reactive_metrics',
          'sys.reactive_subscriptions',
          'sys.extensions',
          'sys.extension_functions',
          'sys.extension_collations',
          'sys.extension_dependencies',
          'sys.extension_validation',
          'sys.process_coordination',
          'sys.process_readers',
          'sys.process_lock_metrics',
          'sys.plan_cache',
          'sys.plan_cache_summary',
          'sys.doctor_findings',
          'sys.fix_plan',
          'sys.sync_shapes',
          'sys.sync_shape_clients',
          'sys.sync_changeset_history',
          'sys.sync_relay_sessions',
        ]) {
          final view = metrics.view(name);
          expect(view, isNotNull, reason: name);
          expect(view!.available, isTrue, reason: name);
          expect(view.error, isNull, reason: name);
          expect(view.columns, isNotEmpty, reason: name);
        }
        expect(metrics.view('decentdb.sys_inspection_views'), isNull);
      },
    );

    test(
      'supports native branch and snapshot workflow',
      skip: skipReason,
      () async {
        await exec(
          'CREATE TABLE branch_items (id INTEGER PRIMARY KEY, label TEXT NOT NULL)',
        );
        await exec("INSERT INTO branch_items VALUES (1, 'main')");

        final snapshot = await bridge.createSnapshot(name: 'baseline');
        expect(snapshot.name, 'baseline');
        expect(snapshot.ref, 'snapshot:baseline');

        final branch = await bridge.createBranch(
          branchName: 'experiment',
          fromRef: snapshot.ref,
        );
        expect(branch.name, 'experiment');

        await bridge.runQueryOnBranch(
          sql: "INSERT INTO branch_items VALUES (2, 'branch')",
          branchName: 'experiment',
          params: const <Object?>[],
          pageSize: 64,
        );
        final branchPage = await bridge.runQueryOnBranch(
          sql: 'SELECT label FROM branch_items ORDER BY id',
          branchName: 'experiment',
          params: const <Object?>[],
          pageSize: 64,
        );
        expect(
          branchPage.rows.map((row) => row['label']),
          orderedEquals(<Object?>['main', 'branch']),
        );

        final branches = await bridge.listBranches();
        expect(branches.map((item) => item.name), contains('experiment'));
        expect(
          branches.firstWhere((item) => item.name == 'main').isCurrent,
          isTrue,
        );

        final snapshots = await bridge.listSnapshots();
        expect(
          snapshots.map((item) => item.ref),
          contains('snapshot:baseline'),
        );

        final diff = await bridge.branchDiff(
          leftRef: 'main',
          rightRef: 'experiment',
        );
        expect(diff.addedRows, 1);
        expect(diff.rows.single.tableName, 'branch_items');
        expect(diff.rows.single.operation, 'added');
        expect(diff.rows.single.primaryKey, '2');

        final restorePreview = await bridge.restoreBranch(
          branchName: 'experiment',
          targetRef: snapshot.ref,
          dryRun: true,
        );
        expect(restorePreview.totalChanges, greaterThanOrEqualTo(1));

        final mergePreview = await bridge.mergeBranch(
          sourceBranch: 'experiment',
          targetBranch: 'main',
          dryRun: true,
        );
        expect(mergePreview.totalChanges, 1);

        final mergeResult = await bridge.mergeBranch(
          sourceBranch: 'experiment',
          targetBranch: 'main',
          dryRun: false,
        );
        expect(mergeResult.totalChanges, 1);

        final mainRows = await queryAllRows(
          'SELECT label FROM branch_items ORDER BY id',
        );
        expect(
          mainRows.map((row) => row['label']),
          orderedEquals(<Object?>['main', 'branch']),
        );

        await bridge.deleteBranch(branchName: 'experiment');
        await bridge.deleteSnapshot(ref: snapshot.ref);
        expect(
          (await bridge.listBranches()).map((item) => item.name),
          isNot(contains('experiment')),
        );
        expect(
          (await bridge.listSnapshots()).map((item) => item.ref),
          isNot(contains(snapshot.ref)),
        );
      },
    );

    test('supports planner introspection', skip: skipReason, () async {
      await exec(
        'CREATE TABLE explain_items (id INTEGER PRIMARY KEY, score INTEGER)',
      );
      await exec('INSERT INTO explain_items VALUES (1, 10)');
      await exec('INSERT INTO explain_items VALUES (2, 20)');

      final explainRows = await queryAllRows(
        'EXPLAIN SELECT id FROM explain_items WHERE score > 10',
      );
      final analyzeRows = await queryAllRows(
        'EXPLAIN ANALYZE SELECT id FROM explain_items WHERE score > 10',
      );

      expect(explainRows, isNotEmpty);
      expect(analyzeRows, isNotEmpty);
      expect(explainRows.first.keys, contains('query_plan'));
      expect(analyzeRows.first.keys, contains('query_plan'));
    });

    test('supports statistics collection', skip: skipReason, () async {
      await exec('CREATE TABLE stats_items (id INTEGER PRIMARY KEY, grp TEXT)');
      await exec("INSERT INTO stats_items VALUES (1, 'a')");
      await exec("INSERT INTO stats_items VALUES (2, 'a')");
      await exec("INSERT INTO stats_items VALUES (3, 'b')");
      await exec('CREATE INDEX idx_stats_grp ON stats_items (grp)');

      await exec('ANALYZE stats_items');

      final rows = await queryAllRows(
        "SELECT COUNT(*) AS row_count FROM stats_items WHERE grp = 'a'",
      );
      expect(rows.single['row_count'], 2);
    });

    test(
      'exercises $expectedDecentDbVersion default-fast prepared INSERT, COUNT(*), and integer PK '
      'projection lookup',
      skip: skipReason,
      () async {
        await exec(
          'CREATE TABLE fast_items '
          '(id INTEGER PRIMARY KEY, label TEXT NOT NULL, value REAL)',
        );
        await exec("INSERT INTO fast_items VALUES (1, 'alpha', 10.0)");
        await exec("INSERT INTO fast_items VALUES (2, 'beta', 20.0)");
        await exec("INSERT INTO fast_items VALUES (3, 'gamma', 30.0)");

        final countRows = await queryAllRows(
          'SELECT COUNT(*) AS cnt FROM fast_items',
        );
        expect(countRows.single['cnt'], 3);

        final lookupRows = await queryAllRows(
          'SELECT label, value FROM fast_items WHERE id = 2',
        );
        expect(lookupRows.single['label'], 'beta');
        expect(lookupRows.single['value'], 20.0);

        final aggRows = await queryAllRows(
          'SELECT SUM(value) AS total FROM fast_items',
        );
        expect(aggRows.single['total'], 60.0);
      },
    );

    test(
      'exercises $expectedDecentDbVersion covering-index INCLUDE projection reads',
      skip: skipReason,
      () async {
        await exec(
          'CREATE TABLE ci_items '
          '(id INTEGER PRIMARY KEY, label TEXT NOT NULL, tag TEXT)',
        );
        await exec("INSERT INTO ci_items VALUES (1, 'a', 'x')");
        await exec("INSERT INTO ci_items VALUES (2, 'b', 'y')");
        await exec(
          'CREATE INDEX idx_ci_label_tag ON ci_items (label) INCLUDE (tag)',
        );

        final rows = await queryAllRows(
          "SELECT label, tag FROM ci_items WHERE label = 'b'",
        );
        expect(rows.single['label'], 'b');
        expect(rows.single['tag'], 'y');
      },
    );

    test(
      'reports $expectedDecentDbVersion storage split (database vs WAL) metadata',
      skip: skipReason,
      () async {
        final metrics = await bridge.loadOperationalMetrics();
        final storageView = metrics.view('sys.storage_metrics');
        expect(storageView, isNotNull);
        expect(storageView!.available, isTrue);
        expect(storageView.columns, isNotEmpty);
        expect(storageView.rows, isNotEmpty);
      },
    );

    test(
      'inspects SQLite sources and loads preview rows',
      skip: skipReason,
      () async {
        final sourcePath = createSqliteSource('phase4-source.sqlite');

        final inspection = await bridge.inspectSqliteSource(
          sourcePath: sourcePath,
        );
        final featureFlags = inspection.tables.firstWhere(
          (table) => table.sourceName == 'feature_flags',
        );
        final blobSamples = inspection.tables.firstWhere(
          (table) => table.sourceName == 'blob_samples',
        );
        final notes = inspection.tables.firstWhere(
          (table) => table.sourceName == 'notes',
        );

        expect(inspection.tables, hasLength(6));
        expect(inspection.warnings, contains(contains('STRICT')));
        expect(inspection.warnings, contains(contains('WITHOUT ROWID')));
        expect(
          featureFlags.columns
              .firstWhere((column) => column.sourceName == 'enabled')
              .targetType,
          'BOOLEAN',
        );
        expect(
          blobSamples.columns
              .firstWhere((column) => column.sourceName == 'price')
              .targetType,
          'DECIMAL(10,2)',
        );
        expect(
          blobSamples.columns
              .firstWhere((column) => column.sourceName == 'payload')
              .targetType,
          'BLOB',
        );
        expect(notes.indexes.single.name, 'idx_notes_title');

        final preview = await bridge.loadSqlitePreview(
          sourcePath: sourcePath,
          tableName: 'notes',
        );
        expect(preview.rows, hasLength(2));
        expect(preview.rows.first['title'], 'Alpha');
      },
    );

    test(
      'imports selected SQLite tables into DecentDB',
      skip: skipReason,
      () async {
        final sourcePath = createSqliteSource('phase4-import.sqlite');
        final inspection = await bridge.inspectSqliteSource(
          sourcePath: sourcePath,
        );
        final targetPath = p.join(tempDir.path, 'phase4-import.ddb');
        final selectedTables = inspection.tables.map((table) {
          if (table.sourceName == 'notes') {
            return table.copyWith(
              targetName: 'imported_notes',
              columns: <SqliteImportColumnDraft>[
                for (final column in table.columns)
                  if (column.sourceName == 'title')
                    column.copyWith(targetName: 'note_title')
                  else
                    column,
              ],
            );
          }
          return table.copyWith(
            selected:
                table.sourceName == 'users' || table.sourceName == 'notes',
          );
        }).toList();
        final request = SqliteImportRequest(
          jobId: 'smoke-import',
          sourcePath: sourcePath,
          targetPath: targetPath,
          importIntoExistingTarget: false,
          replaceExistingTarget: true,
          tables: selectedTables,
        );

        final updates = await bridge.importSqlite(request: request).toList();
        final terminal = updates.last;
        final summary = terminal.summary!;

        expect(terminal.kind, SqliteImportUpdateKind.completed);
        expect(terminal.summary, isNotNull);
        expect(
          summary.importedTables,
          orderedEquals(<String>['users', 'imported_notes']),
        );
        expect(summary.rowsCopiedByTable['users'], 2);
        expect(summary.rowsCopiedByTable['imported_notes'], 2);
        expect(summary.targetTableCount, 2);
        expect(summary.targetIndexCount, greaterThanOrEqualTo(1));
        expect(summary.targetViewCount, 0);
        expect(summary.targetTriggerCount, 0);
        expect(summary.databaseFileBytes, greaterThan(8192));
        expect(summary.walFileBytes, 0);

        await bridge.openDatabase(targetPath);
        final rows = await queryAllRows('''
SELECT u.name, n.note_title
FROM users AS u
JOIN imported_notes AS n ON n.user_id = u.id
ORDER BY n.id
''');
        final schema = await bridge.loadSchema();

        expect(rows, hasLength(2));
        expect(rows.first['name'], 'Ada');
        expect(rows.first['note_title'], 'Alpha');
        expect(rows.last['name'], 'Grace');
        expect(schema.tables.any((table) => table.name == 'users'), isTrue);
        expect(
          schema.tables.any((table) => table.name == 'imported_notes'),
          isTrue,
        );
        expect(
          schema.indexes.any(
            (index) =>
                index.name == 'idx_notes_title' &&
                index.table == 'imported_notes',
          ),
          isTrue,
        );
      },
    );

    test(
      'imports SQLite datetime text with more than 6 fractional digits',
      skip: skipReason,
      () async {
        final sourcePath = createSqliteHighPrecisionTimestampSource(
          'phase4-high-precision.sqlite',
        );
        final inspection = await bridge.inspectSqliteSource(
          sourcePath: sourcePath,
        );
        final events = inspection.tables.singleWhere(
          (table) => table.sourceName == 'events',
        );
        final targetPath = p.join(tempDir.path, 'phase4-high-precision.ddb');
        final request = SqliteImportRequest(
          jobId: 'smoke-high-precision-import',
          sourcePath: sourcePath,
          targetPath: targetPath,
          importIntoExistingTarget: false,
          replaceExistingTarget: true,
          tables: <SqliteImportTableDraft>[events],
        );

        final updates = await bridge.importSqlite(request: request).toList();

        expect(updates.last.kind, SqliteImportUpdateKind.completed);

        await bridge.openDatabase(targetPath);
        final rows = await queryAllRows(
          'SELECT id, created_at, updated_at FROM events ORDER BY id',
        );

        expect(rows, hasLength(2));
      },
    );

    test(
      'inspects and imports SQLite foreign keys that omit the parent column',
      skip: skipReason,
      () async {
        final sourcePath = createSqliteImplicitFkSource(
          'phase4-implicit-fk.sqlite',
        );
        final inspection = await bridge.inspectSqliteSource(
          sourcePath: sourcePath,
        );
        final playlists = inspection.tables.firstWhere(
          (table) => table.sourceName == 'playlists',
        );

        expect(playlists.foreignKeys, hasLength(1));
        expect(playlists.foreignKeys.single.toTable, 'users');
        expect(playlists.foreignKeys.single.toColumn, 'id');

        final targetPath = p.join(tempDir.path, 'phase4-implicit-fk.ddb');
        final updates = await bridge
            .importSqlite(
              request: SqliteImportRequest(
                jobId: 'implicit-fk-import',
                sourcePath: sourcePath,
                targetPath: targetPath,
                importIntoExistingTarget: false,
                replaceExistingTarget: true,
                tables: inspection.tables,
              ),
            )
            .toList();
        final terminal = updates.last;

        expect(terminal.kind, SqliteImportUpdateKind.completed);

        await bridge.openDatabase(targetPath);
        final schema = await bridge.loadSchema();
        final playlistTable = schema.objectNamed('playlists');
        final ownerColumn = playlistTable!.columns.firstWhere(
          (column) => column.name == 'owner_id',
        );

        expect(ownerColumn.refTable, 'users');
        expect(ownerColumn.refColumn, 'id');

        final rows = await queryAllRows('''
SELECT p.name, u.name AS owner_name
FROM playlists AS p
JOIN users AS u ON u.id = p.owner_id
''');
        expect(rows.single['name'], 'Favorites');
        expect(rows.single['owner_name'], 'Ada');
      },
    );

    test(
      'infers TIMESTAMP for SQLite text columns when sampled values are date-like',
      skip: skipReason,
      () async {
        final sourcePath = createSqliteTextDateSource(
          'phase4-text-dates.sqlite',
        );

        final inspection = await bridge.inspectSqliteSource(
          sourcePath: sourcePath,
        );
        final events = inspection.tables.singleWhere(
          (table) => table.sourceName == 'events',
        );

        expect(
          events.columns
              .firstWhere((column) => column.sourceName == 'event_date')
              .targetType,
          'TIMESTAMP',
        );
        expect(
          events.columns
              .firstWhere((column) => column.sourceName == 'created_at')
              .targetType,
          'TIMESTAMP',
        );
        expect(
          events.columns
              .firstWhere((column) => column.sourceName == 'note')
              .targetType,
          'TEXT',
        );
      },
    );

    test(
      'imports advanced SQLite schema features without phase-4 skips',
      skip: skipReason,
      () async {
        final sourcePath = createSqliteAdvancedSchemaSource(
          'phase4-advanced.sqlite',
        );
        final inspection = await bridge.inspectSqliteSource(
          sourcePath: sourcePath,
        );
        final parentDraft = inspection.tables.firstWhere(
          (table) => table.sourceName == 'parent',
        );
        final childDraft = inspection.tables.firstWhere(
          (table) => table.sourceName == 'child',
        );
        final statusColumn = parentDraft.columns.firstWhere(
          (column) => column.sourceName == 'status',
        );
        final doubledColumn = parentDraft.columns.firstWhere(
          (column) => column.sourceName == 'doubled',
        );

        expect(
          inspection.tables.expand((table) => table.skippedItems),
          everyElement(
            isA<SqliteImportSkippedItem>().having(
              (item) => item.reason,
              'reason',
              isNot(contains('Phase 4')),
            ),
          ),
        );
        expect(statusColumn.defaultExpr, contains('active'));
        expect(doubledColumn.generatedStored, isTrue);
        expect(
          doubledColumn.generatedExpr!.replaceAll(' ', ''),
          contains('amount*2'),
        );
        expect(parentDraft.checks, hasLength(2));
        expect(childDraft.checks, hasLength(2));
        expect(
          childDraft.indexes.map((index) => index.name),
          containsAll(<String>[
            'child_parent_code_uq',
            'child_parent_partial',
            'child_code_lower_idx',
          ]),
        );
        expect(
          childDraft.indexes
              .firstWhere((index) => index.name == 'child_parent_code_uq')
              .resolvedElements,
          orderedEquals(<String>['parent_id', 'code_ref']),
        );
        expect(
          childDraft.indexes
              .firstWhere((index) => index.name == 'child_parent_partial')
              .whereSql,
          contains('parent_id'),
        );
        expect(
          childDraft.indexes
              .firstWhere((index) => index.name == 'child_code_lower_idx')
              .resolvedElements
              .single
              .toUpperCase(),
          contains('LOWER'),
        );

        final targetPath = p.join(tempDir.path, 'phase4-advanced.ddb');
        final request = SqliteImportRequest(
          jobId: 'advanced-sqlite-import',
          sourcePath: sourcePath,
          targetPath: targetPath,
          importIntoExistingTarget: false,
          replaceExistingTarget: true,
          tables: inspection.tables.map((table) {
            if (table.sourceName == 'parent') {
              return table.copyWith(
                targetName: 'customer_accounts',
                columns: <SqliteImportColumnDraft>[
                  for (final column in table.columns)
                    switch (column.sourceName) {
                      'code' => column.copyWith(targetName: 'account_code'),
                      'amount' => column.copyWith(targetName: 'balance'),
                      _ => column,
                    },
                ],
              );
            }
            if (table.sourceName == 'child') {
              return table.copyWith(
                targetName: 'account_events',
                columns: <SqliteImportColumnDraft>[
                  for (final column in table.columns)
                    switch (column.sourceName) {
                      'parent_id' => column.copyWith(targetName: 'account_id'),
                      'code_ref' => column.copyWith(
                        targetName: 'account_code_ref',
                      ),
                      _ => column,
                    },
                ],
              );
            }
            return table;
          }).toList(),
        );
        final updates = await bridge.importSqlite(request: request).toList();
        final summary = updates.last.summary!;

        expect(updates.last.kind, SqliteImportUpdateKind.completed);
        expect(summary.skippedItems, isEmpty);
        expect(summary.indexesCreated, hasLength(3));

        await bridge.openDatabase(targetPath);
        final schema = await bridge.loadSchema();
        final customerAccounts = schema.objectNamed('customer_accounts');
        final accountEvents = schema.objectNamed('account_events');
        final importedStatus = customerAccounts!.columns.firstWhere(
          (column) => column.name == 'status',
        );
        final importedDoubled = customerAccounts.columns.firstWhere(
          (column) => column.name == 'doubled',
        );
        final accountId = accountEvents!.columns.firstWhere(
          (column) => column.name == 'account_id',
        );
        final accountCodeRef = accountEvents.columns.firstWhere(
          (column) => column.name == 'account_code_ref',
        );

        expect(importedStatus.defaultExpr, contains('active'));
        expect(importedDoubled.generatedStored, isTrue);
        expect(
          importedDoubled.generatedExpr!.replaceAll(' ', ''),
          contains('balance'),
        );
        expect(
          customerAccounts.checks.map(
            (check) => check.exprSql.replaceAll(' ', ''),
          ),
          contains(
            predicate<String>(
              (expr) => expr.contains('balance') && expr.contains('>=0'),
            ),
          ),
        );
        expect(accountId.refTable, 'customer_accounts');
        expect(accountId.refColumn, 'id');
        expect(accountId.refOnDelete, 'CASCADE');
        expect(accountId.refOnUpdate, 'RESTRICT');
        expect(accountCodeRef.refTable, 'customer_accounts');
        expect(accountCodeRef.refColumn, 'account_code');
        expect(accountCodeRef.refOnDelete, 'CASCADE');
        expect(accountCodeRef.refOnUpdate, 'CASCADE');
        expect(
          schema.indexes.any(
            (index) =>
                index.table == 'account_events' &&
                index.unique &&
                index.columns.length == 2 &&
                index.columns[0] == 'account_id' &&
                index.columns[1] == 'account_code_ref',
          ),
          isTrue,
        );
        expect(
          schema.indexes.any(
            (index) =>
                index.table == 'account_events' &&
                index.predicateSql != null &&
                index.predicateSql!.contains('account_id'),
          ),
          isTrue,
        );
        expect(
          schema.indexes.any(
            (index) =>
                index.table == 'account_events' &&
                index.ddl != null &&
                index.ddl!.toUpperCase().contains('LOWER') &&
                index.ddl!.contains('account_code_ref'),
          ),
          isTrue,
        );

        final generatedRows = await queryAllRows(
          'SELECT doubled FROM customer_accounts WHERE id = 1',
        );
        expect(
          double.parse(generatedRows.single['doubled'].toString()),
          closeTo(21.0, 0.0001),
        );

        await expectBridgeFailure(
          () => exec(
            'INSERT INTO account_events (id, account_id, account_code_ref, value) VALUES (99, 1, \$1, 1)',
            params: const <Object?>['ADA-001'],
          ),
        );

        await exec('DELETE FROM customer_accounts WHERE id = 2');
        final remainingChildren = await queryAllRows(
          'SELECT id FROM account_events ORDER BY id',
        );
        expect(
          remainingChildren.map((row) => row['id']),
          orderedEquals(<Object?>[1]),
        );
      },
    );

    test(
      'imports nested JSON relations as foreign-keyed tables with FK indexes',
      skip: skipReason,
      () async {
        final previewService = ImportPreviewService();
        final sourcePath = resolveJsonFixturePath('nested_orders.json');
        final targetPath = p.join(tempDir.path, 'nested-orders.ddb');
        final options = defaultGenericImportOptionsFor(ImportFormatKey.json);

        final inspection = await previewService.inspect(
          sourcePath: sourcePath,
          format: ImportFormatRegistry.instance.forKey(ImportFormatKey.json),
          options: options,
        );
        final summary = await runGenericImport(
          GenericImportRequest(
            jobId: 'nested-json-import',
            sourcePath: sourcePath,
            targetPath: targetPath,
            importIntoExistingTarget: false,
            replaceExistingTarget: true,
            formatKey: ImportFormatKey.json,
            options: options,
            tables: inspection.tables,
          ),
        );

        expect(
          summary.importedTables,
          orderedEquals(<String>[
            'nested_orders',
            'nested_orders_orders',
            'nested_orders_orders_items',
          ]),
        );

        await bridge.openDatabase(targetPath);
        final schema = await bridge.loadSchema();
        final orderRows = await queryAllRows('''
SELECT o.order_id, i.sku, i.qty
FROM nested_orders_orders AS o
JOIN nested_orders_orders_items AS i
  ON i.parent_id = o.import_id
ORDER BY o.order_id, i.sku
''');

        final orders = schema.objectNamed('nested_orders_orders');
        final items = schema.objectNamed('nested_orders_orders_items');
        expect(orders, isNotNull);
        expect(items, isNotNull);
        expect(
          orders!.columns
              .firstWhere((column) => column.name == 'import_id')
              .primaryKey,
          isTrue,
        );
        expect(
          orders.columns
              .firstWhere((column) => column.name == 'parent_id')
              .refTable,
          'nested_orders',
        );
        expect(
          orders.columns
              .firstWhere((column) => column.name == 'parent_id')
              .refColumn,
          'import_id',
        );
        expect(
          items!.columns
              .firstWhere((column) => column.name == 'import_id')
              .primaryKey,
          isTrue,
        );
        expect(
          items.columns
              .firstWhere((column) => column.name == 'parent_id')
              .refTable,
          'nested_orders_orders',
        );
        expect(
          items.columns
              .firstWhere((column) => column.name == 'parent_id')
              .refColumn,
          'import_id',
        );
        expect(
          schema.indexes.any(
            (index) =>
                index.table == 'nested_orders_orders' &&
                index.columns.length == 1 &&
                index.columns.single == 'parent_id',
          ),
          isTrue,
        );
        expect(
          schema.indexes.any(
            (index) =>
                index.table == 'nested_orders_orders_items' &&
                index.columns.length == 1 &&
                index.columns.single == 'parent_id',
          ),
          isTrue,
        );
        expect(orderRows, hasLength(3));
        expect(orderRows.first['order_id'], 5001);
        expect(orderRows.first['sku'], 'DOC-9000');
        expect(orderRows.last['order_id'], 5002);
        expect(orderRows.last['sku'], 'KEY-7777');
      },
    );

    test(
      'inspects Excel workbooks and imports selected sheets',
      skip: skipReason,
      () async {
        final sourcePath = createExcelSource('phase5-source.xlsx');
        final targetPath = p.join(tempDir.path, 'phase5-import.ddb');

        final inspection = await bridge.inspectExcelSource(
          sourcePath: sourcePath,
          headerRow: true,
        );
        final noHeaderInspection = await bridge.inspectExcelSource(
          sourcePath: sourcePath,
          headerRow: false,
        );
        expect(
          inspection.sheets.map((sheet) => sheet.sourceName),
          containsAll(<String>['people', 'metrics']),
        );
        expect(
          noHeaderInspection.sheets.first.columns.first.sourceName,
          'column_1',
        );

        final people = inspection.sheets.firstWhere(
          (sheet) => sheet.sourceName == 'people',
        );
        expect(
          people.columns.map((column) => column.targetType),
          orderedEquals(<String>['INTEGER', 'TEXT', 'BOOLEAN', 'TIMESTAMP']),
        );
        expect(people.previewRows.first['name'], 'Ada');

        final metrics = inspection.sheets.firstWhere(
          (sheet) => sheet.sourceName == 'metrics',
        );
        final request = ExcelImportRequest(
          jobId: 'excel-smoke',
          sourcePath: sourcePath,
          targetPath: targetPath,
          importIntoExistingTarget: false,
          replaceExistingTarget: true,
          headerRow: true,
          sheets: <ExcelImportSheetDraft>[
            people.copyWith(targetName: 'imported_people'),
            metrics.copyWith(
              selected: true,
              targetName: 'metrics_import',
              columns: <ExcelImportColumnDraft>[
                for (final column in metrics.columns)
                  if (column.sourceName == 'calculated')
                    column.copyWith(
                      targetName: 'formula_text',
                      targetType: 'TEXT',
                    )
                  else
                    column,
              ],
            ),
          ],
        );

        final updates = await bridge.importExcel(request: request).toList();
        final terminal = updates.last;

        expect(terminal.kind, ExcelImportUpdateKind.completed);
        expect(
          terminal.summary?.importedTables,
          containsAll(<String>['imported_people', 'metrics_import']),
        );
        expect(terminal.summary?.warnings, isNotEmpty);

        await bridge.openDatabase(targetPath);
        final peopleRows = await queryAllRows(
          'SELECT id, name, active FROM imported_people ORDER BY id',
        );
        final metricRows = await queryAllRows(
          'SELECT quarter, formula_text FROM metrics_import ORDER BY quarter',
        );

        expect(peopleRows.first['name'], 'Ada');
        expect(peopleRows.first['active'], true);
        expect(metricRows.first['formula_text'], '=SUM(B2)');
      },
    );

    test(
      'imports aggregate-only Excel summary sheets as views',
      skip: skipReason,
      () async {
        final fixturePackPath = resolveExcelFixturePackPath();
        final sourcePath = p.join(
          fixturePackPath,
          'cross_sheet_calculations.xlsx',
        );
        final targetPath = p.join(tempDir.path, 'cross-sheet-view.ddb');

        final inspection = await bridge.inspectExcelSource(
          sourcePath: sourcePath,
          headerRow: true,
        );
        final request = ExcelImportRequest(
          jobId: 'fixture-cross-sheet-view',
          sourcePath: sourcePath,
          targetPath: targetPath,
          importIntoExistingTarget: false,
          replaceExistingTarget: true,
          headerRow: true,
          sheets: inspection.sheets,
        );

        final updates = await bridge.importExcel(request: request).toList();
        final terminal = updates.last;

        expect(terminal.kind, ExcelImportUpdateKind.completed);
        expect(
          terminal.summary?.importedViews,
          contains('Dashboard'),
          reason: (terminal.summary?.warnings ?? const <String>[]).join('\n'),
        );

        await bridge.openDatabase(targetPath);
        final schema = await bridge.loadSchema();
        expect(
          schema.views.any((item) => item.name.toLowerCase() == 'dashboard'),
          isTrue,
        );

        final dashboardRows = await queryAllRows(
          'SELECT "Region", "OrderCount", "Revenue" '
          'FROM "Dashboard" ORDER BY "Region"',
        );
        final byRegion = <String, Map<String, Object?>>{
          for (final row in dashboardRows) row['Region']! as String: row,
        };

        expect(
          byRegion.keys,
          orderedEquals(<String>['East', 'North', 'South', 'West']),
        );
        expect(byRegion['North']?['OrderCount'], 28);
        expect(
          (byRegion['North']?['Revenue'] as num).toDouble(),
          closeTo(35378.06, 0.01),
        );
        expect(byRegion['South']?['OrderCount'], 24);
        expect(
          (byRegion['South']?['Revenue'] as num).toDouble(),
          closeTo(32640.03, 0.01),
        );
        expect(byRegion['East']?['OrderCount'], 15);
        expect(
          (byRegion['East']?['Revenue'] as num).toDouble(),
          closeTo(17176.03, 0.01),
        );
        expect(byRegion['West']?['OrderCount'], 13);
        expect(
          (byRegion['West']?['Revenue'] as num).toDouble(),
          closeTo(18386.97, 0.01),
        );
      },
    );

    test(
      'imports every workbook from the checked-in Excel fixture pack',
      skip: skipReason,
      timeout: const Timeout(Duration(minutes: 2)),
      () async {
        final fixturePackPath = resolveExcelFixturePackPath();
        final workbookFiles =
            Directory(fixturePackPath)
                .listSync()
                .whereType<File>()
                .where((file) {
                  final extension = p.extension(file.path).toLowerCase();
                  return extension == '.xls' || extension == '.xlsx';
                })
                .toList(growable: false)
              ..sort((left, right) => left.path.compareTo(right.path));

        expect(workbookFiles, isNotEmpty);

        for (final workbookFile in workbookFiles) {
          final inspection = await bridge.inspectExcelSource(
            sourcePath: workbookFile.path,
            headerRow: true,
          );
          final request = ExcelImportRequest(
            jobId: 'fixture-${p.basenameWithoutExtension(workbookFile.path)}',
            sourcePath: workbookFile.path,
            targetPath: p.join(
              tempDir.path,
              '${p.basenameWithoutExtension(workbookFile.path)}.ddb',
            ),
            importIntoExistingTarget: false,
            replaceExistingTarget: true,
            headerRow: true,
            sheets: inspection.sheets,
          );

          expect(
            request.selectedSheets,
            isNotEmpty,
            reason:
                'Expected at least one selected sheet for ${p.basename(workbookFile.path)}',
          );

          final updates = await bridge.importExcel(request: request).toList();
          final terminal = updates.last;

          expect(
            terminal.kind,
            ExcelImportUpdateKind.completed,
            reason: 'Import failed for ${p.basename(workbookFile.path)}',
          );
          expect(
            File(request.targetPath).existsSync(),
            isTrue,
            reason:
                'Expected DecentDB file for ${p.basename(workbookFile.path)}',
          );

          await bridge.openDatabase(request.targetPath);
          final schema = await bridge.loadSchema();
          final importedTables =
              terminal.summary?.importedTables ?? const <String>[];
          final importedViews =
              terminal.summary?.importedViews ?? const <String>[];
          final schemaTableNames = schema.tables
              .map((table) => table.name.toLowerCase())
              .toList(growable: false);
          final schemaViewNames = schema.views
              .map((view) => view.name.toLowerCase())
              .toList(growable: false);

          expect(
            importedTables,
            isNotEmpty,
            reason:
                'Expected imported tables for ${p.basename(workbookFile.path)}',
          );
          expect(
            schemaTableNames,
            containsAll(
              importedTables.map((tableName) => tableName.toLowerCase()),
            ),
            reason:
                'Schema missing imported tables for ${p.basename(workbookFile.path)}',
          );
          expect(
            schemaViewNames,
            containsAll(
              importedViews.map((viewName) => viewName.toLowerCase()),
            ),
            reason:
                'Schema missing imported views for ${p.basename(workbookFile.path)}',
          );

          if (p.extension(workbookFile.path).toLowerCase() == '.xls') {
            expect(
              <String>[
                ...inspection.warnings,
                ...(terminal.summary?.warnings ?? const <String>[]),
              ].join('\n'),
              contains('converted to temporary `.xlsx`'),
              reason:
                  'Expected conversion warning for ${p.basename(workbookFile.path)}',
            );
          }
        }
      },
    );

    test(
      'inspects SQL dumps and imports selected parsed tables',
      skip: skipReason,
      () async {
        final sourcePath = createSqlDumpSource('phase6-source.sql');
        final targetPath = p.join(tempDir.path, 'phase6-import.ddb');

        final inspection = await bridge.inspectSqlDumpSource(
          sourcePath: sourcePath,
          encoding: 'auto',
        );
        expect(inspection.resolvedEncoding, 'latin1');
        expect(
          inspection.tables.map((table) => table.sourceName),
          orderedEquals(<String>['people', 'metrics']),
        );
        expect(inspection.skippedStatementCount, 3);
        expect(
          inspection.tables
              .firstWhere((table) => table.sourceName == 'people')
              .columns
              .firstWhere((column) => column.sourceName == 'active')
              .targetType,
          'BOOLEAN',
        );
        expect(
          inspection.tables
              .firstWhere((table) => table.sourceName == 'metrics')
              .columns
              .firstWhere((column) => column.sourceName == 'revenue')
              .targetType,
          'DECIMAL(10,2)',
        );
        expect(
          inspection.tables
              .firstWhere((table) => table.sourceName == 'people')
              .previewRows
              .first['name'],
          'José',
        );

        final request = SqlDumpImportRequest(
          jobId: 'sql-dump-smoke',
          sourcePath: sourcePath,
          targetPath: targetPath,
          importIntoExistingTarget: false,
          replaceExistingTarget: true,
          encoding: 'auto',
          tables: inspection.tables.map((table) {
            if (table.sourceName == 'people') {
              return table.copyWith(
                targetName: 'imported_people',
                columns: <SqlDumpImportColumnDraft>[
                  for (final column in table.columns)
                    if (column.sourceName == 'name')
                      column.copyWith(targetName: 'display_name')
                    else
                      column,
                ],
              );
            }
            return table.copyWith(targetName: 'imported_metrics');
          }).toList(),
        );

        final updates = await bridge.importSqlDump(request: request).toList();
        final terminal = updates.last;

        expect(terminal.kind, SqlDumpImportUpdateKind.completed);
        expect(
          terminal.summary?.importedTables,
          orderedEquals(<String>['imported_people', 'imported_metrics']),
        );
        expect(terminal.summary?.skippedStatementCount, 3);

        await bridge.openDatabase(targetPath);
        final peopleRows = await queryAllRows(
          'SELECT id, display_name, active FROM imported_people ORDER BY id',
        );
        final metricRows = await queryAllRows(
          'SELECT quarter, revenue FROM imported_metrics ORDER BY quarter',
        );

        expect(peopleRows, hasLength(2));
        expect(peopleRows.first['display_name'], 'José');
        expect(peopleRows.first['active'], true);
        expect(peopleRows.last['active'], false);
        expect(metricRows, hasLength(2));
        expect(metricRows.first['quarter'], 'Q1');
      },
    );

    test(
      'imports a v2.5.x native-type SQL dump fixture and runs open/query/export smoke checks',
      skip: skipReason,
      () async {
        final sourcePath = resolveSqlFixturePath(
          'decentdb-v2_5_native_fixture.sql',
        );

        final inspection = await bridge.inspectSqlDumpSource(
          sourcePath: sourcePath,
          encoding: 'utf8',
        );
        expect(
          inspection.tables.map((table) => table.sourceName),
          orderedEquals(<String>['v25_native_features']),
        );
        final table = inspection.tables.first;
        final expectedInferredTypes = <String, String>{
          'status_enum': 'TEXT',
          'temporal_timestamptz': 'TIMESTAMP',
          'temporal_date': 'TIMESTAMP',
          'temporal_time': 'TEXT',
          'interval_span': 'TEXT',
          'ip_address': 'TEXT',
          'ip_network': 'TEXT',
          'mac_address': 'TEXT',
          'geometry_hex': 'TEXT',
          'branch_token': 'UUID',
          'branch_name': 'TEXT',
          'revenue': 'DECIMAL(10,2)',
        };
        for (final entry in expectedInferredTypes.entries) {
          final column = table.columns.firstWhere(
            (column) => column.sourceName == entry.key,
            orElse: () =>
                throw StateError('Missing expected column ${entry.key}'),
          );
          expect(column.targetType, entry.value);
        }

        final request = SqlDumpImportRequest(
          jobId: 'v25-native-smoke',
          sourcePath: sourcePath,
          targetPath: p.join(tempDir.path, 'phase6-native.ddb'),
          importIntoExistingTarget: false,
          replaceExistingTarget: true,
          encoding: 'utf8',
          tables: [
            table.copyWith(
              targetName: 'imported_v25_native_features',
              selected: true,
            ),
          ],
        );

        final updates = await bridge.importSqlDump(request: request).toList();
        final terminal = updates.last;
        expect(terminal.kind, SqlDumpImportUpdateKind.completed);
        expect(
          terminal.summary?.importedTables,
          orderedEquals(<String>['imported_v25_native_features']),
        );

        await bridge.openDatabase(request.targetPath);
        final rows = await queryAllRows(
          'SELECT '
          'status_enum, temporal_timestamptz, temporal_date, temporal_time, interval_span, '
          'ip_address, ip_network, mac_address, geometry_hex, '
          'branch_token, branch_name, revenue '
          'FROM imported_v25_native_features '
          'ORDER BY id',
        );

        expect(rows, hasLength(1));
        final row = rows.single;
        expect(row['status_enum'], 'published');
        expect(row['temporal_timestamptz'], isA<DateTime>());
        expect(
          (row['temporal_timestamptz'] as DateTime).toUtc().toIso8601String(),
          '2026-05-19T12:34:56.000Z',
        );
        expect(row['temporal_date'], isA<DateTime>());
        final temporalDate = row['temporal_date']! as DateTime;
        expect(temporalDate.toLocal().year, 2026);
        expect(temporalDate.toLocal().month, 5);
        expect(temporalDate.toLocal().day, 1);
        expect(row['temporal_time'], '09:30:00');
        expect(row['interval_span'], '1 day');
        expect(row['ip_address'], '192.168.1.15');
        expect(row['ip_network'], '10.0.0.0/24');
        expect(row['mac_address'], '08:00:27:13:69:77');
        expect(
          row['geometry_hex'],
          anyOf(isA<String>(), isA<Map<Object?, Object?>>()),
        );
        expect(row['branch_name'], 'release');
        expect(row['branch_token'], isNotNull);
        final branchToken = row['branch_token'];
        expect(
          branchToken,
          anyOf(isA<String>(), isA<Uint8List>(), isA<Map<Object?, Object?>>()),
        );
        if (branchToken is Uint8List) {
          expect(
            formatTypedCellValue(branchToken, typeName: 'UUID'),
            isNotEmpty,
          );
        }

        final exportPath = p.join(tempDir.path, 'v25-native-export.csv');
        final export = await bridge.exportCsv(
          sql:
              'SELECT status_enum, temporal_timestamptz, ip_address, revenue '
              'FROM imported_v25_native_features',
          params: const <Object?>[],
          pageSize: 64,
          path: exportPath,
          delimiter: ',',
          includeHeaders: true,
        );

        expect(export.rowCount, 1);
        expect(
          await File(exportPath).readAsString(),
          contains('status_enum,temporal_timestamptz,ip_address,revenue'),
        );

        final jsonPath = p.join(tempDir.path, 'v25-native-export.json');
        final jsonExport = await bridge.exportJson(
          sql:
              'SELECT branch_token, status_enum, ip_address, revenue '
              'FROM imported_v25_native_features',
          params: const <Object?>[],
          pageSize: 64,
          path: jsonPath,
          format: 'json',
          pretty: false,
          includeMetadata: true,
        );
        final jsonPayload = jsonDecode(
          await File(jsonPath).readAsString(),
        ) as Map<String, Object?>;
        final jsonRows = jsonPayload['rows']! as List<Object?>;
        final jsonRow = jsonRows.single! as Map<String, Object?>;

        expect(jsonExport.rowCount, 1);
        final jsonBranchToken = jsonRow['branch_token'];
        expect(
          jsonBranchToken,
          anyOf(isA<String>(), isA<Map<Object?, Object?>>()),
        );
        expect(jsonRow['status_enum'], isA<String>());
        expect(jsonRow['ip_address'], '192.168.1.15');
      },
    );
  });
}
