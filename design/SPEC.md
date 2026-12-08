# Decent Bench — Product Specification (SPEC) v0.2

**Product:** Decent Bench  
**Type:** Cross-platform desktop SQL-style app (Flutter)  
**License:** Apache 2.0  
**Primary purpose:** Drag-and-drop import into **DecentDB**, then inspect
schema, run the pinned DecentDB SQL surface, and export shaped results.
**PRD reference:** `design/PRD.md`

**Pinned engine capability baseline:** DecentDB v2.x
**Release status:** `v1.0.0` is the shipped MVP release for the scope in this
document. References to "Phase 1" remain as historical delivery context.

---

## 0. Terminology

- **DecentDB**: The target embedded database format used by Decent Bench
  workspaces.
- **Import source**: A file or external database used only as input to create
  or load data into DecentDB.
- **Wizard**: The guided flow launched on drag-and-drop of a non-DecentDB file
  to configure import.
- **Workspace**: An open DecentDB file plus UI state, such as tabs, recent
  objects, and per-tab query state.
- **Schema browser**: UI for catalog discovery such as tables, views, columns,
  indexes, triggers, and constraints.
- **Cursor**: A query handle returned by the DecentDB binding that allows page-
  based retrieval of results without full materialization.

---

## 1. Scope

This document distinguishes between:

- **Phase 1 implementation slice**: the smallest useful, runnable slice that
  should land first
- **MVP scope**: the shipped product scope for `v1.0.0`
- **Next**: explicitly deferred beyond the shipped MVP

If a feature appears in multiple documents and the scope differs, this SPEC is
the source of truth for implementation scope.

### 1.1 Phase 1 implementation slice

Phase 1 exists to reduce delivery risk and establish a runnable architecture.
It should include only:

- Open an existing DecentDB file
- Create a new DecentDB file
- Load schema browser metadata for tables and columns
- Single query editor tab
- Run and cancel a query
- Paged/streamed results grid
- CSV export from query results
- Minimal TOML configuration
- Runnable desktop scaffold with tests and CI hooks

Phase 1 intentionally excludes import wizard work, autocomplete, snippets,
formatter, JSON/Parquet/Excel export, and multi-tab editing.

### 1.2 MVP shipped in `v1.0.0` (must-haves)

#### Entry + workflow
- Drag-and-drop a file onto the app window:
  - If DecentDB, open immediately
  - Otherwise, launch Import Wizard based on file type
- Desktop launch may also accept `dbench --import <path>` to open the matching
  import wizard on startup for a supported import source
- Single-file drop for MVP
- If multiple files are dropped, import the first and show a warning dialog

#### Imports
- Excel (`.xls`, `.xlsx`)
- SQLite (`.db`, `.sqlite`, `.sqlite3`)
- MariaDB/MySQL-style `.sql` dump (**MVP-lite**; common `CREATE TABLE` +
  `INSERT` patterns)
- Additional module-backed imports now include clipboard tables, fixed-width
  text, JSON log streams, common web/app log templates, Markdown tables,
  SpreadsheetML, XZ wrappers, ODS, PostgreSQL plain dump expansion, and HAR.
  These follow the same preview, type override, background execution, and
  warning contracts as the original import wizard paths.
- Import transforms before commit:
  - Rename columns
  - Type overrides
- Computed columns are supported for generic imports (ADR-0033), along with
  row-local filters, defaults, and dedup plans

#### Schema browser
- Must reflect the supported DecentDB object kinds for the pinned DecentDB
  version used by Decent Bench
- MVP object classes:
  - tables
  - views
  - temp tables/views
  - columns
  - indexes, including rich index metadata
  - constraints/triggers from rich schema snapshot metadata
  - generated-column metadata from rich schema snapshot metadata
- Unsupported object kinds must degrade gracefully and must not block the rest
  of schema browsing

#### SQL experience
- Multi-tab editor with per-tab results panes
- Keyboard navigation between tabs and focus between editor/results
- Run/stop query with best-effort cancellation
- Execute the full SQL surface documented by the pinned DecentDB engine
  reference, even when dedicated UI affordances for some engine features arrive
  later
- Schema-aware autocomplete
- Autocomplete suggestions should appear inside the editor surface and accept
  with `Tab` instead of rendering in a detached tray below the editor
- User-editable snippets
- Deterministic SQL formatter

#### Results + export
- Virtualized/paginated results grid
- Export query results:
  - CSV (**required for MVP**)
- JSON, Parquet, and Excel exports are **Next**

#### Config
- TOML configuration file stored locally
- Desktop `Options / Preferences` dialog reads from and writes to the TOML
  application configuration file for editor, export, layout, shortcut, and
  snippet settings

#### Engineering governance
- ADRs from day one using the provided template and README policy

### 1.3 Out of scope for SPEC v0.2

