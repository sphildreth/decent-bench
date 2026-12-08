## Global Database Search Uses Bounded Per-Table Scans
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Global value search runs one parameterized query per selected table or view:

```sql
SELECT rowid AS __rowid, <columns>
FROM "<table>"
WHERE LOWER(CAST("<column>" AS TEXT)) LIKE $1 OR ...
LIMIT <page size>
```

The search term is always bound as `$1`; identifiers are quoted, never
interpolated. Binary, spatial, and unknown-typed columns are skipped. Results
stream table-by-table as bounded updates (default 100 hits per table, 500
total), the user can stop between tables, per-table failures are reported and
skipped, and a truncated result is labelled. Views are searched without
`rowid`; a hit opens the table row by `rowid` or a bounded view preview.

No search index or full-text table is introduced in this slice.

### Rationale

- The app has no first-class full-text search dependency or engine-side index
  contract yet; a bounded scan is the safe, Apache-compatible path.
- Streaming table-by-table keeps the UI responsive and gives progress without
  materializing the database.
- Navigating by `rowid` reuses the row identity already used by the diff and
  table-edit paths.
- Skipping binary/spatial columns avoids meaningless or unsafe casts.

### Alternatives Considered

- Build a persisted search index. Rejected for v1: invalidation, storage, and
  a new ADR contract would dominate the feature.
- `SELECT *` with a Dart-side filter. Rejected: it materializes whole tables and
  breaks the paging invariant.
- Search every column including BLOB/geometry. Rejected: casts are lossy and
  results are not user-meaningful.

### Trade-offs

- Large databases with many tables are slow; the dialog requires an explicit
  search, caps results, and lets the user narrow the table selection.
- `LOWER(CAST(...))` disables the use of ordinary indexes, so this is a
  discovery tool, not an indexed lookup.
- Case-insensitive matching is ASCII-oriented for v1.

### References

- `design/adr/0002-results-paging-and-streaming-contract.md`
- `apps/decent-bench/lib/features/workspace/domain/database_search.dart`
