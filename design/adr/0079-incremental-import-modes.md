## Incremental Import Modes
**Date:** 2026-12-08
**Status:** Accepted

### Decision

A generic import can target existing tables with one of four write modes:

- `append` inserts every row.
- `replace` drops and recreates the selected tables, then inserts.
- `ignore` skips rows whose explicit key already exists.
- `upsert` updates rows whose explicit key exists and inserts the rest.

`upsert` requires explicit key columns; `ignore` uses them when provided.
Upsert uses an existence pre-check plus an `UPDATE ... WHERE key = ...` for
existing rows rather than `INSERT ... ON CONFLICT`, because the target key may
not have a unique index. Counts of processed, inserted, updated, and skipped
rows are reported per table in the summary. The preview, dry-run, and warning
paths are unchanged and still run before any write.

### Rationale

- Recurring imports are the common reason users return to the same source;
  re-importing into a fresh file loses history.
- A key-based UPDATE path works on any table, including imported tables that
  never declared a primary key.
- Explicit counts make conflict handling visible instead of silent.

### Alternatives Considered

- Require `INSERT ... ON CONFLICT` and a unique index. Rejected: imported
  tables often have no unique index, and creating one can fail on existing
  duplicates.
- Silently skip conflicting rows. Rejected: the user must see skipped/updated
  counts and choose the mode.
- Update the whole table from the source. Rejected: it would delete rows that
  are not in the current file.

### Trade-offs

- The upsert pre-check loads existing keys into memory; very large targets use
  more memory than a pure SQL conflict resolution.
- Replace is destructive and drops the target table; the UI and ADR call this
  out before execution.
- Column-shape compatibility is enforced by the insert/update failing, not by a
  separate preflight schema check.

### References

- `design/adr/0068-import-export-recipes-and-rerun-contract.md`
- `apps/decent-bench/lib/features/import/domain/import_models.dart`
- `apps/decent-bench/lib/features/import/infrastructure/import_execution_service.dart`