- Postgres custom-format backup import
- Plain Postgres import unless later added by ADR and PRD/SPEC update
- Multi-workspace support
- Collaboration features
- Full migration tooling beyond the ADR-0037 official legacy-file upgrade
  wrapper
- External databases as first-class query targets
- ERD designer/schema modeling workflows
- Query plan visualizer
- Stored procedure workflow tooling
- Script orchestration engine

The read-only ERD viewer is intentionally not classified as an ERD designer.
ADR-0035 accepts it as a post-`v1.0.0` scope expansion for schema discovery,
navigation, table-preview loading, and PNG/JPG image export; the implementation
must remain read-only and must not create, edit, or drop schema objects.

---

## 2. Product architecture (high level)

Decent Bench is composed of:

1. **UI shell (Flutter)** — windowing, navigation, tabs, dialogs, wizards
2. **DecentDB binding adapter** — Dart-side wrapper over the upstream DecentDB
   Dart FFI bindings
3. **Import pipeline** — parsers/connectors + transform planner + bulk load
4. **Export pipeline** — cursor/grid data source to exporters
5. **Workspace state** — current database, tabs, results, recent files
6. **Config + secrets** — TOML config + OS secure credential storage
7. **ADR process** — decision records for long-lived technical choices

The architecture must preserve these invariants:

- no heavy work on the UI thread
- no default full-result materialization
- cancellation is best-effort but UI responsiveness is mandatory
- imports and exports must run as jobs with explicit status and error reporting

---

## 3. Repository layout (proposed)

```text
/apps/decent-bench/
  /lib/
    /app/                    # app shell, routing, theming, composition root
    /features/
      /workspace/
      /import_wizard/
      /schema_browser/
      /sql_editor/
      /results_grid/
      /export/
      /settings/
    /shared/                 # shared widgets, utilities, abstractions
  /native/                   # native DecentDB artifacts or packaging helpers
/design/
  /adr/
    README.md
    0000-template.md
    0001-...
  PRD.md
  SPEC.md
```

### 3.1 Code-organization guidance

Feature folders should avoid mixing UI and orchestration logic in the same file.
As implementation grows, each complex feature should separate:

- presentation/widgets
- controllers/view models/state
- domain models/contracts
- infrastructure adapters where needed

This is guidance rather than a mandated folder taxonomy, but the separation of
concerns is required.

---

## 4. Core UX flows

### 4.1 Drag-and-drop handler (MVP)

**Trigger:** user drops a file onto the main window.

**Detection rules (MVP):**
- Extension-based detection:
  - DecentDB: `.ddb`
  - Excel: `.xls`, `.xlsx`
  - SQLite: `.db`, `.sqlite`, `.sqlite3`
  - SQL dump: `.sql`
- Lightweight signature checks may be added where safe, but extension-based
  detection is acceptable for MVP
- If extension is unrecognized:
  - Show an "Unknown file type" wizard/screen with supported types guidance

**Behavior:**
- If DecentDB:
  - Open workspace
  - Load schema browser immediately
  - If open fails with an unsupported legacy DecentDB format-version error,
    offer the ADR-0060 guided in-place upgrade:
    - copy the source to a temporary destination and run the official
      `decentdb-migrate --source <old> --dest <new>` tool
    - move the original to `<name>.ddb.v13.bak` and carry the `.wal` /
      `.sync-journal` sidecars alongside it (the `.coord` sidecar is excluded
      so the engine rebuilds coordination state)
    - atomically swap the migrated file into place, restoring the backup if
      any step fails
    - open the upgraded file; the backup is never deleted automatically
- Otherwise:
  - Launch import wizard with source file preselected
- If launched with `--import <path>`:
  - detect the source type using the same file-kind rules as drag-and-drop
  - open the matching import wizard after app initialization completes
  - show a clear notice when the supplied path is missing or not an importable
    source type

### 4.1a Headless CLI import mode (v1.0.0+)

Decent Bench also ships a headless import CLI mode that runs without the
desktop UI:

- `dbench --in <source-path> --out <target.ddb>` runs a headless import
  using inferred defaults
- `dbench --in <source-path> --out <target.ddb> --plan <plan.json>` runs
  a headless import with explicit import options from a versioned JSON plan
  file (see `design/HEADLESS_IMPORT_PLAN_DETAILS.md`)
- `dbench --silent` suppresses non-error console output in headless mode
- `dbench query --database <db> (--sql <text> | --sql-file <path>)` runs a
  headless SQL query and exports or streams its results
  (`--format csv|json|ndjson|excel`, `--out <path|->`, `--limit`). File
  destinations reuse the GUI export writers; `--out -` streams paged rows.
  See ADR-0072.

This mode is governed by ADR-0022 and ADR-0072 and is intended for scripting
and batch workflows. It is a shipped v1.0.0 feature and is not considered
experimental.

**Multi-drop:**
- If more than one file is dropped:
  - take the first
  - show warning: "MVP supports importing one file at a time."

