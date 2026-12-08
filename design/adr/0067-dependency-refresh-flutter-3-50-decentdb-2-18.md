## Dependency refresh: Flutter 3.50, DecentDB v2.18, and the excel_community fork

**Date:** 2026-12-08
**Status:** Accepted

### Decision

Bring the app and its dependency graph onto current releases:

- **Toolchain:** Flutter **3.50.2** (Dart **3.14.2**) and
  `environment.sdk: ^3.14.0`. CI pins `3.50.2` in every job, including
  `desktop-package-verify`, so `flutter pub get --enforce-lockfile` resolves
  the same SDK-pinned transitives the lockfile was generated with.
- **DecentDB:** bump the Git ref from `v2.17.0` to **`v2.18.0`**; the on-disk
  format stays 14 and the Dart binding sources are byte-identical, so no
  database migration or bridge changes are required.
- **Spreadsheet reader:** replace `excel` 4.0.6 with **`excel_community`
  2.6.2**, a maintained MIT fork of the same codebase with a compatible API
  (`Excel.decodeBytes`, `Sheet.rows`, the sealed `CellValue` hierarchy).
- **Current major lines:** `archive` 4.7.1, `xml` 7.2.0, `image` 4.13.1,
  `sqlite3` 3.9.3 (native assets), `meta` 1.19.0, `crypto` 3.0.8,
  `html` 0.15.7.
- **`desktop_drop`:** hold at **0.8.4**. `0.9.x` requires `cross_file ^0.4.0`,
  while Flutter-team `file_selector` 1.1.0 (the latest release) still resolves
  `file_selector_platform_interface` 2.7.0, which pins `cross_file ^0.3.0`.
- **Material library:** Flutter 3.50 deprecates `package:flutter/material.dart`
  in favor of `package:material_ui/material_ui.dart`. The app keeps importing
  the Flutter material library for now and `analysis_options.yaml` suppresses
  `deprecated_member_use` until the `material_ui` migration ships.

### Rationale

Before this change the app pinned an abandoned spreadsheet dependency whose
constraints blocked four current packages: `excel` 4.0.6 (published 2024-08)
requires `archive ^3.6.1`, `xml <7.0.0`, and `equatable ^2.0.0`. Because
`image >=4.5` requires `archive ^4.5.0` and `xml 7.2.0` requires Dart 3.14,
keeping `excel` made `archive`, `xml`, `image`, and `equatable` permanently
stale. `excel_community` is a drop-in fork of the same 4.x code that tracks
`archive` 4 and `xml` 7, so the import pipeline keeps its behavior while the
graph moves current.

Flutter 3.50 is required to make the rest of the graph resolvable: it pins
`meta ^1.19.0` (which `sqlite3` 3.9.x needs through `hooks` →
`record_use`), ships Dart 3.14 (needed by `xml` 7.2), and satisfies
`desktop_drop` 0.9.x's Flutter floor. It also introduces the `material_ui`
deprecation, which is handled explicitly rather than by pinning an older SDK.

DecentDB v2.18.0 is a minor release within the v2.x compatibility line. Its
`bindings/dart/dart/lib` sources are unchanged from v2.17.0 and
`DB_FORMAT_VERSION` remains 14, so the upgrade is a ref bump plus the
version-guard, docs, and release-asset tag updates that the pin already drives.

### Alternatives Considered

- **Stay on `excel` and accept stale `archive`/`xml`/`image`/`equatable`.**
  Rejected: it keeps four direct/transitive packages behind indefinitely, and
  upstream has been inactive since 2025.
- **Rewrite the Excel import path on `archive` + `xml`.** Rejected for now:
  the importer is ~2,500 lines built around the `excel` cell-value model, and a
  hand-written XLSX reader is a product-risk rewrite rather than a dependency
  update.
- **`dependency_overrides` for `archive` 4 / `xml` 7 under `excel` 4.0.6.**
  Rejected: the pinned API was removed in those majors; it would compile-fail
  or break at runtime.
- **Drop `file_selector` for another picker to reach `desktop_drop` 0.9.2.**
  Rejected: it replaces a Flutter-team package across every file dialog for a
  one-minor picker upgrade.
- **Pin Flutter 3.41.9 to avoid the `material_ui` deprecation.** Rejected: it
  re-blocks `meta` 1.19, `sqlite3` 3.9, and `desktop_drop` 0.8.4's newer
  cross-file line, i.e. the stale graph this ADR removes.

### Trade-offs

- `excel_community` is a community fork rather than the original package. It
  is MIT (upstream copyright preserved), API-compatible for the importer, and
  covered by the checked-in XLSX/XLS fixture round-trips.
- `desktop_drop` is one minor behind until `file_selector` adopts
  `cross_file 0.4`. The pin carries an inline comment and this ADR records the
  unblock condition.
- Suppressing `deprecated_member_use` hides the framework's material
  deprecation across the app. This is temporary; the follow-up is an
  import-level migration to `material_ui`, using
  `MaterialUiCompatibilityBridge` for legacy subtrees (notably
  `flutter_markdown_plus`) and then re-enabling the diagnostic.
- `sqlite3` 3.9 builds SQLite through native assets. CI already installs the
  desktop C toolchains, and the first test run pays a one-time native-asset
  build, so the CI test command gets a longer per-test timeout.

### References

- `apps/decent-bench/pubspec.yaml`, `apps/decent-bench/pubspec.lock`
- `apps/decent-bench/test/support/decentdb_test_constants.dart`
- `apps/decent-bench/analysis_options.yaml`
- `apps/decent-bench/lib/features/workspace/infrastructure/excel_import_support.dart`
- `apps/decent-bench/lib/features/workspace/infrastructure/xlsx_export_support.dart`
- `THIRD_PARTY_NOTICES.md`
- `design/adr/0003-pinned-decentdb-sql-capability-baseline.md`
- `design/adr/0025-decentdb-git-dependency-rationale.md`
- `design/adr/0060-decentdb-2-17-format-14-guided-migration.md`
- `design/adr/0066-file-based-json-clef-logging.md`
