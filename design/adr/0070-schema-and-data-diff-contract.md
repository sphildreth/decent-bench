## Schema and data diff contract

**Date:** 2026-12-08
**Status:** Accepted

### Decision

Decent Bench provides a deterministic diff core with two layers:

- **Schema diff** compares two normalized schema snapshots
  (`SchemaSnapshot`) and reports, per object:
  - tables/views added, removed, or present on both;
  - columns added, removed, reordered, or changed (type, nullability,
    default, generated/computed status);
  - indexes and constraints as opaque labelled entries: added, removed, or
    changed by name.
  Objects are keyed by case-sensitive name (DecentDB object names are compared
  as returned by the engine). Normalization ignores presentation-only metadata:
  column position is the list index and is only reported when it changes,
  because `SchemaColumn` carries no separate ordinal field.
- **Table data diff** compares two tables in the open database:
  - counts first (`SELECT COUNT(*)` per side);
  - ordered lockstep paging of both sides by primary key when the table has one,
    otherwise by `rowid` when available, otherwise by every column in a stable
    order; the same `pageSize` is used for both cursors so memory stays bounded
    by two pages;
  - report: equal/only-left/only-right/changed counts, plus a bounded sample of
    mismatched keys and row values (default 100, hard cap 1,000).
- **Result models are in-memory only.** Diffs are not persisted in v1. The UI
  can copy/export a rendered text summary, but there is no diff history table.
  Persisting diffs is deferred until there is a concrete need.
- **No generated migration SQL in this slice.** Schema-evolution work
  (BEN-65) consumes this diff and owns SQL generation; the diff core does not
  emit DDL.
- **Read-only:** the diff core never writes to either side.

### Rationale

The engine already exposes schema snapshots, paged cursors, primary-key
metadata, and a branch diff. A dedicated table/query diff is still valuable
because branch diff only answers "what changed between refs", not "do these two
tables match?". Ordered lockstep paging gives bounded memory without loading
either side, matching the app's streaming rule.

### Alternatives Considered

- **Hash whole tables and compare digests.** Rejected for v1: it needs engine
  hash functions that are not part of the pinned capability baseline, and it
  cannot explain *which* rows differ.
- **Load both tables into memory and compare.** Rejected: violates the
  streaming requirement for large tables.
- **Persist diff results now.** Rejected: no product requirement yet, and it
  would add a schema and retention policy without a consumer.

### Trade-offs

Ordered comparison is sensitive to row order. The diff normalizes by the
declared primary key, so identical data with different physical order compares
equal; tables without a key fall back to `rowid`, which is stable for a single
database but not comparable across two files. Cross-file comparison (BEN-70) is
a separate item and must define its own key strategy.

### References

- `apps/decent-bench/lib/features/workspace/domain/schema_models.dart`
- `apps/decent-bench/lib/features/workspace/domain/branch_models.dart`
- ADR-0002 (paging/streaming)