### 4.2 Import wizard common structure

Wizard steps:

1. **Source selection**  
   Pre-filled from drag-and-drop when applicable.
2. **Target selection**  
   Create new DecentDB file or choose existing DecentDB file.
3. **Preview**  
   Show inferred schema and sample rows.
4. **Transforms**
   - Rename columns
   - Adjust types to DecentDB native types
5. **Import execution**
   - progress
   - cancel when feasible
6. **Summary**
   - rows imported
   - errors and warnings
   - actions: "Open table" / "Run a query"

### 4.2a Import and export recipes (post-1.0)

Recipes make repeatable imports and exports one action:

- A recipe is a versioned JSON document that records the source format and
  options, table/column/type/transform selections, target path, and validation
  fingerprints. Export recipes record the SQL, format, options, and destination.
- `Import > Re-run Last Import` and `Export > Re-run Last Export` are enabled
  only when a stored recipe validates. Re-running never silently overwrites an
  existing target or destination; the confirmation dialog names the path.
- Recipes live in a per-workspace `recipe-library.json` next to the workspace
  state file, and a single recipe can be exported to or imported from a
  standalone JSON file that the headless CLI also accepts.
- The first slice covers generic module imports. SQLite, Excel, and SQL-dump
  wizards keep their existing flow until they return a serialized request.

See ADR-0068.

### 4.2b Multi-file batch import

- Dropping or selecting multiple files (or a folder) starts one batch job
  instead of importing the first file and warning about the rest.
- Items run sequentially into the open database. Each item reports pending,
  running, succeeded, failed, cancelled, or "needs wizard".
- One item failing never aborts the remaining queue. Cancel stops after the
  active item reaches a safe point, rolls it back, and marks the rest cancelled.
- The result dialog lists per-file rows and offers the wizard for formats the
  batch cannot run automatically.

See ADR-0069.

### 4.2c Safe import preview (dry run and sandbox)

- The import wizard offers a dry run that executes the same import against a
  temporary DecentDB file, then reports planned tables, row counts, warnings,
  and name conflicts with the open database.
- The dry run never writes to the user's database. Apply re-runs the same
  request against the real target; discard deletes the sandbox.
- Branch-backed sandboxing is deferred: the bridge exposes branch diff/merge and
  single-statement branch writes, but no branch-targeted streaming import
  (ADR-0071).

### 4.2d Schema and table data diff

- `Tools > Compare Tables...` compares two tables in the open database.
- Schema comparison reports added/removed/changed columns, type/nullability/
  default/generated changes, index changes, and check/foreign-key changes.
- Data comparison pages both sides in lockstep by primary key (or `rowid` when
  there is no key), reports counts and a bounded sample of differing rows, and
  never materializes a table. Diffs are read-only and are not persisted.

See ADR-0070.

### 4.2e Saved query parameter sets

- The SQL editor's typed parameter panel is the query form: it shows a field per
  declared parameter, a saved-set picker, save/delete actions, and a Run button.
- A parameter set is a named positional JSON array stored in the workspace
  saved-query library (`[[parameter_sets]]`), beside saved reports.
- Saving and applying validate value count, required/nullable positions, and
  declared types, and report the offending parameter by name.
- See ADR-0074.

### 4.2f Provenance and audit

- Successful imports record source path, source size/header hash, format,
  target tables and row counts, warnings, and transform summary in a bounded
  per-workspace log.
- Successful mutating SQL records the statement, affected-row count, and
  extracted target tables.
- `Tools > Provenance & Audit...` shows the newest events and, for a selected
  table, the provenance events, saved queries, and open tabs that reference it.
- The log is local, capped at 500 events, user-clearable, and never synced.
- See ADR-0075.

### 4.2g Global database search

- `Tools > Search Database...` searches values across explicitly selected tables
  and views.
- Each table is scanned with a parameterized, `LIMIT`-bounded query; binary and
  spatial columns are skipped; results stream in batches and can be stopped
  between tables.
- A hit opens a new query tab at the matching row (`rowid` for tables, a bounded
  preview for views).
- See ADR-0076.

### 4.2h Schema evolution and migrations

- `Tools > Schema Evolution...` records the current schema as a version and
  plans migration DDL from a recorded baseline to the current schema.
- Plans are review-only: copy the SQL or open it in the SQL editor; nothing is
  applied automatically. Destructive statements are flagged.
- Unsupported engine changes (PK/FK type changes, CHECK-heavy tables,
  triggers, unrenderable indexes) are warnings, not emitted SQL.
- See ADR-0080.

### 4.2i Query workflows

- `Tools > Query Workflows...` records a named, ordered sequence of tab steps
  (SQL + parameters + title only) and replays it sequentially.
- Replay shows per-step progress, stops between steps, and stops on the first
  failure with the failing step named.
