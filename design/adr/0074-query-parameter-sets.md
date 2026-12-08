## Query Parameter Sets In The Saved-Query Library
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Named query parameter sets are stored in the per-workspace saved-query library
(`[[parameter_sets]]` in `queries.toml`), not in a parallel store and not in the
project file. Each set is a name plus a positional JSON array matching the
active query's typed parameter contract.

Saving or applying a set validates it against the current contract: value count,
required/nullable position, and the declared type (integer, number, boolean,
text, UUID, ISO date, time, timestamp, blob-as-text). Invalid sets are rejected
with the parameter name and position. Applying a valid set fills the active
tab's parameter JSON and the existing typed parameter fields update in place.

The parameter panel is the query form: it shows typed fields, a set picker,
save/delete actions, and a Run button. Sets are reusable across saved reports
that share a compatible contract.

### Rationale

- ADR-0029 already defines the saved-query library as the durable home for
  reports and their presets; keeping sets there makes a report and its value
  presets travel together.
- Rejecting sets at save/apply time is better than failing when the query runs,
  because the set is intended for repeated use.
- Positional arrays match the existing execution contract, so no second
  parameter serialization format is introduced.

### Alternatives Considered

- Store sets in the workspace project TOML. Rejected: the project parser
  intentionally handles a small section set, while the query library already
  parses array-of-table sections.
- Store one preset per saved query. Rejected: the same values should be
  reusable across several reports and the user asked for quick switching.
- Store sets per tab only. Rejected: they would not survive restart or be
  shareable with the workspace.

### Trade-offs

- Sets are positional, so a contract change that reorders parameters requires
  re-saving the set; validation catches the mismatch.
- The set picker is scoped to the active query's contract; applying a set from a
  different query shape returns a clear error instead of guessing.

### References

- `design/adr/0029-workspace-project-file-and-query-library.md`
- `apps/decent-bench/lib/features/workspace/domain/saved_query_models.dart`
- `apps/decent-bench/lib/features/workspace/domain/query_parameter_sets.dart`
