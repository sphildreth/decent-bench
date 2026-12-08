import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:decent_bench/features/import/domain/import_models.dart';
import 'package:decent_bench/features/import/infrastructure/import_detection_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  group('ImportDetectionService tar archive handling', () {
    late ImportDetectionService service;
    late Directory tempDir;

    setUp(() {
      service = ImportDetectionService();
      tempDir = Directory.systemTemp.createTempSync('decent-bench-tar-test-');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('detects .bz2 extension as bzip2Archive wrapper', () async {
      final result = await service.detect('/tmp/test.tar.bz2');

      expect(result.format.key, ImportFormatKey.bzip2Archive);
      expect(result.format.implementationKind, ImportImplementationKind.wrapper);
    });

    test('detects .gz extension as gzipArchive wrapper', () async {
      final result = await service.detect('/tmp/test.tar.gz');

      expect(result.format.key, ImportFormatKey.gzipArchive);
      expect(result.format.implementationKind, ImportImplementationKind.wrapper);
    });

    test('lists candidates from a .tar.bz2 archive', () async {
      final tarBz2Path = _writeTarBz2Archive(tempDir, const <String, String>{
        'mbdump/artists': '1\tRadiohead\tUK\n2\tBjörk\tIceland\n',
      });
      final result = await service.detect(tarBz2Path);

      expect(result.format.key, ImportFormatKey.bzip2Archive);
      expect(result.archiveCandidates, isNotEmpty);
      expect(
        result.archiveCandidates.any((c) => c.entryPath.contains('artists')),
        isTrue,
      );
    });

    test('lists candidates from a .tar.gz archive', () async {
      final tarGzPath = _writeTarGzArchive(tempDir, const <String, String>{
        'customers.csv': 'id,name\n1,Alice\n',
      });
      final result = await service.detect(tarGzPath);

      expect(result.format.key, ImportFormatKey.gzipArchive);
      expect(
        result.archiveCandidates.any((c) => c.entryPath.contains('customers')),
        isTrue,
      );
    });

    test('extensionless tar entries default to TSV format', () async {
      final tarBz2Path = _writeTarBz2Archive(tempDir, const <String, String>{
        'mbdump/artists': '1\tRadiohead\tUK\n',
      });
      final result = await service.detect(tarBz2Path);

      final artistsCandidate = result.archiveCandidates.firstWhere(
        (c) => c.entryPath.contains('artists') && !c.entryPath.contains('.'),
        orElse: () => throw StateError('No extensionless artists entry found'),
      );

      expect(artistsCandidate.innerFormatKey, ImportFormatKey.tsv);
      expect(artistsCandidate.supportState, ImportSupportState.complete);
    });

    test('tar entries with recognized extensions map correctly', () async {
      final tarBz2Path = _writeTarBz2Archive(tempDir, const <String, String>{
        'data.csv': 'id,value\n1,test\n',
        'records.json': '[{"id": 1}]',
      });
      final result = await service.detect(tarBz2Path);

      final csvCandidate = result.archiveCandidates.firstWhere(
        (c) => c.entryPath.endsWith('.csv'),
        orElse: () => throw StateError('No .csv entry found'),
      );
      expect(csvCandidate.innerFormatKey, ImportFormatKey.csv);
    });

    test('extracts a single regular entry from a tar.bz2 archive', () async {
      final tarBz2Path = _writeTarBz2Archive(tempDir, const <String, String>{
        'mbdump/artists': '1\tRadiohead\tUK\n',
      });
      final result = await service.detect(tarBz2Path);
      final candidate = result.archiveCandidates.firstWhere(
        (c) => c.entryPath.contains('artists'),
      );

      final extractedPath = await service.extractArchiveCandidate(
        archivePath: tarBz2Path,
        wrapperKey: ImportFormatKey.bzip2Archive,
        candidate: candidate,
      );
      addTearDown(() => _deleteParentDir(extractedPath));

      expect(File(extractedPath).readAsStringSync(), contains('Radiohead'));
    });

    test('extracts a single regular entry from a tar.gz archive', () async {
      final tarGzPath = _writeTarGzArchive(tempDir, const <String, String>{
        'customers.csv': 'id,name\n1,Alice\n',
      });
      final result = await service.detect(tarGzPath);
      final candidate = result.archiveCandidates.firstWhere(
        (c) => c.entryPath.contains('customers'),
      );

      final extractedPath = await service.extractArchiveCandidate(
        archivePath: tarGzPath,
        wrapperKey: ImportFormatKey.gzipArchive,
        candidate: candidate,
      );
      addTearDown(() => _deleteParentDir(extractedPath));

      expect(File(extractedPath).readAsStringSync(), contains('Alice'));
    });

    test('single .bz2 file (non-tar) detects inner format by name', () async {
      final result = await service.detect('/tmp/data.csv.bz2');

      expect(result.format.key, ImportFormatKey.bzip2Archive);
      expect(result.archiveCandidates, hasLength(1));
      expect(result.archiveCandidates.first.innerFormatKey, ImportFormatKey.csv);
    });

    test('malformed archive reports a warning without throwing', () async {
      final fakePath = p.join(tempDir.path, 'test.tar.bz2');
      File(fakePath).writeAsStringSync('not a real archive');

      final result = await service.detect(fakePath);

      expect(result.format.key, ImportFormatKey.bzip2Archive);
      expect(
        result.warnings.any((w) => w.contains('Failed to read tar')),
        isTrue,
      );
    });
  });

  group('ImportDetectionService archive security', () {
    late ImportDetectionService service;
    late Directory tempDir;

    setUp(() {
      service = ImportDetectionService();
      tempDir = Directory.systemTemp.createTempSync('decent-bench-tar-sec-');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test(
      'option-like member names are never offered as candidates '
      '(argument-injection regression)',
      () async {
        final marker = p.join(tempDir.path, 'PWNED');
        final archivePath = _writeTarGzArchive(tempDir, <String, String>{
          '--to-command=touch $marker': 'payload',
          'safe.csv': 'id,name\n1,Alice\n',
        });

        final result = await service.detect(archivePath);

        expect(
          result.archiveCandidates.map((c) => c.entryPath),
          contains('safe.csv'),
        );
        expect(
          result.archiveCandidates.any(
            (c) => c.entryPath.startsWith('--to-command'),
          ),
          isFalse,
        );
        expect(
          result.warnings.any((w) => w.contains('unsafe archive entry')),
          isTrue,
        );
        expect(File(marker).existsSync(), isFalse);
      },
    );

    test('option-like member names are refused during extraction', () async {
      final marker = p.join(tempDir.path, 'PWNED');
      final archivePath = _writeTarGzArchive(tempDir, <String, String>{
        '--to-command=touch $marker': 'payload',
      });

      await expectLater(
        service.extractArchiveCandidate(
          archivePath: archivePath,
          wrapperKey: ImportFormatKey.gzipArchive,
          candidate: const ImportArchiveCandidate(
            entryPath: '--to-command=touch /tmp/pwned',
            displayName: 'evil',
            innerFormatKey: ImportFormatKey.tsv,
            innerFormatLabel: 'TSV',
            supportState: ImportSupportState.complete,
          ),
        ),
        throwsA(isA<StateError>()),
      );
      expect(File(marker).existsSync(), isFalse);
    });

    test('symlink members are skipped and never extracted', () async {
      final archivePath = _writeSymlinkTarGzArchive(
        tempDir,
        linkName: 'sym.csv',
        target: '/etc/passwd',
      );

      final result = await service.detect(archivePath);
      expect(result.archiveCandidates, isEmpty);
      expect(
        result.warnings.any((w) => w.contains('tar link entry')),
        isTrue,
      );

      await expectLater(
        service.extractArchiveCandidate(
          archivePath: archivePath,
          wrapperKey: ImportFormatKey.gzipArchive,
          candidate: const ImportArchiveCandidate(
            entryPath: 'sym.csv',
            displayName: 'sym.csv',
            innerFormatKey: ImportFormatKey.csv,
            innerFormatLabel: 'CSV',
            supportState: ImportSupportState.complete,
          ),
        ),
        throwsA(isA<StateError>()),
      );
    });

    test('path-traversal member names are rejected', () async {
      final archivePath = _writeTarGzArchive(tempDir, const <String, String>{
        '../escape.csv': 'id\n1\n',
      });

      await expectLater(
        service.extractArchiveCandidate(
          archivePath: archivePath,
          wrapperKey: ImportFormatKey.gzipArchive,
          candidate: const ImportArchiveCandidate(
            entryPath: '../escape.csv',
            displayName: 'escape',
            innerFormatKey: ImportFormatKey.csv,
            innerFormatLabel: 'CSV',
            supportState: ImportSupportState.complete,
          ),
        ),
        throwsA(isA<StateError>()),
      );
    });
  });
}

void _deleteParentDir(String path) {
  final dir = Directory(p.dirname(path));
  if (dir.existsSync()) {
    dir.deleteSync(recursive: true);
  }
}

Archive _archiveWithFiles(Map<String, String> files) {
  final archive = Archive();
  files.forEach((name, contents) {
    final bytes = Uint8List.fromList(utf8.encode(contents));
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return archive;
}

(String, Uint8List) _encodeTar(Map<String, String> files) {
  final tarBytes = Uint8List.fromList(
    TarEncoder().encode(_archiveWithFiles(files)),
  );
  return ('tar', tarBytes);
}

String _writeTarGzArchive(Directory tempDir, Map<String, String> files) {
  final (_, tarBytes) = _encodeTar(files);
  final gz = Uint8List.fromList(GZipEncoder().encode(tarBytes)!);
  final path = _uniquePath(tempDir, 'archive.tar.gz');
  File(path).writeAsBytesSync(gz);
  return path;
}

String _writeTarBz2Archive(Directory tempDir, Map<String, String> files) {
  final (_, tarBytes) = _encodeTar(files);
  final bz2 = Uint8List.fromList(BZip2Encoder().encode(tarBytes));
  final path = _uniquePath(tempDir, 'archive.tar.bz2');
  File(path).writeAsBytesSync(bz2);
  return path;
}

String _writeSymlinkTarGzArchive(
  Directory tempDir, {
  required String linkName,
  required String target,
}) {
  final archive = Archive();
  final link = ArchiveFile(linkName, 0, Uint8List(0));
  link.isSymbolicLink = true;
  link.nameOfLinkedFile = target;
  archive.addFile(link);
  final tarBytes = Uint8List.fromList(TarEncoder().encode(archive));
  final gz = Uint8List.fromList(GZipEncoder().encode(tarBytes)!);
  final path = _uniquePath(tempDir, 'symlink.tar.gz');
  File(path).writeAsBytesSync(gz);
  return path;
}

int _counter = 0;

String _uniquePath(Directory dir, String name) {
  _counter += 1;
  return p.join(dir.path, '$_counter-$name');
}