- Workflows live per workspace beside the workspace state.
- See ADR-0081.

### 4.2j Incremental imports

- Importing into an existing table supports `append`, `replace`, `ignore`, and
  `upsert`; upsert requires explicit key columns.
- The summary reports processed, inserted, updated, and skipped rows per table.
- Replace is destructive and is confirmed by the normal target/preview flow.
- See ADR-0079.

### 4.2k Advanced transforms and presets

- Computed columns support regex extract/replace, split/join, lookup, JSON
  value mapping, and date presets, in addition to the base expression
  functions.
- A complete transform plan (filters, defaults, computed columns,
  deduplication, masking) can be saved as a user-level preset.
- See ADR-0077.

### 4.2l Data masking

- One masking rule set (redact, hash, pseudonymize, partial, email, name,
  phone) is shared by import and export.
- Import masking runs after computed columns and before writes; export masking
  is applied inside the export query.
- Masking is irreversible, preserves `NULL`, and is reported in the preview,
  export status, and provenance.
- See ADR-0078.

### 4.2m Query contract tests

- A versioned suite describes column, type, row-count, sample-value, and
  elapsed-time assertions for saved SQL.
- `dbench contract --database <db> --suite <file> [--json]` runs the suite and
  emits machine-readable results (exit 0 pass, 1 failure, 2 usage/suite error).
- See ADR-0082.

### 4.2n Import lineage

- `Tools > Import Lineage...` renders a read-only source → format → transform →
  target graph for a recorded import recipe, using provenance row counts where
  available.
- See BEN-81.

### 4.2o SQL linting

- The SQL editor shows advisory issues for missing WHERE on mutations,
  `SELECT *`, table scans without a WHERE, quoted/literal coercion, and joins
  on unindexed columns (when schema index metadata is available).
- Lints never block execution and are not persisted.

### 4.2p Maintenance and health

- `Tools > Maintenance & Health...` reports file/WAL/SHM sizes, integrity,
  engine/native context, and workspace sidecars, runs `ANALYZE` behind a
  confirmation, deletes stale sidecars, and provides the supported
  `decentdb vacuum` command for explicit compaction.
- See ADR-0083.

### 4.2q Schema documentation

- `Tools > Generate Schema Docs...` produces deterministic Markdown or
  standalone HTML with optional bounded sample rows.

### 4.2r Workspace organization

- Sessions capture tabs, templates apply a saved set, bookmarks point at a
  query or table, and collections group saved queries.
- Portable JSON snapshots contain no absolute paths; import merges by id.
- See ADR-0086.

### 4.2s Query workload analysis

- `Tools > Query Workload...` summarizes frequent/slow/failing queries, unused
  tables, advisory index hints, and elapsed-time trends from bounded history.

### 4.2t Profiling history

- `Tools > Profiling History...` records bounded quality snapshots and shows
  row-count, null-percentage, and schema-drift trends.
- See ADR-0084.

### 4.2u Onboarding and offline reference

- `Help > Onboarding & Samples` walks the first import → query → export loop
  with bundled synthetic CSV samples.
- Help includes an offline DecentDB SQL quick reference and a searchable
  shortcut trainer. The Execution Plan tab offers an **Explain** summary.

### 4.2v Query performance baselines

- `Tools > Performance Baselines...` records environment-aware timings and
  compares current measurements with tolerance bands.
- See ADR-0085.

### 4.3 SQL editor and results tabs

Each tab owns:

- SQL text buffer
- execution state
- result data source metadata
- execution-plan metadata derived from `EXPLAIN` when available
- error panel state
- export state for the active result set

When a real workspace is auto-reopened from the recent-files list during app
startup, the shell should rerun the most recent saved query for that workspace
so the results area is populated immediately. If there is no saved query
history, the shell should run a first-table preview query that visibly
populates the results pane.

Keyboard requirements:

- `Ctrl/Cmd+Enter`: execute
- `Ctrl/Cmd+Tab`: next tab
- `Ctrl/Cmd+Shift+Tab`: previous tab
- `Tab` / `Shift+Tab`: move focus between editor and results controls

Per-tab history is optional for MVP.

### 4.4 Schema browser

The schema browser must be backed by DecentDB metadata queries or APIs and must
not hardcode schema assumptions beyond the pinned engine version.

Selecting an object shows details such as:

- definition text where available
- columns and types
- constraints
- indexes
- triggers
- generated-column metadata and temp-object details

Search/filter should be responsive and operate on an in-memory metadata model
derived from the latest loaded schema snapshot.

### 4.4a Read-only ERD viewer

The ERD viewer is a schema-navigation surface generated from foreign-key
metadata in the latest loaded `SchemaSnapshot`.

Required behavior:

- derive table nodes and FK edges from in-memory schema metadata
- exclude views from the first implementation unless a separate view-overlay
  design is accepted
