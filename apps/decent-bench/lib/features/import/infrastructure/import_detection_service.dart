import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../domain/import_models.dart';
import 'fixed_width_import_support.dart';
import 'import_format_registry.dart';
import 'log_import_support.dart';
import 'spreadsheetml_import_support.dart';

const int _maxSingleXzCompressedBytes = 64 * 1024 * 1024;
const int _maxZipArchiveBytes = 256 * 1024 * 1024;

/// Compressed-size ceiling for archive wrappers (tar containers and the
/// single-file gzip/bzip2/xz paths).
const int _maxArchiveCompressedBytes = 512 * 1024 * 1024;

/// Decompressed-size ceiling for archive contents. Enforced while streaming
/// gzip output and after decoding bzip2/xz/tar payloads so a small compressed
/// file cannot expand without bound.
const int _maxArchiveDecompressedBytes = 1024 * 1024 * 1024;

/// Ceiling for a single extracted file written to the temp directory.
const int _maxExtractedEntryBytes = 512 * 1024 * 1024;

class ImportDetectionService {
  ImportDetectionService({ImportFormatRegistry? registry})
    : _registry = registry ?? ImportFormatRegistry.instance;

  final ImportFormatRegistry _registry;

  Future<ImportDetectionResult> detect(String sourcePath) async {
    final file = File(sourcePath);
    var format = _registry.detectByPath(sourcePath);
    final warnings = <String>[];
    final contentFormat = await _detectContentRoutedFormat(
      sourcePath: sourcePath,
      file: file,
      pathFormat: format,
    );
    if (contentFormat != null) {
      format = contentFormat;
    }
    if (format.key == ImportFormatKey.zipArchive) {
      final candidates = await _detectZipCandidates(sourcePath);
      if (candidates.isEmpty) {
        warnings.add(
          'The archive does not contain any recognized import sources yet.',
        );
      }
      return ImportDetectionResult(
        sourcePath: sourcePath,
        format: format,
        warnings: warnings,
        moduleId: _moduleIdFor(format),
        archiveCandidates: candidates,
      );
    }
    if (format.key == ImportFormatKey.gzipArchive) {
      final ext = p.extension(sourcePath).toLowerCase();
      final innerName = p.basenameWithoutExtension(sourcePath);
      if (ext == '.tgz' || _looksLikeTar(innerName)) {
        return _detectTarCandidates(
          sourcePath: sourcePath,
          format: format,
          wrapperKey: ImportFormatKey.gzipArchive,
        );
      }
      final candidate = await _detectGzipCandidate(sourcePath);
      return ImportDetectionResult(
        sourcePath: sourcePath,
        format: format,
        warnings: candidate == null
            ? <String>[
                'The GZip filename does not indicate a supported inner source.',
              ]
            : warnings,
        archiveCandidates: candidate == null
            ? const <ImportArchiveCandidate>[]
            : <ImportArchiveCandidate>[candidate],
        moduleId: _moduleIdFor(format),
      );
    }
    if (format.key == ImportFormatKey.bzip2Archive) {
      final ext = p.extension(sourcePath).toLowerCase();
      final innerName = p.basenameWithoutExtension(sourcePath);
      if (ext == '.tbz2' || _looksLikeTar(innerName)) {
        return _detectTarCandidates(
          sourcePath: sourcePath,
          format: format,
          wrapperKey: ImportFormatKey.bzip2Archive,
        );
      }
      final candidate = await _detectBzip2SingleFileCandidate(sourcePath);
      return ImportDetectionResult(
        sourcePath: sourcePath,
        format: format,
        warnings: candidate == null
            ? <String>[
                'The BZip2 filename does not indicate a supported inner '
                    'source.',
              ]
            : warnings,
        archiveCandidates: candidate == null
            ? const <ImportArchiveCandidate>[]
            : <ImportArchiveCandidate>[candidate],
        moduleId: _moduleIdFor(format),
      );
    }
    if (format.key == ImportFormatKey.xzArchive) {
      final ext = p.extension(sourcePath).toLowerCase();
      final innerName = p.basenameWithoutExtension(sourcePath);
      if (ext == '.txz' || _looksLikeTar(innerName)) {
        return _detectTarCandidates(
          sourcePath: sourcePath,
          format: format,
          wrapperKey: ImportFormatKey.xzArchive,
        );
      }
      final candidate = await _detectXzSingleFileCandidate(sourcePath);
      return ImportDetectionResult(
        sourcePath: sourcePath,
        format: format,
        warnings: candidate == null
            ? <String>[
                'The XZ filename does not indicate a supported inner source.',
              ]
            : warnings,
        archiveCandidates: candidate == null
            ? const <ImportArchiveCandidate>[]
            : <ImportArchiveCandidate>[candidate],
        moduleId: _moduleIdFor(format),
      );
    }
    if (format.key == ImportFormatKey.sqlite && file.existsSync()) {
      final header = await file
          .openRead(0, 16)
          .fold<List<int>>(
            <int>[],
            (bytes, chunk) => <int>[...bytes, ...chunk],
          );
      final signature = String.fromCharCodes(header);
      if (!signature.startsWith('SQLite format 3')) {
        warnings.add(
          'The file uses a SQLite-like extension, but the header does not '
          'match the SQLite signature.',
        );
      }
    }
    return ImportDetectionResult(
      sourcePath: sourcePath,
      format: format,
      warnings: warnings,
      moduleId: _moduleIdFor(format),
    );
  }

