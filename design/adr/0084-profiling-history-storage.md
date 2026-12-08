## Profiling History Storage
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Data profiling snapshots are stored per workspace at
`<workspace-state>/<db-key>-profiling-history.json`:

- A snapshot records the quality run id, table, row count, schema fingerprint,
  and per-column null percent, distinct count, and min/max display values.
- Retention is bounded: 50 snapshots per table and 200 total, newest first.
- Trends compare the newest up to 10 snapshots (oldest → newest): row-count
  delta, per-column null-percentage delta, and schema-fingerprint drift.
- Recording is explicit ("Record snapshot" in `Tools > Profiling History...`)
  and reads the current quality run; the panel never runs a profile itself.

### Rationale

- The quality suite already produces per-table column summaries; storing a
  bounded trend series is a small, local extension with no new dependency.
- A user-level action avoids surprising background work after every profile run.
- The schema fingerprint is the existing tooling fingerprint, so drift detection
  reuses the quality contract.

### Alternatives Considered

- Store every run automatically. Rejected for v1: it creates unbounded growth
  and ties recording to run scheduling rather than user intent.
- Store trends in the database. Rejected: audit/trend data should survive
  read-only copies and should not enlarge the imported file.
- Use per-table schema fingerprints. Cross-file/table fingerprinting is not
  exposed yet; the database-level fingerprint is documented as a coarser signal.

### Trade-offs

- A database-level schema change flags drift for every table.
- Duplicate-group counts are stored but not trended yet.
- History is per workspace; moving the database without its state directory
  loses the trend.

### References

- `design/adr/0046-data-quality-persistence-and-project-contract.md`
- `apps/decent-bench/lib/features/workspace/domain/profiling_history_models.dart`
