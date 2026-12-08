# Changelog

This file records notable project changes. It follows the
[Keep a Changelog](https://keepachangelog.com/en/1.0.0/) format and uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- **Results grid page tools.** The results toolbar and cell menu now support
  find-in-page, filter/exclude by value, page-local sort, conditional
  formatting, and copy-as-WHERE/INSERT/JSON/Markdown. Every action stays
  page-local: it never materialises the full result set or rewrites the query.
  See `apps/decent-bench/assets/help/results-grid.md`.
- **Explainable import inference.** The wizard now explains each inferred
  target type with a confidence and reason, recognizes ISO dates, currency
  notation, enum candidates, and geo-style text, and keeps identifiers such as
  phone and postal-code columns as `TEXT`. Enum and geo inferences are
  recommendations rather than automatic constraints.
- **Reusable import type profiles.** `Save as profile` on the Transforms step
  stores column-name to target-type rules in `<config>/type-profiles.json`;
  the Type profile picker applies them to the whole source. See ADR-0073.
- **Saved query parameter sets and query forms.** The SQL editor's typed
  parameter panel now includes a set picker, save/delete actions, and a Run
  button. Sets are validated against the query contract when saved and applied,
  and live in the workspace query library. See ADR-0074.
- **Provenance and audit log.** Successful imports record source path,
  fingerprint, format, tables, row counts, warnings, and transforms; successful
  mutating SQL records the statement, affected rows, and tables.
  **Tools > Provenance & Audit...** shows the bounded local history and table
  impact. See ADR-0075.
- **Global database search.** **Tools > Search Database...** scans selected
  tables and views in bounded, cancellable batches, streams hits with a row
  preview, and opens a hit as a new query tab. See ADR-0076.
- **Schema evolution and migrations.** **Tools > Schema Evolution...** records
  schema versions and generates reviewable migration DDL from a recorded
  baseline to the current schema. Destructive statements are flagged and
  unsupported engine changes are warnings. See ADR-0080.
- **Query workflow recording.** **Tools > Query Workflows...** records a
  sequence of tabs and replays it sequentially with per-step progress, stop
  between steps, and failing-step reporting. See ADR-0081.
- **Incremental imports.** Generic imports can append, replace, ignore
  duplicates, or upsert into existing tables with explicit key columns and
  processed/updated/skipped counts. See ADR-0079.
- **Advanced transforms and presets.** Computed columns support regex
  extraction/replacement, split/join, lookup, JSON value mapping, and date
  presets; a full transform plan can be saved and applied as a reusable preset.
  See ADR-0077.
- **Masking during import and export.** One masking rule set (redact, hash,
  pseudonymize, partial, email, name, phone) applies at import time and to
  query exports; masked columns are shown in the preview, export status, and
  provenance. See ADR-0078.
- **Query contract tests.** `dbench contract --database <db> --suite <file>`
  runs column/type/row/sample/performance assertions and emits machine-readable
  JSON for CI. See ADR-0082.
- **Import lineage.** `Tools > Import Lineage...` renders a read-only
  source → format → transforms → tables graph from recorded import recipes and
  provenance row counts. See BEN-81.
- **SQL linting.** The SQL editor shows advisory `missing-where`,
  `select-star`, `select-without-where`, `implicit-coercion`, and
  `unindexed-join` issues while typing.
- **Accessibility pass.** Results cells/rows/headers expose semantics, the grid
  supports arrow/Home/End/Page keyboard navigation with visible selection and
  focus treatment, and an accessibility audit records follow-ups. High-contrast
  themes remain available in Preferences.
- **Maintenance & health.** `Tools > Maintenance & Health...` reports database/
  WAL/SHM sizes, integrity, engine/native context, and workspace sidecars;
  runs `ANALYZE` behind a confirmation, deletes stale sidecars, and provides
  the supported `decentdb vacuum` command. See ADR-0083.
- **Schema documentation generator.** `Tools > Generate Schema Docs...` produces
  deterministic Markdown or standalone HTML with optional bounded samples.
- **Workspace organizer.** Sessions, templates, query/table bookmarks, saved-
  query collections, and portable JSON snapshots with no absolute paths. See
  ADR-0086.
- **Query workload analysis.** `Tools > Query Workload...` summarizes frequent,
  slow, and failing queries, unused tables, advisory index hints, and an
  elapsed-time trend from bounded history.
- **Profiling history.** `Tools > Profiling History...` records bounded
  quality snapshots and shows row-count, null-percentage, and schema-drift
  trends. See ADR-0084.
- **Onboarding and offline reference.** `Help > Onboarding & Samples` walks the
  import → query → export loop with bundled synthetic CSVs; Help also gains an
  offline DecentDB SQL quick reference and a searchable shortcut trainer. The
  Execution Plan tab gains an **Explain** summary.
- **Query performance baselines.** `Tools > Performance Baselines...` records
  environment-aware baselines and compares current timings with tolerance bands.
  See ADR-0085.

- **Import and export recipes.** Successful generic imports and query exports
  now save a per-workspace recipe; `Import > Re-run Last Import` and
  `Export > Re-run Last Export` validate the source/destination and ask before
  overwriting. Recipes are versioned JSON, stored next to the workspace state,
  and can be exchanged as a single portable document. See ADR-0068.
- **Multi-file batch import.** Dropping several files or a folder, or using
  `Import > Import Files...`, runs one sequential batch job with per-file
  progress, failure isolation, cancellation, and a result list that hands
  wizard-only formats back to their wizard. See ADR-0069.
- **Import dry run.** The wizard's final step can import into a temporary
  database and report planned tables, row counts, warnings, and name conflicts
  before touching the open workspace. See ADR-0071.
- **Table comparison.** `Tools > Compare Tables...` reports schema deltas
  (columns, types, defaults, generated values, indexes, constraints) and a
  paged, bounded data diff for two tables in the open database. See ADR-0070.
- **Headless query/export.** `dbench query --database <db> --sql <text>`
  (or `--sql-file`) exports CSV/JSON/NDJSON/Excel through the shared writers or
  streams paged rows to stdout with `--out -`. See ADR-0072.
- `scripts/do-pre-commit-checks.py`: a change-aware quality gate that diffs the
  work branch against `origin/main` and runs only the checks relevant to the
  changed files. It covers repository hygiene (whitespace, conflict markers,
  artifacts, oversized files, secrets), version-source and
  `THIRD_PARTY_NOTICES` consistency, relative Markdown links, ADR structure,
  changed-file formatting, `flutter analyze`, unit tests, and (in paranoid
  mode) integration tests. Command logs are written under
  `.tmp/pre-commit-checks/`; `--strict-format` and `--self-test` are available.
  CI runs the script's self-test and hygiene checks.

### Security

- **Tar import argument injection fixed.** Archive member names are no longer
  passed to a system `tar` subprocess. Tar wrappers are decoded in process with
  `package:archive`, and member names starting with `-`, absolute paths, `..`
  segments, NUL bytes, symlinks, and hardlinks are rejected before extraction.
  This closes a confirmed `--to-command` command-execution path and a symlink
  arbitrary-file-read path. See ADR-0064.
- Archive imports now enforce compressed (512 MiB), decompressed (1 GiB), and
  single-entry (512 MiB) ceilings; gzip output is bounded while streaming.

### Fixed

- Headless `--plan` now applies `header_row`, `delimiter`,
  `native_type_mappings`, and `table_targets` instead of parsing them and
  ignoring them. A GUI-exported single import recipe is also accepted as a plan.
- Dropping multiple files no longer imports only the first file and discards the
  rest.
- The `--plan` help text no longer claims plan execution is unimplemented.
- `kDecentBenchVersion` now reports `3.0.0` (matching `pubspec.yaml`), so
  `--version`, the About dialog, quality reports, and theme compatibility no
  longer report `2.0.0`. A test now enforces the sync.
- Paged result sets are bounded by `max_loaded_result_rows` (default
  `100000`). Reaching the cap stops paging, releases the cursor, and shows a
  "Row limit reached" indication instead of growing the tab's list without
  bound. See ADR-0065.
- Switching databases now flushes the outgoing workspace's pending debounced
  state; a stale debounce can no longer write the next workspace's tabs into
  the previous database's state file.
- `DecentDbBridge.initialize` deduplicates concurrent first-use calls, and
  `dispose()` fails in-flight requests with `DDB_ERR_DISPOSED` instead of
  leaving them to time out; a timed-out request can no longer resurrect a
  disposed worker.
- Shell preference hydration no longer notifies listeners from inside the
  build callback.

- CI `desktop-package-verify` jobs now pin Flutter `3.50.2` instead of
  resolving `channel: stable`, so their `flutter pub get --enforce-lockfile`
  uses the same SDK-pinned transitives as the committed lockfile.
- Codecov upload is skipped when no `CODECOV_TOKEN` secret is configured
  instead of failing the whole workflow with a tokenless-upload error.
- `_promptBranchWorkflowValue` awaits its dialog so the text controller is not
  disposed while the dialog is still open.

### Changed

- Releases are gated on `flutter analyze` and `flutter test`, including a
  version-consistency check between the tag, `pubspec.yaml`, and
  `kDecentBenchVersion`. CI pins Flutter `3.50.2` in every job and resolves
  with `--enforce-lockfile`; native-engine tests fail instead of skipping when
  `REQUIRE_NATIVE=1`.
- Bundled themes accept Decent Bench `3.x.x`.
- **Dependency refresh.** Flutter `3.50.2` / Dart `3.14.2` (with
  `environment.sdk: ^3.14.0`), DecentDB `v2.18.0`, `archive` 4.7.1,
  `xml` 7.2.0, `image` 4.13.1, `sqlite3` 3.9.3, `meta` 1.19.0, `crypto` 3.0.8,
  `html` 0.15.7, and `path` 1.9.1. `desktop_drop` moves to 0.8.4, the newest
  release compatible with `file_selector` 1.1.0's `cross_file ^0.3.0` pin. See
  ADR-0067.
- Replaced the abandoned `excel` 4.0.6 package with the maintained MIT
  `excel_community` 2.6.2 fork. Upstream `excel` pinned `archive ^3.6.1`,
  `xml <7.0.0`, and `equatable ^2.0.0`, which blocked current `archive`,
  `xml`, `image`, and `equatable` releases.
- Migrated the archive call sites to `archive` 4 (`ArchiveFile.symbolicLink`
  and `isHardLink`, `Uint8List` entry content, `DeflateLevel.bestSpeed`).
- `flutter analyze` suppresses the Flutter 3.50 `package:flutter/material.dart`
  deprecation until the `material_ui` migration lands (ADR-0067).

### Documentation

- `AGENTS.md` now makes `scripts/do-pre-commit-checks.py` a mandatory quality
  gate: `--strict-format` for every handoff and `--mode paranoid
  --strict-format` before merge, with toolchain, display, and skip rules.
- Added ADR-0068 (recipes), ADR-0069 (batch import), ADR-0070 (diff),
  ADR-0071 (import dry run/sandbox), and ADR-0072 (headless query/export), plus
  matching SPEC/PRD scope notes, help-center articles, and plan-file docs.
- Added ADR-0067 (dependency refresh: Flutter 3.50, DecentDB v2.18,
  `excel_community` fork) and refreshed ADR-0003/ADR-0025, the READMEs, and
  `THIRD_PARTY_NOTICES.md` for the new dependency versions.
- Corrected release notes and SPEC: Parquet export and results-grid column
  reordering are explicitly not implemented.
- ADR-0037 is superseded by ADR-0060 (in-place upgrade); ADR-0018 is superseded
  by ADR-0066 (file-based JSON.CLEF logging).
- Replaced machine-specific absolute doc links with repo-relative links and
  removed references to design documents that do not exist.
- Updated `THIRD_PARTY_NOTICES.md` to the resolved dependency versions and
  added `meta`/`ffi`.
- Added `codecov.yml` coverage targets.

## [3.0.0] - 2026-08-04

### BREAKING — Mandatory database migration

This release pins DecentDB **v2.17.0** and bumps the on-disk database
format from **13 → 14**. Every existing user database is now refused
by the engine until migrated. On first open of a legacy file, Decent
Bench offers a guided **in-place upgrade** that:

1. Copies the source to a temp destination via the official
   `decentdb-migrate` tool.
2. Moves the original to `<name>.ddb.v13.bak` (preserved as the
   explicit rollback handle).
3. Carries the `.wal` and `.sync-journal` sidecars aside next to the
   backup; excludes `.coord` so the engine rebuilds fresh
   coordination state.
4. Atomically swaps the temp destination into place.
5. Restores the original from backup if any step fails.

**The upgrade is one-way.** Older Decent Bench builds and older DecentDB
releases will refuse to open the upgraded file. The backup is never
deleted automatically; users must keep it until they have verified the
new file.

Headless `bin/headless_import.dart` and `bin/dbench_quality.dart` now
emit an actionable `decentdb-migrate` invocation hint instead of just
logging the failure.

See `design/adr/0060-decentdb-2-17-format-14-guided-migration.md`.

### Added — Tier 1 engine features

- **Database performance profile:** New `[database_open]` TOML section
  exposes `profile` (one of `default`, `low_memory`, `balanced`,
  `embedded_fast`, `tuned_durable`), `plan_cache_enabled`, and
  `plan_cache_max_bytes`. Critical ordering: `profile=` is emitted first
  in the open-options string because selecting a profile resets the
  entire `DbConfig`. See ADR-0062.
- **Flush plan cache:** New Tools menu entry runs `PRAGMA flush_plan_cache`
  against the open database.
- **8 new `sys.*` operational metrics:** `sys.plan_cache`,
  `sys.plan_cache_summary`, `sys.doctor_findings`, `sys.fix_plan`,
  `sys.sync_shapes`, `sys.sync_shape_clients`,
  `sys.sync_changeset_history`, `sys.sync_relay_sessions` (exact SQL
  text, no `LIMIT`). The dead-code boundary short-circuit that masked
  `sys.*` views was removed.

### Added — Doctor / advisor panel

- **Tools → Database Doctor** opens a new panel. Primary path: shell
  out to `decentdb doctor --db <path> --format json --checks all
  --include-recommendations=true`. Fallback: in-process
  `sys.doctor_findings` + `sys.fix_plan` views; the fallback is
  rendered with a prominent "Degraded results" banner so it cannot be
  mistaken for a clean bill of health.
- Forwarded CLI flags: `--verify-indexes`, `--verify-index <name>`,
  `--max-index-verify`.
- Non-zero `--fail-on=error` exit is treated as a normal unhealthy
  database, not as a tool failure. See ADR-0061.

### Added — EXPLAIN + ANALYZE

- Parser now recognises multi-word operators added in v2.15-v2.17:
  `HASH JOIN`, `INDEXED JOIN`, `STREAMING AGGREGATE`, `VIEW SCAN`,
  `EXPANDED VIEW`.
- Renders `est cost=N.NN` chips alongside `est rows` and `actual rows`.
- `WorkspaceController.runAnalyze({tableName})` issues `ANALYZE` (or
  `ANALYZE "<table>"` when scoped) and surfaces a success message.

### Added — Schema browser

- Indexes are now badged with per-kind icons: `Btree` (default),
  `FullText` (manage-search), `Spatial` (public), `Trigram`
  (text-fields). Non-Btree index kinds were previously indistinguishable.

### Added — Maintenance actions

- `WorkspaceController.saveAs(destPath)` invokes the engine `saveAs`
  ABI for a compact copy of the open database.
- `WorkspaceController.evictSharedWal(path)` is exposed but
  refuses to run while the workspace is open (the engine documents
  this call as unsafe with open handles).

### Added — Full-text + index vocabulary

- New SQL keywords in autocomplete and formatter: `FULLTEXT`, `BM25`,
  `INDEXED`, `REBUILD`, `VERIFY`, `USING FULLTEXT`, `USING BTREE`,
  `USING SPATIAL`, `USING TRIGRAM`, `ALTER INDEX`.
- New SQL functions: `FULLTEXT_MATCH`, `BM25`, `BM25_SCORE`,
  `FULLTEXT_RANK`.
- `ALTER INDEX <name> VERIFY` and `ALTER INDEX <name> REBUILD` are
  routed through the existing mutating SQL risk-assessment path.

### Changed — Import fast path

- Import pipelines in `import_execution_service.dart`,
  `excel_import_support.dart`, `sqlite_import_support.dart`, and
  `sql_dump_import_support.dart` now prefer
  `Statement.executeBatchTyped(signature, rows)` (v2.16 API) when every
  column in the table is expressible in the typed-batch signature
  (`i`=INT64, `f`=FLOAT64, `t`=TEXT) and no column was observed to
  contain null values (the v2.17 Dart binding rejects `null` for
  typed-batch slots). Other column types continue to use the existing
  per-row `bindAll` path.
- A shared `typed_batch_classification.dart` module owns the column
  classification so all importers stay in sync.
- Throughput on a large `test-data/` fixture improved measurably
  (single-pass C buffer allocation eliminates per-row Dart-to-C
  marshalling). Existing import fixture matrix still passes
  row-for-row identically.

### Added — Export and schema features

- **Excel Export Enhancement:** Enhanced Office Open XML writer for
  `.xlsx` result export with native type metadata preservation.
- **Schema browser metadata parity with DecentDB v2.14.0:** Schema
  browser now surfaces fields that the binding has always exposed but
  the bridge was previously dropping: table row counts, primary-key
  column lists, full foreign-key definitions (including composite
  multi-column FKs), view `sqlText` and view dependency lists, covering
  index `INCLUDE (...)` columns, index freshness flags, and per-column
  `autoIncrement`. See ADR-0058.
- **Structured DecentDB error diagnostics:** `BridgeFailure` now
  extracts `subcode`, `retryable`, `permanent`, `sqlstate`, and
  `docAnchor` directly from `DecentDbException.diagnostic`, and
  translates `DecentDbAbiMismatchException` to `DDB_ERR_ABI_MISMATCH`
  and `DecentDbNativeLoadException` to `DDB_ERR_NATIVE_LOAD`. See
  ADR-0059.

### Changed — Versioning

- App version bumped to **3.0.0+1** (per `VERSIONING_GUIDE.md`: a change
  that renders every existing user file unopenable without a
  migration is a Major bump).
- The 2.1.0 release line that was previously drafted here was never
  shipped. The parts that landed (Excel-export enhancements, v2.14
  schema-browser metadata parity, and structured error diagnostics) are
  consolidated into this v3.0.0 release.

### Deferred — not shipped in this release

- **Parquet export** remains unavailable. No Apache-compatible Dart or
  FFI Parquet writer has been selected and validated, so the menu item
  reports that the feature is blocked (ADR-0031, ADR-0056). No
  `.parquet` file is produced.
- **Results-grid column reordering** is not implemented. `QueryTabState`
  stores column widths only; the `columnOrder` field that exists on
  generic import transforms is not wired to the results grid, and
  ADR-0057 remains Proposed.

## [2.0.0] - 2026-05-30

### Added

- Added a DecentDB v2.8.0 enhancement adoption plan covering queued writes,
  operational `sys.*` metrics, SQL/PRAGMA compatibility, local web console,
  reactive streams, sync/relay, Lua extensions, and WASM/browser boundaries.
- Added ADRs for DecentDB v2.8.0 queued writes, local Web Console companion
  process handling, reactive refresh lifecycle, sync/relay diagnostics scope,
  and Lua extension trust management.
- Added DecentDB v2.8.0 alignment, including pinned binding/runtime metadata,
  native asset resolution hardening, and a v2.x fixture smoke path.
- Added DecentDB v2.8.0 operational diagnostics in Database Statistics,
  including WAL, storage, write-queue, sync, reactive, relay, and Lua extension
  inspection surfaces with graceful fallback for unavailable `sys.*` views.
- Added DecentDB v2.8.0 process coordination diagnostics in Database
  Statistics, including `sys.process_coordination`, `sys.process_readers`, and
  `sys.process_lock_metrics` inspection views.
- Added structured error diagnostic support for DecentDB v2.8.0, including
  `subcode`, `retryable`, `permanent`, `sqlstate`, and `docAnchor` fields
  parsed from the engine's rich diagnostic JSON output, with readable fallback
  messages for older engines.
- Added opt-in DecentDB queued-write configuration and queued app-generated
  inline table DML, with queue metrics and native queue error codes surfaced
  through the existing gateway error model.
- Added DecentDB CLI resolution/caching, `Tools -> Open Web Console`, a
  managed read-only `decentdb serve` companion-process service, and CLI-backed
  Lua extension package validation.
- Added DecentDB v2.8 SQL compatibility coverage for PRAGMA metadata,
  `generate_series`, `sqlite_schema`, `information_schema`, collations, and
  `main.`/`temp.` autocomplete qualifiers.
- Added DecentDB tooling metadata and query-contract bridge support for schema
  fingerprints, parameter contracts, result-column contracts, and persisted
  workspace summaries.
- Added first-class display/copy/export handling for DecentDB native semantic
  and spatial values, including enum labels, temporal/network/MAC/UUID values,
  interval values, and EWKB spatial summaries.
- Added typed query parameter fields powered by query contracts while retaining
  the raw JSON parameter editor for advanced workflows.
- Added JSON and NDJSON result export with paged execution, optional metadata,
  schema fingerprints, and stable native-value encodings.
- Added Excel `.xlsx` result export through a minimal Office Open XML writer
  built on the existing archive dependency.
- Added column statistics, database statistics, EXPLAIN visualization, and
  result charts with PNG export.
- Added row-local generic import transforms for filters, defaults, computed
  columns, column ordering, and deduplication.
- Added import/export profile persistence and `--plan` validation for headless
  import workflows.
- Added schema-first SDK-generation prototype with TypeScript declaration
  output from schema metadata and saved query contracts.
- Added saved-query library and workspace project manifest support.
- Added type-aware inline table editing for editable single-table result sets.
- Added per-tab query history in the results surface, including load, rerun, and
  clear actions.
- Added a read-only ERD viewer in the navigation pane with deterministic
  schema-relationship graph/layout generation, table search, selected-table
  neighborhood mode, double-click/Enter table-preview loading, and PNG/JPG
  image export with safe raster limits.
- Added a guided legacy DecentDB migration workflow that detects unsupported
  format-version open failures, runs the official `decentdb-migrate` tool into
  a new copy, and opens the migrated database after success.
- Added safe-run SQL risk prompts for mutating and destructive statements, with
  branch execution clearly disabled until the Dart binding exposes public branch
  APIs.
- Added native DecentDB branch and snapshot workflow integration for listing,
  creating, deleting, diffing, restoring, merging, and branch-scoped SQL
  execution through the public Dart binding.
- Added Command Palette (`Ctrl+Shift+P` / `Cmd+Shift+P`) with fuzzy-search for all
  registered commands. Searchable overlay shows command labels, icons, keyboard
  shortcuts, and disabled state. Navigate with arrow keys, execute with Enter,
  dismiss with Escape or click outside. Palette consumes the existing
  `MenuCommandRegistry`, so all menu commands appear automatically.
- Added `view_command_palette` (`Ctrl+Shift+P`) to default shortcut bindings.
- Added test-level menu-command contract coverage across in-app and native menu
  implementations and surfaced `Command Palette...` / `Open Web Console` in both.
- Added shortcut contract coverage for every default application-menu keybinding
  plus a production-shell smoke test for global shortcut dispatch.
- Added file-lifecycle menu behavior for workspace shell operations: `Save`
  now persists workspace state, query-library metadata, and config with clear
  durability messaging; `Save As...` duplicates the active `.ddb` and sidecars
  into a new copy and opens it; `Close` persists metadata, cancels active work,
  and returns the shell to an empty workspace state.
- Added menu-backed table and schema export workflows: selected tables route
  through the existing paged result export flow, and schema export writes SQL
  DDL from the loaded schema snapshot.
- Added a searchable in-app Help Center opened by Help > Documentation and
  F1, backed by bundled user-focused Markdown articles, a Start Here default
  entry topic, and local search.
- Added a module-backed import catalog with built-in TOML manifests, per-format
  documentation and fixture notes, adapter declarations, typed-batch placeholder
  models, module-driven import detection metadata, and docs/catalog validation
  tests.
- Added several import-format expansion covering clipboard table paste,
  fixed-width text, JSON log streams, common web/app log templates, Markdown
  pipe tables, SpreadsheetML, XZ wrappers, OpenDocument Spreadsheet, expanded
  PostgreSQL plain dumps, and HAR files.
- Added planning alignment for the Data quality, profiling, and validation suite:
  accepted ADRs (`0046`, `0047`, `0048`), implementation source-of-truth plan
  link updates, and `design/SPEC.md` / `design/FUTURE_WINS.md` references.
- Added the Data Quality workspace suite with schema-derived default profiles,
  saved validation profiles, table/column profiling, validation rule execution,
  import reconciliation persistence, duplicate summaries, stale-run detection,
  query-result profiling via temporary DecentDB tables, post-import quality
  actions, isolate-backed non-SQL checks, paged violation inspection,
  Markdown/HTML/JSON quality report export, and the headless `dbench quality`
  command.
- Added desktop window placement persistence for Linux, macOS, and Windows,
  including restored size, maximized/fullscreen state, and best-effort monitor
  placement through the TOML application config.
- Added global error boundary in `main.dart` with `FlutterError.onError` and
  `PlatformDispatcher.instance.onError` handlers to capture unhandled Flutter
  and async errors, preventing silent crashes and improving diagnostic visibility.
- Added focused gateway interfaces (`DatabaseLifecycleGateway`,
  `SchemaIntrospectionGateway`, `QueryExecutionGateway`, `ExportGateway`,
  `ImportGateway`, `BranchWorkflowGateway`) to decompose the monolithic
  `WorkspaceDatabaseGateway` into single-responsibility contracts, improving
  testability and enabling targeted dependency injection for extracted controllers.
- Added `BranchController` as an extracted `ChangeNotifier` following the
  `DataQualityController` pattern, owning branch/snapshot state, workflow logic,
  and gateway interactions. `WorkspaceController` now delegates all branch
  operations to `branch.*` methods while maintaining backward-compatible public API.
- Added configurable query timeout via `query_timeout_seconds` TOML setting
  (default: 60 seconds). All query execution, page fetching, and export operations
  now enforce a timeout to prevent indefinite hangs on unresponsive worker isolates.
  Branch operations use a shorter 10-second timeout. Configurable through the
  preferences UI or by editing `config.toml` directly.
- Added request timeout mechanism to `DecentDbBridge` with per-operation timeout
  support, preventing infinite hangs when the worker isolate becomes unresponsive.

### Changed

- Bumped TOML config version from 3 to 4 to accommodate the new
  `query_timeout_seconds` setting. Existing configs are migrated automatically.

- Updated the pinned DecentDB Dart binding/runtime dependency from v2.8.0 to
  v2.7.0, adopting ABI v5 with stable `ddb_db_execute_on_branch` entry point,
  Dart `Database.branchWorkflow` APIs for named snapshots and branch-local SQL
  execution, and fixed canonical `sys.*` inspection query execution through
  prepared statements.

- Updated the pinned DecentDB Dart binding/runtime dependency from v2.7.0 to
  v2.8.0, adopting ABI v7 with rich structured error diagnostics
  (`ddb_last_error_json`), cross-process WAL coordination diagnostics, and
  default-fast benchmark/profile support.
- Updated README badge to reflect DecentDB v2.8.0 alignment.
- Updated operational metrics to query v2.8.0 process coordination views
  (`sys.process_coordination`, `sys.process_readers`,
  `sys.process_lock_metrics`) alongside the existing WAL, storage, sync,
  reactive, and Lua extension views.
- Updated bridge error model to propagate structured diagnostic fields
  (subcode, sqlstate, docAnchor, retryable, permanent) from DecentDB v2.8.0
  error JSON, with readable fallback for older or non-DecentDB engines.
- Refactored `WorkspaceController` to extract branch/snapshot workflow logic into
  a dedicated `BranchController`, reducing the monolithic controller by ~300 lines
  and establishing the extraction pattern for future import/export controller work.
- Updated `WorkspaceController` lifecycle methods (`openDatabase`, `closeWorkspace`,
  `dispose`) to properly wire `BranchController` through `attachWorkspace` calls
  and cleanup, ensuring branch state resets on database transitions.
- Updated the desktop runtime/app icons to use the Decent Bench logo instead
  of the default Flutter logo.
- Updated the About dialog to use the Decent Bench logo, branded layout, and
  modern license/close actions.
- Replaced desktop platform placeholder identifiers with the stable
  `com.decentdb.bench` application identity documented in ADR-0053.
- Updated DecentDB v2.8 operational metrics display to keep a single
  compatibility note only when older runtimes still reject `sys.*` inspection
  views.
- Updated DecentDB operational metrics to read canonical `sys.*` inspection
  views through prepared paging now that the engine supports that path.
- Updated the TOML configuration version for write-queue settings while keeping
  the DecentDB write queue disabled by default.
- Updated roadmap, README, and ADR documentation to treat completed v2.x,
  metadata, typed exports, diagnostics, visualization, profiles, import
  transforms, saved queries, and editor work as shipped foundations rather than
  future wins.
- Revised table-editor, saved-query/project, and branch/snapshot ADRs around
  DecentDB v2.x query contracts, native types, and branch safety.
- Revised charting, Excel/Parquet export, and import-transform ADRs to match
  the implemented dependency and execution choices.
- Updated deferred menu commands for live database import, connection
  management, rerun import/export, and Parquet export so they remain visible
  but disabled until their accepted product/dependency contracts exist.
- Updated the TOML configuration version for persisted desktop window
  placement while keeping legacy configs loadable.
- Simplified the top command toolbar into a compact quick-action bar with New,
  Open, Import, and Commands entries while leaving full command access in the
  application menus and command palette.
- Updated native staging to prefer built artifacts from the local DecentDB path
  dependency before downloading release assets, so integration builds work
  against unpublished local DecentDB versions.
- Updated the README import documentation to align with the module-backed
  catalog, current supported formats, the future import-format backlog, and
  refreshed import roadmap.
- Refactored `DecentDbBridge` worker isolate into a `_BridgeWorkerState` class
  with dedicated handler methods for each operation (openDatabase, loadSchema,
  runQuery, fetchNextPage, cancelQuery, exportCsv).
- Reorganized test files with `group()` blocks for improved readability and
  navigation: `widget_test.dart`, `workspace_controller_test.dart`, and
  `workspace_shell_test.dart` now group tests by feature area.
- Added test fixture helpers (`_createController`, `_pumpShell`, `_tempDbPath`)
  to reduce boilerplate in widget and controller tests.
- Added coverage collection to CI pipeline (`flutter test --coverage` with
  Codecov upload) and improved CI cache key strategy.

### Fixed

- Fixed large SQLite imports freezing after completing the first table by
  wrapping each table's data copy in a savepoint. The previous implementation
  ran all table inserts in a single transaction, causing DecentDB's WAL to
  grow unbounded and stall on internal page allocation for subsequent tables.
  Each table's work is now committed independently via savepoint release,
  allowing WAL checkpointing between tables. Added a progress heartbeat
  between tables so the UI updates even when the first INSERT of a new table
  is slow.
- Fixed cancelled or failed imports leaving orphaned target database files
  (`.ddb`, `.ddb.wal`, `.ddb-shm`, `.ddb.coord`). All three import paths
  (SQLite, Excel, SQL dump) now clean up the target database and its
  sidecar files when the import is cancelled or fails and the target was
  newly created by the import.
- Stabilized Linux integration shell tests by centralizing app setup/teardown,
  unmounting the widget tree before controller disposal, and preventing
  intermittent `did not complete` failures.
- Removed unused `_requireDatabase` top-level function after worker refactor
  (database guard moved into `_BridgeWorkerState`).

### Noted (v2.8.0 features intentionally excluded from Decent Bench)

The following DecentDB v2.8.0 features are not exercised by Decent Bench and
are documented here for traceability:

- **Transparent Data Encryption (TDE)**: Decent Bench is a workbench app, not
  a security benchmark. TDE overhead measurement is out of scope.
- **Cross-process WAL coordination**: Decent Bench operates as a single-process
  embedded app. Process coordination diagnostics are surfaced as read-only
  metrics but not stress-tested across processes.
- **Browser/WASM and mobile artifacts**: Decent Bench is a desktop-only app.
  Browser and mobile parity hardening is owned by upstream DecentDB.
- **Prepared batch / repeated insert flow**: The Dart binding does not yet
  expose `prepared_batch` / `PreparedStatementBatch`. The bridge uses prepared
  statements per-row. Batch fast paths will be exercised when the Dart binding
  adds the API.
- **Benchmark profile labels** (`decentdb_balanced_durable`,
  `decentdb_low_memory_durable`, `decentdb_tuned_durable`,
  `duckdb_engine_default`): These are canonical labels for the DecentDB
  benchmark harness, not the workbench app. They are informational references
  only.

## [1.1.0] - 2026-04-21

### Added

- Added DecentDB native asset staging and improved native-library resolution so
  desktop builds and packaged runners can acquire and load the engine more
  reliably across environments.
- Added headless CLI import mode plus broader import detection for wrapped
  inputs, including additional archive handling and initial MS SQL Server
  backup (`.bak`) workflow scaffolding.
- Added `Tools -> View Log` to open the DecentDB-backed application log
  database from inside the workspace.

### Changed

- Expanded import workflow coverage in the app, docs, ADRs, and tests to cover
  the broader supported import scope and native/runtime packaging decisions.
- Improved SQLite import summaries to show richer validation detail, including
  imported object counts, per-table row totals, target file size, and WAL
  status after import finalization.

### Fixed

- Fixed SQLite import handling for high-precision timestamp text and mixed
  date-like columns so large real-world databases such as Navidrome import
  correctly.
- Fixed import finalization so successful imports checkpoint and flush their
  WAL state before completion, avoiding misleading tiny database files paired
  with large sidecar WAL files.
- Fixed import failure UX so failed imports stop the workflow, surface a clear
  blocking error dialog with summary and details, and no longer look like a
  successful completion.

## [1.0.0] - 2026-03-14

### Added

- Shipped the DecentDB-first desktop workspace with open/create flows for
  `.ddb` files, drag-and-drop entry, recent files, and cross-platform desktop
  runners.
- Added import workflows for delimited text, JSON and NDJSON, XML, HTML
  tables, Excel, SQLite, and MariaDB/MySQL-style `.sql` dumps, including ZIP
  and GZip wrapper routing where supported.
- Added the schema browser, multi-tab SQL editor, schema-aware autocomplete,
  snippets, formatting, best-effort query cancellation, and paged results
  browsing needed for the core query workflow.
- Added CSV export, TOML-backed app configuration and workspace persistence,
  native-library staging support, and desktop/headless CLI launch paths for
  import workflows.

### Changed

- Formalized `1.0.0` as the shipped MVP release and aligned application
  metadata, bundled theme compatibility ranges, and project documentation with
  that release line.

[unreleased]: https://github.com/sphildreth/decent-bench/compare/v3.0.0...HEAD
[3.0.0]: https://github.com/sphildreth/decent-bench/releases/tag/v3.0.0
[2.0.0]: https://github.com/sphildreth/decent-bench/releases/tag/v2.0.0
[1.1.0]: https://github.com/sphildreth/decent-bench/releases/tag/v1.1.0
[1.0.0]: https://github.com/sphildreth/decent-bench/releases/tag/v1.0.0