  Future<ImportFormatDefinition?> _detectContentRoutedFormat({
    required String sourcePath,
    required File file,
    required ImportFormatDefinition pathFormat,
  }) async {
    if (!file.existsSync()) {
      return null;
    }
    final extension = p.extension(sourcePath).toLowerCase();
    if (extension != '.xml' &&
        extension != '.log' &&
        extension != '.jsonl' &&
        extension != '.ndjson' &&
        extension != '.txt' &&
        extension != '.dat') {
      return null;
    }
    final sample = await _readTextSample(file);
    if (sample.trim().isEmpty) {
      return null;
    }
    if (extension == '.xml' && isSpreadsheetMlText(sample)) {
      return _registry.forKey(ImportFormatKey.spreadsheetMl);
    }
    if ((extension == '.log' ||
            extension == '.jsonl' ||
            extension == '.ndjson' ||
            extension == '.txt') &&
        looksLikeJsonLogStream(sample)) {
      return _registry.forKey(ImportFormatKey.jsonLogStream);
    }
    if ((extension == '.log' || extension == '.txt') &&
        looksLikeSupportedLogTemplate(sample)) {
      return _registry.forKey(ImportFormatKey.delimitedLog);
    }
    if ((extension == '.txt' || extension == '.dat') &&
        pathFormat.key == ImportFormatKey.genericDelimited &&
        looksLikeFixedWidthText(sample)) {
      return _registry.forKey(ImportFormatKey.fixedWidth);
    }
    return null;
  }

  Future<String> _readTextSample(File file) async {
    const maxBytes = 64 * 1024;
    final opened = await file.open();
    try {
      final bytes = await opened.read(maxBytes);
      try {
        return utf8.decode(bytes);
      } on FormatException {
        return latin1.decode(bytes);
      }
    } finally {
      await opened.close();
    }
  }

  String _moduleIdFor(ImportFormatDefinition format) {
    return _registry.moduleForKey(format.key).id;
  }

  bool _looksLikeTar(String innerName) {
    return innerName.toLowerCase().endsWith('.tar');
  }

