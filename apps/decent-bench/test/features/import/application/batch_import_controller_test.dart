import 'dart:io';

import 'package:decent_bench/features/import/application/batch_import_controller.dart';
import 'package:decent_bench/features/import/domain/batch_import_models.dart';
import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const ImportFormatDefinition _csvFormat = ImportFormatDefinition(
  key: ImportFormatKey.csv,
  label: 'CSV',
  family: ImportFamily.delimitedText,
  supportState: ImportSupportState.complete,
  extensions: <String>['csv'],
  implementationKind: ImportImplementationKind.genericWizard,
  description: 'Comma-separated values.',
);

const ImportFormatDefinition _excelFormat = ImportFormatDefinition(
  key: ImportFormatKey.xlsx,
  label: 'Excel',
  family: ImportFamily.spreadsheet,
  supportState: ImportSupportState.complete,
  extensions: <String>['xlsx'],
  implementationKind: ImportImplementationKind.legacyWizard,
  description: 'Excel workbook.',
);

class _FakeDetector implements ImportDetectionServiceLike {
  _FakeDetector({Map<String, ImportFormatDefinition?>? overrides})
    : _overrides = overrides ?? const <String, ImportFormatDefinition?>{};

  final Map<String, ImportFormatDefinition?> _overrides;

  @override
  Future<ImportFormatDefinition?> detect(String sourcePath) async {
    if (_overrides.containsKey(sourcePath)) {
      return _overrides[sourcePath];
    }
    return _csvFormat;
  }
}

class _FakeExecutor implements BatchImportExecutor {
  _FakeExecutor({this.failingPaths = const <String>{}});

  final Set<String> failingPaths;
  final List<BatchImportFileRequest> requests = <BatchImportFileRequest>[];
  final List<String> cancelledJobIds = <String>[];
  bool cancelOnFirstProgress = false;

  @override
  bool supports(ImportFormatDefinition format) =>
      format.implementationKind == ImportImplementationKind.genericWizard;

  @override
  Stream<BatchImportFileProgress> run(BatchImportFileRequest request) async* {
    requests.add(request);
    for (var tick = 1; tick <= 2; tick++) {
      if (cancelOnFirstProgress) {
        yield BatchImportFileProgress(
          itemId: request.itemId,
          rowsCopied: 0,
          tables: const <String>['partial'],
        );
        return;
      }
      yield BatchImportFileProgress(
        itemId: request.itemId,
        rowsCopied: tick * 10,
        tables: const <String>['people'],
      );
    }
    if (failingPaths.contains(request.sourcePath)) {
      throw StateError('The source could not be parsed.');
    }
  }

  @override
  Future<void> cancel(String jobId) async {
    cancelledJobIds.add(jobId);
  }
}

