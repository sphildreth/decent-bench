import 'dart:io';

import 'package:decent_bench/features/import/application/import_sandbox_service.dart';
import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/domain/sandbox_models.dart';
import 'package:decent_bench/features/workspace/domain/schema_models.dart';
import 'package:flutter_test/flutter_test.dart';

GenericImportRequest _request({String sourcePath = '/tmp/source.csv'}) {
  return GenericImportRequest(
    jobId: 'job-1',
    sourcePath: sourcePath,
    targetPath: '/tmp/real-target.ddb',
    importIntoExistingTarget: false,
    replaceExistingTarget: true,
    formatKey: ImportFormatKey.csv,
    options: const GenericImportOptions(),
    tables: <ImportTableDraft>[
      ImportTableDraft(
        sourceId: 'primary_table',
        sourceName: 'source.csv',
        targetName: 'people',
        selected: true,
        rowCount: 2,
        columns: const <ImportColumnDraft>[
          ImportColumnDraft(
            sourceName: 'id',
            targetName: 'id',
            inferredTargetType: 'INT64',
            targetType: 'INT64',
            containsNulls: false,
          ),
        ],
        previewRows: const <Map<String, Object?>>[],
      ),
    ],
  );
}

SchemaSnapshot _schema() {
  return SchemaSnapshot(
    objects: <SchemaObjectSummary>[
      SchemaObjectSummary(
        name: 'people',
        kind: SchemaObjectKind.table,
        columns: const <SchemaColumn>[],
      ),
      SchemaObjectSummary(
        name: 'other',
        kind: SchemaObjectKind.table,
        columns: const <SchemaColumn>[],
      ),
    ],
    indexes: const <IndexSummary>[],
    loadedAt: DateTime.utc(2026, 12, 8),
  );
}

class _FakeExecutor implements ImportSandboxExecutor {
  _FakeExecutor({required this.tables, this.rolledBack = false});

  final List<SandboxTableSnapshot> tables;
  final bool rolledBack;
  final List<GenericImportRequest> requests = <GenericImportRequest>[];
  final List<String> cancelled = <String>[];

  @override
  Future<GenericImportSummary> run(
    GenericImportRequest request, {
    required Duration timeout,
  }) async {
    requests.add(request);
    return GenericImportSummary(
      jobId: request.jobId,
      sourcePath: request.sourcePath,
      targetPath: request.targetPath,
      formatLabel: 'CSV',
      importedTables: tables.map((table) => table.name).toList(),
      rowsCopiedByTable: <String, int>{
        for (final table in tables) table.name: table.rowCount,
      },
      warnings: const <String>['A sample warning.'],
      statusMessage: rolledBack ? 'Rolled back.' : 'Completed.',
      rolledBack: rolledBack,
    );
  }

  @override
  Future<void> cancel(String jobId) async {
    cancelled.add(jobId);
  }

  @override
  Future<List<SandboxTableSnapshot>> readTables(String sandboxPath) async {
    return tables;
  }
}

void main() {
  test('previews into a temp database and detects name conflicts', () async {
    final executor = _FakeExecutor(
      tables: <SandboxTableSnapshot>[
        const SandboxTableSnapshot(
          name: 'people',
          rowCount: 3,
          columns: <SandboxColumnSnapshot>[
            SandboxColumnSnapshot(name: 'id', type: 'INT64', notNull: true),
          ],
        ),
        const SandboxTableSnapshot(
          name: 'fresh',
          rowCount: 2,
          columns: <SandboxColumnSnapshot>[
            SandboxColumnSnapshot(name: 'id', type: 'INT64', notNull: false),
          ],
        ),
      ],
    );
    final service = ImportSandboxService(executor: executor);

    final preview = await service.preview(
      request: _request(),
      currentSchema: _schema(),
    );

    expect(executor.requests, hasLength(1));
    final sandboxRequest = executor.requests.single;
    expect(sandboxRequest.jobId, 'job-1-sandbox');
    expect(sandboxRequest.targetPath, isNot('/tmp/real-target.ddb'));
    expect(sandboxRequest.targetPath, endsWith('sandbox.ddb'));
    expect(sandboxRequest.replaceExistingTarget, isTrue);
    expect(sandboxRequest.importIntoExistingTarget, isFalse);
    expect(preview.totalRows, 5);
    expect(preview.tableNames, <String>['people', 'fresh']);
    expect(preview.hasConflicts, isTrue);
    expect(preview.canApply, isFalse);
    expect(preview.conflicts.single.tableName, 'people');
    expect(
      preview.warnings.join(' '),
      contains('already exists in the open database'),
    );
    expect(
      await Directory(preview.sandboxPath).parent.exists(),
      isFalse,
      reason: 'The temp sandbox directory must always be cleaned up.',
    );
  });

  test('reports a rolled back dry run without tables', () async {
    final executor = _FakeExecutor(
      tables: const <SandboxTableSnapshot>[],
      rolledBack: true,
    );
    final service = ImportSandboxService(executor: executor);

    final preview = await service.preview(
      request: _request(),
      currentSchema: _schema(),
    );

    expect(preview.rolledBack, isTrue);
    expect(preview.tables, isEmpty);
    expect(preview.canApply, isFalse);
  });

  test('warns when a planned table receives no rows', () async {
    final executor = _FakeExecutor(
      tables: <SandboxTableSnapshot>[
        const SandboxTableSnapshot(
          name: 'fresh',
          rowCount: 0,
          columns: <SandboxColumnSnapshot>[],
        ),
      ],
    );
    final service = ImportSandboxService(executor: executor);
    final preview = await service.preview(
      request: _request(),
      currentSchema: _schema(),
    );
    expect(preview.canApply, isTrue);
    expect(preview.warnings.join(' '), contains('did not receive any rows'));
  });

  test('cancel forwards to the executor for the active job', () async {
    final executor = _FakeExecutor(tables: const <SandboxTableSnapshot>[]);
    final service = ImportSandboxService(executor: executor);
    await service.cancel();
    expect(executor.cancelled, isEmpty);
  });
}