- remain read-only; no schema editing, modeling, migration, or DDL mutation
- integrate as a non-modal tab/mode in the upper-left navigation pane alongside
  the schema explorer, preserving the ADR-0010 2x2 shell
- double-clicking a table node selects that table in schema navigation, opens or
  activates a top-X table-preview query, and loads the first page of results when
  a database is open
- group FK column pairs into deterministic relationship edges, using upstream FK
  constraint identity when available and synthetic same-table-pair grouping when
  not available
- render missing referenced tables as non-editable warning placeholder nodes
- support search, zoom, zoom-to-fit, selected-table focus, isolated-table
  visibility, and keyboard focus traversal
- export the full diagram or visible viewport as PNG or JPG/JPEG
- enforce conservative raster export size limits before allocating image canvases

The initial implementation should use a simple deterministic Flutter-native
layout. It should avoid a third-party diagram/layout dependency unless the custom
layout timebox proves insufficient and a separate dependency review and ADR
accept the package.

### 4.5 Export flow

- Export action is initiated from the results pane
- User chooses format
- User configures format-specific options
- User chooses destination path
- Export runs as a background job with progress and error reporting

For MVP, only CSV is required to be implemented.

---

## 5. DecentDB integration

### 5.1 Binding strategy

The binding strategy is governed by `design/adr/0001-decentdb-flutter-binding-
strategy.md`.

**Normative decision:** Decent Bench uses the **upstream DecentDB Dart FFI
bindings** as the supported integration mechanism.

This SPEC must not be interpreted as requiring a custom C shim or an
alternative binding layer for MVP. If the upstream bindings prove insufficient,
that gap must be addressed through:
1. an ADR update or new ADR
2. an implementation plan update
3. corresponding PRD/SPEC changes if scope changes

### 5.2 Local adapter layer

Although the upstream bindings are the integration mechanism, the app should
still define a local Dart-side adapter/service boundary so UI and feature code
do not depend directly on raw binding calls.

That adapter must encapsulate at least:

- open/close DB
- execute SQL
- open query cursor
- fetch next page
- close cursor
- cancellation request
- schema introspection
- structured error mapping

### 5.3 Required API surface

The effective minimum capabilities required from the adapter and underlying
bindings are:

- open/close DB by file path
- execute arbitrary SQL statements supported by the pinned engine version
- bind positional parameters
- query SQL with page-based retrieval
- schema introspection across supported object kinds
- best-effort cancellation
- structured error reporting where available

### 5.4 Pinned SQL capability baseline

The pinned DecentDB compatibility line (`v2.x`) and its official SQL reference are the
normative source of truth for SQL capability in Decent Bench.

For the pinned engine version, Decent Bench should preserve support for the
documented categories below rather than introducing an app-specific reduced SQL
subset:

- DDL: tables, temp tables/views, indexes, view lifecycle, trigger lifecycle,
  generated columns, and supported constraints
- DML: `INSERT`, `SELECT`, `UPDATE`, `DELETE`, `ANALYZE`
- Query features: `WHERE`, scalar functions, common table expressions
  including recursive CTEs, set operations, joins, aggregate functions, window
  functions, transactions, `EXPLAIN`, `EXPLAIN ANALYZE`, table-valued
  functions, and positional parameters

If the pinned engine reference documents a limitation or unsupported feature,
that behavior should be treated as an engine limitation rather than papered
over by Decent Bench documentation.

### 5.5 Threading model

All heavy work must be off the UI thread.

Background execution is required for:

- query execution
- cursor paging
- imports
- exports
- large metadata loads

Implementation may use Dart isolates, native background threads, or both,
depending on the behavior of the upstream bindings and the surrounding adapter.

---

## 6. Query execution and paging contract

The paging model is governed by
`design/adr/0002-results-paging-and-streaming-contract.md`. Until superseded,
this SPEC adopts the cursor-based paging model described there.

### 6.1 Contract

Query execution uses this lifecycle:

1. `queryOpen(sql, options) -> cursor`
2. Repeatedly call
   - `queryNext(cursor, pageSize) -> page`
3. Finish with
   - `queryClose(cursor)`

A page contains:

- column metadata
- row batch
- `done` flag
- optional warnings

### 6.2 Result materialization rule

The application must never load the entire result set into memory by default.

Allowed:
- keeping recent pages in memory for smooth scrolling
- holding export buffers in bounded chunks
- retaining prior successful result metadata for the current tab

Not allowed:
- converting an unbounded query result into an in-memory list before display
- exporting by first materializing the full result set in app memory

Retention is bounded by `max_loaded_result_rows` (default `100000`, see
`design/adr/0065-bounded-result-retention.md`). When the cap is reached the
tab stops paging, releases the cursor, and surfaces "Row limit reached" with an
explanation; it never grows the retained list without bound.

### 6.3 Page size