  Future<ImportDetectionResult> _detectTarCandidates({
    required String sourcePath,
    required ImportFormatDefinition format,
    required ImportFormatKey wrapperKey,
  }) async {
    final warnings = <String>[];
    final candidates = <ImportArchiveCandidate>[];

    try {
      final archive = await _readTarArchive(
        sourcePath: sourcePath,
        wrapperKey: wrapperKey,
      );
      for (final entry in archive.files) {
        final entryPath = entry.name;
        if (!entry.isFile) {
          warnings.add('Skipping non-file tar entry `$entryPath`.');
          continue;
        }
        if (entry.isSymbolicLink || entry.nameOfLinkedFile.isNotEmpty) {
          warnings.add(
            'Skipping tar link entry `$entryPath`; only regular files are '
            'supported.',
          );
          continue;
        }
        if (_isUnsafeArchiveEntry(entryPath)) {
          warnings.add(
            'Skipping unsafe archive entry path `$entryPath` during preview.',
          );
          continue;
        }
        final innerFormat = _registry.detectByPath(entryPath);
        if (innerFormat.key != ImportFormatKey.unknown) {
          candidates.add(
            ImportArchiveCandidate(
              entryPath: entryPath,
              displayName: entryPath,
              innerFormatKey: innerFormat.key,
              innerFormatLabel: innerFormat.label,
              supportState: innerFormat.supportState,
            ),
          );
          continue;
        }
        final inferred = _inferFormatForExtensionlessTarEntry(entryPath);
        candidates.add(
          ImportArchiveCandidate(
            entryPath: entryPath,
            displayName: entryPath,
            innerFormatKey: inferred.key,
            innerFormatLabel: inferred.label,
            supportState: inferred.supportState,
          ),
        );
      }
    } catch (error) {
      warnings.add('Failed to read tar archive contents: $error');
    }

    if (candidates.isEmpty) {
      warnings.add('No importable files were found inside the tar archive.');
    }
    return ImportDetectionResult(
      sourcePath: sourcePath,
      format: format,
      warnings: warnings,
      moduleId: _moduleIdFor(format),
      archiveCandidates: candidates,
    );
  }

  /// Decodes a gzip/bzip2/xz compressed tar container entirely in process.
  ///
  /// The previous implementation shelled out to `tar` and passed archive member
  /// names as argv entries, which allowed an archive member named
  /// `--to-command=...` to be interpreted as a tar option (argument injection).
  /// Decoding here also lets us reject symlink/hardlink members before any
  /// bytes are written or read.
  Future<Archive> _readTarArchive({
    required String sourcePath,
    required ImportFormatKey wrapperKey,
  }) async {
    final file = File(sourcePath);
    final compressedLength = await file.length();
    if (compressedLength > _maxArchiveCompressedBytes) {
      throw StateError(
        'Archive exceeds the '
        '${_maxArchiveCompressedBytes ~/ (1024 * 1024)} MiB compressed-size '
        'limit.',
      );
    }
    final compressed = await file.readAsBytes();
    final List<int> tarBytes;
    switch (wrapperKey) {
      case ImportFormatKey.gzipArchive:
        tarBytes = await _decodeGzipBounded(compressed);
      case ImportFormatKey.bzip2Archive:
        tarBytes = BZip2Decoder().decodeBytes(compressed);
      case ImportFormatKey.xzArchive:
        tarBytes = XZDecoder().decodeBytes(compressed);
      default:
        throw StateError('Unsupported tar wrapper `${wrapperKey.name}`.');
    }
    if (tarBytes.length > _maxArchiveDecompressedBytes) {
      throw StateError(
        'Archive expands beyond the '
        '${_maxArchiveDecompressedBytes ~/ (1024 * 1024)} MiB '
        'decompressed-size limit.',
      );
    }
    return TarDecoder().decodeBytes(tarBytes, verify: true);
  }

