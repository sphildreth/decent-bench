## Schema Evolution And Recorded Schema Versions
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Decent Bench records schema versions per workspace and builds migration plans
from a recorded baseline snapshot to the current schema:

- Schema snapshots are stored as a bounded `SchemaVersionLibrary` at
  `<workspace-state>/<db-key>-schema-versions.json` (newest first, cap 50).
- `SchemaEvolutionService.plan(from, to)` emits ordered DDL: `CREATE TABLE`,
  `DROP TABLE`, `ALTER TABLE ADD/DROP COLUMN`, supported `ALTER COLUMN TYPE`,
  index create/drop, and view create/drop.
- Only DDL that the pinned DecentDB engine supports is emitted. Type changes
  are limited to INT64/FLOAT64/TEXT/BOOL and are skipped for PK/FK columns with
  a warning. Changed NOT NULL/DEFAULT/UNIQUE/FK/CHECK definitions, triggers,
  and unrenderable expression indexes are warning-only.
- Destructive statements are flagged. The dialog never applies SQL; it copies
  the plan or opens it in a new SQL tab for review.

### Rationale

- The diff foundation (BEN-58) already produces schema deltas; evolving the
  schema should use the same model instead of a second comparison engine.
- A recorded baseline makes "migration between versions" concrete without
  relying on external migration state.
- Opening generated SQL in the editor preserves the safe-run confirmation
  path and the branch-based safety story.

### Alternatives Considered

- Auto-apply migrations. Rejected: destructive DDL must be reviewed and
  confirmed.
- Store versions in the project file. Rejected: snapshots are large and the
  workspace state already has a bounded, per-database home.
- Generate ALTER for every diff. Rejected: the engine rejects several
  combinations; emitting them would break the whole migration.

### Trade-offs

- The first version must be recorded manually before a migration can be
  planned.
- Column renames are reported as drop+add with a warning rather than inferred.
- CHECK-heavy tables reject ALTER; the plan explains the manual path.

### References

- `design/adr/0058-schema-snapshot-metadata-parity-decentdb-2_14.md`
- `design/adr/0070-schema-and-data-diff-contract.md`
- `apps/decent-bench/lib/features/workspace/application/schema_evolution_service.dart`