- Default page size is configurable in TOML
- Initial default target: `1000`
- UI may adapt page size later, but fixed-size paging is acceptable for MVP

### 6.4 Execution state machine

Each query tab must implement the following states:

- **idle**: no active execution
- **running**: query is open and pages may still arrive
- **cancelling**: user requested stop; no new user-initiated paging allowed
- **completed**: query finished successfully
- **failed**: query failed
- **cancelled**: query stopped before completion

State requirements:

- `idle -> running` on execute
- `running -> completed` when final page arrives and cursor closes
- `running -> failed` on execution or paging error
- `running -> cancelling` on user stop
- `cancelling -> cancelled` once cursor is closed or the run is abandoned safely
- `cancelling -> failed` if termination surfaces an actionable error
- A new execute action may start from `completed`, `failed`, or `cancelled`
- A new execute action from `cancelling` is not allowed until cleanup completes

### 6.5 Partial-result behavior

If cancellation occurs after one or more pages have been received:

- already received rows may remain visible
- the tab must clearly indicate that the result is partial/cancelled
- partial results must not be mislabeled as complete

### 6.6 Stale event handling

Pages, warnings, and errors from an older execution must be ignored once a newer
execution has started for the same tab. Each execution should have a unique run
identifier at the controller/state level.

### 6.7 Error model

Errors should map into a UI-safe structure containing:

- message
- engine code, if available
- SQL location, if available
- whether the error occurred during open, paging, cancellation, or close

The UI must allow copying error details.

---

## 7. Import specifications

### 7.1 Type-system rules

- Always map to DecentDB native types
- Wizard performs inference, but user may override
- When uncertain, prefer a safe textual representation unless a more specific
  mapping is clearly valid
- Mapping decisions should be visible in the summary step

### 7.2 Excel import

Capabilities:

- choose workbook
- choose sheet(s)
- header row on/off
- type inference with override
- preview sample rows
- import into target table(s)
- accept `.xlsx` directly and normalize legacy `.xls` or parser-rejected
  workbooks through local background conversion when a compatible office CLI is
  available

Edge cases:

- empty columns
- mixed-type columns
- large sheets requiring streaming reads
- date/time columns requiring explicit mapping behavior
- legacy `.xls` workbooks must either import through temporary local conversion
  or fail with a clear dependency message
- `.xlsx` workbooks that the direct parser rejects may be retried through the
  same temporary normalization path
- formula columns on normal row-oriented sheets are imported as formula text
  with warnings; formula evaluation remains deferred (computed columns are
  supported for generic imports, see ADR-0033)
- aggregate-only summary sheets may be imported as read-only views when their
  formulas can be translated against selected workbook dependencies; otherwise
  they fall back to table import with warnings

### 7.3 SQLite import

Capabilities:

- choose SQLite file
- list and select tables
- copy schema and data
- map SQLite affinities to DecentDB types
- preserve column defaults, stored generated columns, and table/column `CHECK`
  constraints
- preserve single-column foreign keys plus `ON DELETE` / `ON UPDATE` actions
- preserve SQLite BTREE indexes that DecentDB supports, including multi-column,
  partial, and supported expression indexes

Edge cases:

- `STRICT` tables
- `WITHOUT ROWID` tables
- `BLOB` handling
- nullability inference
- SQLite virtual generated columns are imported as regular value columns with
  warnings because DecentDB currently supports stored generated columns

### 7.4 SQL dump import (MariaDB/MySQL style plus PostgreSQL plain dumps)

MVP-lite parsing scope:

- `CREATE TABLE`
- `INSERT INTO`
- PostgreSQL plain dump `COPY FROM stdin`
- common scalar types
- unsupported statements may be skipped with warnings

Wizard requirements:

- encoding detect/override
- preview parsed schema
- preview sample rows
- skipped statement count in summary

### 7.5 Import transaction and failure behavior

Imports should be transactional where practical.

Minimum behavior:

- a failed import must not leave the target table in an ambiguous half-finished
  state without surfacing that fact to the user
- summary must distinguish:
  - succeeded
  - partially succeeded with warnings
  - failed and rolled back
  - failed with manual cleanup required

### 7.6 Import jobs

Imports are background jobs with explicit state:

- queued
- running
- cancelling
- completed
- failed
- cancelled

---

## 8. Transform specifications

### 8.1 Rename columns

- UI for renaming before commit
- unique-name enforcement
- collision warnings
- resulting names shown in preview

### 8.2 Type overrides

- per-column type dropdown limited to DecentDB native types
- invalid coercions must be validated before commit where possible
- optional coercion-to-null behavior may be added, but if supported it must be
  surfaced in the summary with counts

### 8.3 Computed columns

Computed columns are implemented for generic imports (ADR-0033) and are not
required acceptance criteria for the original `v0.2` scope.

---

## 9. Autocomplete, snippets, and formatter

These remain in MVP scope but are lower implementation priority than the Phase 1
slice.