void main() {
  test('runs items sequentially and isolates failures', () async {
    final executor = _FakeExecutor(failingPaths: <String>{'/tmp/bad.csv'});
    final controller = BatchImportController(
      executor: executor,
      sourcePaths: const <String>[
        '/tmp/one.csv',
        '/tmp/bad.csv',
        '/tmp/three.csv',
      ],
      targetPath: '/tmp/workspace.ddb',
      detectionService: _FakeDetector(),
    );
    final changes = <BatchImportItem>[];

    final summary = await controller.run(onChanged: changes.add);

    expect(summary.total, 3);
    expect(summary.succeeded, 2);
    expect(summary.failed, 1);
    expect(executor.requests.map((request) => request.sourcePath), <String>[
      '/tmp/one.csv',
      '/tmp/bad.csv',
      '/tmp/three.csv',
    ]);
    expect(
      executor.requests.every(
        (request) => request.targetPath == '/tmp/workspace.ddb',
      ),
      isTrue,
    );
    final failed = summary.items.singleWhere(
      (item) => item.status == BatchImportItemStatus.failed,
    );
    expect(failed.message, 'The source could not be parsed.');
    expect(
      summary.items.last.rowsCopied,
      20,
      reason: 'Later items still run after a failure.',
    );
    expect(changes, isNotEmpty);
  });

  test(
    'marks legacy formats as needing the wizard without importing',
    () async {
      final executor = _FakeExecutor();
      final controller = BatchImportController(
        executor: executor,
        sourcePaths: const <String>['/tmp/book.xlsx', '/tmp/one.csv'],
        targetPath: '/tmp/workspace.ddb',
        detectionService: _FakeDetector(
          overrides: <String, ImportFormatDefinition?>{
            '/tmp/book.xlsx': _excelFormat,
          },
        ),
      );

      final summary = await controller.run();

      expect(summary.needsWizard, 1);
      expect(summary.succeeded, 1);
      expect(executor.requests, hasLength(1));
      expect(summary.items.first.message, contains('needs the import wizard'));
    },
  );

  test(
    'marks unreadable sources as failed without aborting the batch',
    () async {
      final executor = _FakeExecutor();
      final controller = BatchImportController(
        executor: executor,
        sourcePaths: const <String>['/tmp/missing.csv', '/tmp/one.csv'],
        targetPath: '/tmp/workspace.ddb',
        detectionService: _FakeDetector(
          overrides: <String, ImportFormatDefinition?>{
            '/tmp/missing.csv': null,
          },
        ),
      );

      final summary = await controller.run();

      expect(summary.failed, 1);
      expect(summary.succeeded, 1);
      expect(
        summary.items.first.message,
        contains('does not exist or is not readable'),
      );
    },
  );

  test('cancel stops the active item and the remaining queue', () async {
    final executor = _FakeExecutor()..cancelOnFirstProgress = true;
    final controller = BatchImportController(
      executor: executor,
      sourcePaths: const <String>['/tmp/one.csv', '/tmp/two.csv'],
      targetPath: '/tmp/workspace.ddb',
      detectionService: _FakeDetector(),
    );

    var cancelIssued = false;
    final summary = await controller.run(
      onChanged: (item) {
        if (!cancelIssued && item.status == BatchImportItemStatus.running) {
          cancelIssued = true;
          controller.cancel();
        }
      },
    );

    expect(cancelIssued, isTrue);
    expect(summary.cancelled, 2);
    expect(executor.cancelledJobIds, isNotEmpty);
    expect(executor.requests, hasLength(1));
  });

  test('expands directories into an ordered file list', () async {
    final root = await Directory.systemTemp.createTemp('batch-expand-');
    addTearDown(() async {
      if (await root.exists()) {
        await root.delete(recursive: true);
      }
    });
    await File(p.join(root.path, 'a.csv')).writeAsString('id\n1\n');
    final nested = Directory(p.join(root.path, 'nested'));
    await nested.create();
    await File(p.join(nested.path, 'b.csv')).writeAsString('id\n2\n');

    final expanded = await expandBatchImportPaths(<String>[
      root.path,
      p.join(root.path, 'a.csv'),
      p.join(root.path, 'missing.csv'),
    ]);

    expect(expanded, hasLength(3));
    expect(expanded[0], p.join(root.path, 'a.csv'));
    expect(expanded[1], p.join(nested.path, 'b.csv'));
    expect(expanded[2], p.join(root.path, 'missing.csv'));
  });

  test('reports direct-open formats as failures with an explanation', () async {
    const ddbFormat = ImportFormatDefinition(
      key: ImportFormatKey.decentDb,
      label: 'DecentDB',
      family: ImportFamily.database,
      supportState: ImportSupportState.complete,
      extensions: <String>['ddb'],
      implementationKind: ImportImplementationKind.directOpen,
      description: 'DecentDB database.',
    );
    final executor = _FakeExecutor();
    final controller = BatchImportController(
      executor: executor,
      sourcePaths: const <String>['/tmp/workspace.ddb'],
      targetPath: '/tmp/other.ddb',
      detectionService: _FakeDetector(
        overrides: <String, ImportFormatDefinition?>{
          '/tmp/workspace.ddb': ddbFormat,
        },
      ),
    );

    final summary = await controller.run();

    expect(summary.failed, 1);
    expect(
      summary.items.single.message,
      contains('opened directly, not imported'),
    );
    expect(executor.requests, isEmpty);
  });
}