  /// Streams gzip output and stops as soon as the decompressed-size ceiling is
  /// crossed, so a decompression bomb cannot allocate without bound.
  Future<List<int>> _decodeGzipBounded(List<int> compressed) async {
    final builder = BytesBuilder(copy: false);
    var total = 0;
    await for (final chunk in gzip.decoder.bind(
      Stream<List<int>>.value(compressed),
    )) {
      total += chunk.length;
      if (total > _maxArchiveDecompressedBytes) {
        throw StateError(
          'Compressed archive expands beyond the '
          '${_maxArchiveDecompressedBytes ~/ (1024 * 1024)} MiB '
          'decompressed-size limit.',
        );
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  ImportFormatDefinition _inferFormatForExtensionlessTarEntry(
    String entryPath,
  ) {
    final baseName = p.basename(entryPath);
    if (baseName.contains('.')) {
      return _registry.detectByPath(baseName);
    }
    return _registry.forKey(ImportFormatKey.tsv);
  }

  Future<List<ImportArchiveCandidate>> _detectZipCandidates(
    String sourcePath,
  ) async {
    final file = File(sourcePath);
    if (!file.existsSync()) {
      return const <ImportArchiveCandidate>[];
    }
    final fileLength = await file.length();
    if (fileLength > _maxZipArchiveBytes) {
      throw StateError(
        'ZIP archive exceeds the ${_maxZipArchiveBytes ~/ (1024 * 1024)} MiB '
        'size limit for in-memory processing. Please extract the archive '
        'and import the contents directly.',
      );
    }
    final archive = ZipDecoder().decodeBytes(await file.readAsBytes());
    final candidates = <ImportArchiveCandidate>[];
    for (final entry in archive) {
      if (!entry.isFile) {
        continue;
      }
      if (_isUnsafeArchiveEntry(entry.name)) {
        continue;
      }
      final innerFormat = _registry.detectByPath(entry.name);
      if (innerFormat.key == ImportFormatKey.unknown) {
        continue;
      }
      candidates.add(
        ImportArchiveCandidate(
          entryPath: entry.name,
          displayName: entry.name,
          innerFormatKey: innerFormat.key,
          innerFormatLabel: innerFormat.label,
          supportState: innerFormat.supportState,
        ),
      );
    }
    return candidates;
  }

  Future<ImportArchiveCandidate?> _detectGzipCandidate(
    String sourcePath,
  ) async {
    final innerName = p.basenameWithoutExtension(sourcePath);
    final innerFormat = _registry.detectByPath(innerName);
    if (innerFormat.key == ImportFormatKey.unknown) {
      return null;
    }
    return ImportArchiveCandidate(
      entryPath: innerName,
      displayName: innerName,
      innerFormatKey: innerFormat.key,
      innerFormatLabel: innerFormat.label,
      supportState: innerFormat.supportState,
    );
  }

  Future<ImportArchiveCandidate?> _detectBzip2SingleFileCandidate(
    String sourcePath,
  ) async {
    final innerName = p.basenameWithoutExtension(sourcePath);
    final innerFormat = _registry.detectByPath(innerName);
    if (innerFormat.key == ImportFormatKey.unknown) {
      return null;
    }
    return ImportArchiveCandidate(
      entryPath: innerName,
      displayName: innerName,
      innerFormatKey: innerFormat.key,
      innerFormatLabel: innerFormat.label,
      supportState: innerFormat.supportState,
    );
  }

  Future<ImportArchiveCandidate?> _detectXzSingleFileCandidate(
    String sourcePath,
  ) async {
    final innerName = p.basenameWithoutExtension(sourcePath);
    final innerFormat = _registry.detectByPath(innerName);
    if (innerFormat.key == ImportFormatKey.unknown) {
      return null;
    }
    return ImportArchiveCandidate(
      entryPath: innerName,
      displayName: innerName,
      innerFormatKey: innerFormat.key,
      innerFormatLabel: innerFormat.label,
      supportState: innerFormat.supportState,
    );
  }

  Future<String> extractArchiveCandidate({
    required String archivePath,
    required ImportFormatKey wrapperKey,
    required ImportArchiveCandidate candidate,
  }) async {
    final tempDir = await Directory.systemTemp.createTemp(
      'decent-bench-import-',
    );
    final entryBaseName = p.basename(candidate.entryPath);

    if (wrapperKey == ImportFormatKey.zipArchive) {
      return _extractZipEntry(
        archivePath: archivePath,
        tempDir: tempDir,
        entryPath: candidate.entryPath,
      );
    }

    if (wrapperKey == ImportFormatKey.gzipArchive) {
      final ext = p.extension(archivePath).toLowerCase();
      final innerName = p.basenameWithoutExtension(archivePath);
      if (ext == '.tgz' || _looksLikeTar(innerName)) {
        return _extractTarEntry(
          archivePath: archivePath,
          wrapperKey: wrapperKey,
          tempDir: tempDir,
          entryPath: candidate.entryPath,
        );
      }
      final decoded = await _decodeGzipBounded(
        await File(archivePath).readAsBytes(),
      );
      return _writeExtractedEntry(
        tempDir: tempDir,
        entryBaseName: entryBaseName,
        bytes: decoded,
      );
    }

    if (wrapperKey == ImportFormatKey.bzip2Archive) {
      final ext = p.extension(archivePath).toLowerCase();
      final innerName = p.basenameWithoutExtension(archivePath);
      if (ext == '.tbz2' || _looksLikeTar(innerName)) {
        return _extractTarEntry(
          archivePath: archivePath,
          wrapperKey: wrapperKey,
          tempDir: tempDir,
          entryPath: candidate.entryPath,
        );
      }
      final input = File(archivePath);
      _checkCompressedSize(await input.length());
      final decoded = BZip2Decoder().decodeBytes(await input.readAsBytes());
      _checkDecompressedSize(decoded.length);
      return _writeExtractedEntry(
        tempDir: tempDir,
        entryBaseName: entryBaseName,
        bytes: decoded,
      );
    }

    if (wrapperKey == ImportFormatKey.xzArchive) {
      final ext = p.extension(archivePath).toLowerCase();
      final innerName = p.basenameWithoutExtension(archivePath);
      if (ext == '.txz' || _looksLikeTar(innerName)) {
        return _extractTarEntry(
          archivePath: archivePath,
          wrapperKey: wrapperKey,
          tempDir: tempDir,
          entryPath: candidate.entryPath,
        );
      }
      final input = File(archivePath);
      final compressedBytes = await input.length();
      if (compressedBytes > _maxSingleXzCompressedBytes) {
        throw StateError(
          'Single-file XZ import is limited to '
          '${_maxSingleXzCompressedBytes ~/ (1024 * 1024)} MiB compressed '
          'input until a streaming XZ decoder is available.',
        );
      }
      final decoded = XZDecoder().decodeBytes(await input.readAsBytes());
      _checkDecompressedSize(decoded.length);
      return _writeExtractedEntry(
        tempDir: tempDir,
        entryBaseName: entryBaseName,
        bytes: decoded,
      );
    }

    throw StateError('Unsupported wrapper extraction for ${wrapperKey.name}.');
  }

  Future<String> _extractZipEntry({
    required String archivePath,
    required Directory tempDir,
    required String entryPath,
  }) async {
    if (_isUnsafeArchiveEntry(entryPath)) {
      throw StateError('Refusing to extract unsafe archive entry `$entryPath`.');
    }
    final archiveFile = File(archivePath);
    final fileLength = await archiveFile.length();
    if (fileLength > _maxZipArchiveBytes) {
      throw StateError(
        'ZIP archive exceeds the ${_maxZipArchiveBytes ~/ (1024 * 1024)} MiB '
        'size limit for in-memory processing. Please extract the archive '
        'and import the contents directly.',
      );
    }
    final archive = ZipDecoder().decodeBytes(await archiveFile.readAsBytes());
    for (final entry in archive) {
      if (entry.isFile && entry.name == entryPath) {
        final bytes = entry.content as List<int>;
        if (bytes.length > _maxExtractedEntryBytes) {
          throw StateError(
            'Archive entry `$entryPath` exceeds the '
            '${_maxExtractedEntryBytes ~/ (1024 * 1024)} MiB extraction '
            'limit.',
          );
        }
        return _writeExtractedEntry(
          tempDir: tempDir,
          entryBaseName: p.basename(entryPath),
          bytes: bytes,
        );
      }
    }
    throw StateError(
      'Archive entry `$entryPath` was not found in $archivePath.',
    );
  }

  Future<String> _extractTarEntry({
    required String archivePath,
    required ImportFormatKey wrapperKey,
    required Directory tempDir,
    required String entryPath,
  }) async {
    if (_isUnsafeArchiveEntry(entryPath)) {
      throw StateError(
        'Refusing to extract unsafe archive entry `$entryPath`.',
      );
    }
    final archive = await _readTarArchive(
      sourcePath: archivePath,
      wrapperKey: wrapperKey,
    );
    for (final entry in archive.files) {
      if (entry.name != entryPath) {
        continue;
      }
      // Only regular files may be extracted. Symlink and hardlink members are
      // rejected before any bytes are read, which prevents an archive from
      // disclosing arbitrary local files through the temp directory.
      if (!entry.isFile ||
          entry.isSymbolicLink ||
          entry.nameOfLinkedFile.isNotEmpty) {
        throw StateError(
          'Refusing to extract non-regular tar entry `$entryPath`.',
        );
      }
      final content = entry.content;
      if (content is! List<int>) {
        throw StateError(
          'Tar entry `$entryPath` has no readable content.',
        );
      }
      if (content.length > _maxExtractedEntryBytes) {
        throw StateError(
          'Archive entry `$entryPath` exceeds the '
          '${_maxExtractedEntryBytes ~/ (1024 * 1024)} MiB extraction limit.',
        );
      }
      return _writeExtractedEntry(
        tempDir: tempDir,
        entryBaseName: p.basename(entryPath),
        bytes: content,
      );
    }
    throw StateError(
      'Archive entry `$entryPath` was not found in $archivePath.',
    );
  }

  String _writeExtractedEntry({
    required Directory tempDir,
    required String entryBaseName,
    required List<int> bytes,
  }) {
    final output = File(p.join(tempDir.path, entryBaseName));
    output.parent.createSync(recursive: true);
    output.writeAsBytesSync(bytes, flush: true);
    return output.path;
  }

  void _checkCompressedSize(int length) {
    if (length > _maxArchiveCompressedBytes) {
      throw StateError(
        'Archive exceeds the '
        '${_maxArchiveCompressedBytes ~/ (1024 * 1024)} MiB compressed-size '
        'limit.',
      );
    }
  }

  void _checkDecompressedSize(int length) {
    if (length > _maxArchiveDecompressedBytes) {
      throw StateError(
        'Archive expands beyond the '
        '${_maxArchiveDecompressedBytes ~/ (1024 * 1024)} MiB '
        'decompressed-size limit.',
      );
    }
  }

  bool _isUnsafeArchiveEntry(String entryPath) {
    final normalized = p.posix.normalize(entryPath.replaceAll('\\', '/'));
    if (normalized.startsWith('/') ||
        normalized == '..' ||
        normalized.startsWith('../') ||
        RegExp(r'^[A-Za-z]:').hasMatch(entryPath) ||
        entryPath.contains('\u0000')) {
      return true;
    }
    // Archive member names are attacker-controlled. A leading '-' (or a path
    // segment starting with '-') could be interpreted as a program option by
    // any downstream tool, so reject it outright.
    return normalized
        .split('/')
        .any((segment) => segment.startsWith('-'));
  }

}