### 9.1 Schema-aware autocomplete

Sources:

- schema metadata cache
- full pinned-engine DecentDB keywords/functions/operator list

Context-aware behavior should support at least:

- after `FROM` -> tables/views
- after alias + `.` -> columns
- function suggestion contexts

Autocomplete coverage should track the pinned engine reference for SQL keywords,
DDL/DML verbs, joins, CTEs, scalar functions, aggregate functions, window
functions, table-valued functions, transaction keywords, and `EXPLAIN`
variants.

### 9.2 Snippets

- snippet store in TOML config or a separate TOML file
- include sensible defaults
- user-editable
- insertion may be via picker, shortcut, or token expansion

### 9.3 SQL formatter

- deterministic formatting
- format selection or whole document
- preserve comments and string literals
- formatter dependency must be Apache-compatible

---

## 10. Results grid specification

### 10.1 Behavior

- virtualized scrolling
- responsive selection
- copy support for:
  - cell
  - row(s)
  - selection as TSV/CSV to clipboard
  - cell as SQL `WHERE`, `INSERT`, JSON, or Markdown
- page-local find, filter/exclude by value, sort, and conditional formatting
  that never materialize the full result set or rewrite the query
- column resize; reorder remains optional unless later promoted by issue or ADR

Page-local tools are view-only. The query remains the source of truth and the
active filter/sort is shown as a removable chip.

### 10.2 Pagination UI

Show at minimum:

- rows fetched
- whether completion is known
- current page size
- running/cancelling/completed/cancelled status

Loading more may be automatic on scroll threshold, manual, or hybrid.

### 10.3 Empty, loading, and error states

The grid/results pane must support:

- loading state without visual jank
- zero-row state
- error panel with message and details
- partial-result state after cancellation

---

## 11. Export specifications

### 11.1 MVP export

CSV is the only required MVP export format.

CSV options:

- delimiter
- quote behavior
- include headers

### 11.2 Deferred exports (v2.0.0)

The following were deferred beyond the shipped `v1.0.0` MVP but have been implemented in subsequent releases:

- **JSON** — Implemented in v2.0.0 with paged execution and schema fingerprints
- **Excel (.xlsx)** — Implemented in v2.0.0 with minimal Office Open XML writer
- **Parquet** — Not implemented. No Apache-compatible Dart or FFI writer has
  been selected and validated; the menu item reports the feature as blocked
  and no `.parquet` file is produced (see ADR-0031 and ADR-0056).

### 11.3 Deferred exports (future)

The following remain deferred and are tracked as future enhancements:

- Parquet import
- Excel formula generation, pivot tables, charts, workbook styling
- Multi-workspace support (multiple `.ddb` files open simultaneously)
- Advanced query features beyond pinned-engine SQL surface

If implemented early, they must be treated as optional stretch work, not as MVP
acceptance blockers.

### 11.3 Export execution model

Exports must consume query pages/cursor data in the background and must not
require full preloading of the entire result set into memory.

Export jobs must surface:

- progress when possible
- warnings
- completion state
- destination path
- actionable failure details

---

## 12. Configuration and secrets

### 12.1 TOML config

Config location must follow OS-standard application config directories.

Config should include:

- recent files
- default page size
- max interactive rows guard
- editor settings
- snippets
- export defaults
- desktop window placement, including size, state, and monitor/display
  restoration where the host platform allows it

### 12.2 Workspace state vs user config

The implementation must distinguish between:

- **user config**: global preferences and defaults
- **workspace state**: open-file-specific UI state

Desktop window placement is user config. It is not tied to a specific DecentDB
workspace file.

They may be stored separately even if both use TOML.

### 12.3 Secrets storage

For any future external connection support:

- macOS: Keychain
- Windows: Credential Manager
- Linux: libsecret/gnome-keyring where available

Any fallback strategy requires an ADR before implementation.

### 12.4 Config versioning

Config format must include a schema version or migration mechanism before the
format is considered stable.

The current TOML config format includes `config_version`, and workspace-state
storage includes an independent schema version for file-specific UI state.

---

## 13. Testing and quality

### 13.0 Data quality suite

The `Data quality, profiling, and validation suite` follows the ADR contracts in
`design/adr/0046-data-quality-persistence-and-project-contract.md`,
`design/adr/0047-data-quality-execution-and-paging-contract.md`, and
`design/adr/0048-data-quality-report-privacy-contract.md`.

The workspace exposes a first-class Quality pane and Tools menu commands for
running profile-driven quality scans, managing validation profiles, inspecting
paged violation rows, and exporting Markdown, HTML, or JSON quality reports.
Import summaries can launch a quality run immediately after a successful import,
and query-result targets are profiled through temporary DecentDB tables. The
headless CLI exposes the same workflow through `dbench quality`.

### 13.1 Minimum automated tests

Unit tests:

