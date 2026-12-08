## Headless query and export CLI contract

**Date:** 2026-12-08
**Status:** Accepted

### Decision

`dbench` gains a headless query/export mode alongside the existing headless
import and quality modes:

```text
dbench query --in <db> (--sql <text> | --sql-file <path>)
             [--param <json>]... [--format csv|json|ndjson|excel]
             [--out <path>|-] [--delimiter <c>] [--no-headers]
             [--json-metadata|--no-json-metadata] [--pretty]
             [--limit <n>] [--silent]
```

- **Streaming:** results are read through the paged cursor API and written
  incrementally. `--out -` streams to stdout. No full result set is
  materialized.
- **Formats:** for a file destination, `csv`, `json`, `ndjson`, and `excel`
  reuse the existing `ExportGateway` writers (the same code the GUI uses). The
  gateway export actions require a filesystem path, so `--out -` uses a small
  paged writer that emits the same CSV/NDJSON bytes from `runQuery` +
  `fetchNextPage`; `excel` therefore requires a file destination. `parquet` is
  rejected with the existing blocked-feature message until ADR-0031/0056 are
  resolved.
- **Parameters:** `--param` accepts a JSON scalar or array and is bound in
  order; `--params-file` reads a whole parameter array.
- **Limits:** `--limit` caps emitted rows; reaching it exits `0` and prints a
  notice on stderr unless `--silent`.
- **Exit codes:** `0` success; `2` usage/plan errors; `1` query/export/runtime
  failure. Errors are written to stderr as a single human-readable line; the
  native library resolution failure keeps the existing actionable hint.
- **Plan parity:** the export half of the plan/recipe document
  (`ImportExportProfileDocument`) is honored: `format`, `output_dir`,
  `include_headers`, `delimiter`, `include_metadata`, `native_type_mode` may
  supply defaults, with CLI flags taking precedence.
- **Not in scope for v1:** schedulers, watch folders, cron expressions, remote
  destinations, and daemon mode. Those need a separate execution-model ADR.

### Rationale

The app already ships headless import and quality modes, and the export
gateways already stream with paging. A query/export CLI completes the scripting
loop (import -> validate -> query -> export) without adding an engine surface
or a new dependency. Keeping format writers shared guarantees that a CLI export
matches a GUI export byte-for-byte for the same options.

### Alternatives Considered

- **Reuse `dbench --in/--out` with an `--export` flag.** Rejected: overloading
  the import invocation makes the two modes ambiguous and would force awkward
  flag combinations. A `query` subcommand is explicit and leaves the existing
  import CLI unchanged.
- **Materialize results then write the file.** Rejected: violates the streaming
  requirement and breaks on large result sets.
- **Add a scheduler now.** Rejected: scheduling needs its own execution model,
  failure/retry policy, and a durable job store. v1 ships the execution
  primitive; scheduling is a follow-up.

### Trade-offs

The CLI opens the database directly through the same bridge used by the app, so
a query CLI process and a running GUI on the same file rely on DecentDB's
multi-process coordination. That coordination is supported, but the CLI still
refuses to run while another Decent Bench instance holds an exclusive open
lock, and reports the existing coordination error rather than retrying
indefinitely.

### References

- ADR-0022 (headless import)
- ADR-0031 / ADR-0056 (Parquet export gating)
- `apps/decent-bench/lib/features/workspace/infrastructure/decentdb_bridge.dart`
- BEN-59 (source work item)
