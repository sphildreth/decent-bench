## In-process archive decoding for tar wrappers
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Tar archive wrappers (`.tar.gz`, `.tgz`, `.tar.bz2`, `.tbz2`, `.tar.xz`,
`.txz`) are now decoded **in process** with `package:archive` (`TarDecoder`
plus `GZipDecoder`/`BZip2Decoder`/`XZDecoder`) instead of shelling out to the
system `tar` executable.

The decoder enforces four rules before any archive content is written or read:

1. **Regular files only.** Symlink and hardlink members
   (`ArchiveFile.isSymbolicLink` or a non-empty `nameOfLinkedFile`) are skipped
   during preview and refused during extraction.
2. **Safe member names.** Absolute paths, drive-letter paths, `..` segments,
   NUL bytes, and any path segment beginning with `-` are rejected.
3. **Extraction by basename only.** The extracted file is written to
   `<temp>/<basename(entry)>`, so a member path can never escape the temp
   directory.
4. **Size ceilings.** Compressed archives are capped at 512 MiB, decompressed
   content at 1 GiB, and a single extracted entry at 512 MiB. Gzip output is
   streamed through a counter so the limit is enforced during inflate rather
   than after allocation.

The system `tar` prerequisite is removed from the developer documentation; no
archive import path spawns a subprocess.

### Rationale

The previous implementation ran:

```dart
Process.run('tar', [extractFlag, archivePath, '-C', tempDir.path, entryPath])
```

where `entryPath` came directly from an untrusted archive member name. GNU tar
permutes options, so a member named `--to-command=<command>` was parsed as a
tar option and executed the command. This was confirmed with a crafted `.tgz`
against the shipped code. Because extensionless members are auto-classified as
TSV and headless import auto-selects a single candidate, a malicious archive
could execute commands without an interactive click. The same path extracted
symlink members and then read through them, so a member such as
`sym.csv -> /etc/passwd` disclosed arbitrary readable files into the imported
data.

The app's threat model is "opens untrusted local data files", so archive
handling must be safe by construction rather than by argument escaping.

### Alternatives Considered

- **Keep system tar, add `--` and reject leading `-`.** Fixes argument
  injection but not symlink/hardlink disclosure, and still depends on the
  host's tar implementation (GNU vs. bsdtar) and version. Rejected as
  incomplete.
- **Keep system tar, parse `tar -tvf` for member types.** Locale- and
  implementation-dependent, and filenames containing newlines break the parse.
  Rejected as fragile.
- **Stream tar members from disk with an external bounded decoder.** `archive`
  3.x exposes no streaming tar reader with member-type callbacks; reading the
  decompressed container into memory within the documented cap is acceptable
  for the desktop import flow used here.

### Trade-offs

- The whole decompressed tar container is held in memory while decoding, which
  is why the 1 GiB decompressed ceiling exists. Very large tar archives now
  fail with a clear size message rather than being partially streamed.
- Gzip is streamed and bounded; bzip2/xz are decoded by `package:archive`,
  which has no streaming API, so their decompressed cap is checked after
  decode. The compressed-size cap bounds the worst case in practice.
- The legacy `tar` executable fallback disappears, so imports that previously
  depended on a host-specific tar quirk may be rejected. The supported set
  (regular files inside gzip/bzip2/xz tar containers) is unchanged.
- Decoding currently runs on the calling isolate. It is bounded by the caps
  above, but a very large (hundreds of MiB) archive can still stall the UI
  while it is decoded. Moving tar detection/extraction to a background isolate
  is a tracked follow-up (the same applies to the single-file gzip/bzip2/xz
  paths).

### References

- `apps/decent-bench/lib/features/import/infrastructure/import_detection_service.dart`
  — `_readTarArchive`, `_extractTarEntry`, `_isUnsafeArchiveEntry`,
  `_decodeGzipBounded`
- `apps/decent-bench/test/features/import/infrastructure/import_detection_tar_test.dart`
  — argument-injection, symlink, and path-traversal regressions
- ADR-0026 Tar/BZip2/GZip archive import