- config parsing
- query state transitions
- paging controller logic
- import type inference
- export option validation

Integration tests:

- open DecentDB
- execute `SELECT 1`
- page through a multi-page result
- cancel a query
- load schema metadata

### 13.1.1 Phase 1 representative engine smoke-test matrix

The Phase 1 smoke suite should validate a representative slice of the pinned
DecentDB `v2.x` SQL surface. It is not a full compatibility suite, but it
must cover each major engine category that the app intends to preserve.

| Area | Representative operation | Minimum assertion |
|---|---|---|
| Parameters + paging | Create a table, insert/query with `$1`/`$2`, fetch via paged cursor | Parameter binding works and paged retrieval returns expected rows |
| Views + indexes | `CREATE VIEW`, `CREATE INDEX`, query the view, inspect schema metadata | SQL executes successfully and adapter metadata does not regress |
| Recursive CTEs | `WITH RECURSIVE` sequence or hierarchy query | Recursive result set is correct and cancellable through the normal query path |
| Constraints + generated columns | `CHECK`, `UNIQUE`, `DEFAULT`, `GENERATED ALWAYS AS ... STORED` | Valid rows succeed, invalid rows fail, generated values persist correctly |
| Window + aggregate functions | `ROW_NUMBER() OVER (...)` plus grouped aggregates | Result ordering and aggregate values match expectations |
| Table-valued JSON functions | `json_each(...)` and `json_tree(...)` in `FROM` | Returned row shape and representative values match expectations |
| Transactions + savepoints | `BEGIN`, `SAVEPOINT`, `ROLLBACK TO SAVEPOINT`, `COMMIT` | Only committed rows remain visible after rollback paths |
| Triggers + temp objects | `CREATE TRIGGER`, `CREATE TEMP TABLE/VIEW`, run trigger-producing DML | Trigger side effects occur and temp objects remain connection-scoped |
| Planner introspection | `EXPLAIN` and `EXPLAIN ANALYZE` on representative queries | Non-empty plan output is returned without UI hangs |
| Statistics collection | `ANALYZE table_name` outside explicit transaction | Command succeeds and leaves the database usable for subsequent queries |

UI/integration tests:

- open workspace
- run query and display results
- export CSV
- drag-and-drop launches import flow once implemented

### 13.2 Performance-sensitive checks

The project should maintain reproducible scenarios for:

- opening a DB with many tables
- scrolling a large paged result set
- exporting large result sets without UI stalls

Exact performance gates may mature over time, but regressions in responsiveness
are release-blocking.

### 13.3 Validation commands

When the app scaffold exists, expected validation commands are:

- `flutter analyze`
- `flutter test`
- `flutter test integration_test`

CI should run these as soon as the project becomes runnable.

---

## 14. Packaging and distribution

- Bundle required DecentDB native libraries with desktop builds
- Ensure deterministic library discovery at app startup
- Runtime discovery order is:
  1. Bundled with the app (platform-specific location)
  2. System library paths (`/usr/local/lib/`, `~/.local/lib/`), or
     packaged staging output for development
- The desktop packaging flow may stage the DecentDB native library into the
  generated bundle through a repeatable helper script
- Keep packaging aligned with the upstream binding strategy from ADR-0001
- Signing/notarization and final installer formats may be staged after MVP, but
  packaging must not require manual developer-only steps for normal app startup

---

## 15. ADR and document consistency rules

To reduce scope drift:

1. `design/SPEC.md` is the implementation scope source of truth
2. `design/PRD.md` describes product intent and user value
3. Accepted ADRs govern architectural decisions
4. If an accepted ADR changes implementation expectations, the SPEC must be
   updated in the same change or immediately afterward
5. If scope changes materially, update both PRD and SPEC

---

## 16. Acceptance criteria

### 16.1 Phase 1 acceptance

A contributor can:

1. launch a runnable Flutter desktop app
2. open or create a DecentDB file
3. see tables and columns in the schema browser
4. run representative pinned-engine SQL statements in a single tab
5. receive paged results without full materialization
6. cancel a running query and recover the UI
7. export visible query results to CSV
8. pass the Phase 1 representative engine smoke-test matrix
9. run analyzer and tests successfully

### 16.2 `v1.0.0` MVP acceptance

A user can:

1. drag and drop a DecentDB file and open it
2. drag and drop an Excel, SQLite, or supported `.sql` dump file and enter the
   import wizard
3. import Excel with sheet selection, headers option, and type overrides
4. import SQLite with table selection
5. import at least one MariaDB/MySQL-style `.sql` dump successfully
6. rename columns and adjust target types before import
7. inspect supported schema objects in the schema browser
8. use multi-tab query editing with paired results panes
9. run and cancel queries in a responsive UI
10. use schema-aware autocomplete, snippets, and formatting
11. export query results to CSV
12. complete the above without noticeable UI hangs in normal desktop use
