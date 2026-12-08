## Maintenance And Health Panel
**Date:** 2026-12-08
**Status:** Accepted

### Decision

`Tools > Maintenance & Health...` provides a read-only report plus two explicit
actions:

- File sizes for the database, WAL, and SHM, plus engine and native-library
  context.
- `PRAGMA integrity_check` through the query gateway.
- `ANALYZE` (planner statistics) behind a confirmation; it does not change rows.
- Workspace sidecar inventory (recipes, queries, provenance, workflows, schema
  versions, profiling history, baselines, project file) with stale files whose
  database path no longer exists highlighted and individually deletable.
- VACUUM is **not executed in-process**. Compaction writes a new file and the
  official `decentdb vacuum --db <path> --output <path>` workflow requires the
  file to be closed; the panel shows a copyable command and explains the
  close/replace/reopen step.

### Rationale

- The app already has a Database Doctor for diagnostics; this panel is the
  file-health and maintenance complement, not a replacement.
- VACUUM against an open database would invalidate the open handle and could
  corrupt the workspace state; surfacing the supported CLI path is safer than
  a half-supported in-process rewrite.
- Stale sidecar files accumulate when databases are moved or deleted; making
  them visible and individually removable is a low-risk cleanup.

### Alternatives Considered

- Run VACUUM in-process and swap the file. Rejected: it requires closing and
  reopening the workspace atomically and is not safe to partially implement.
- Automatically delete stale sidecars. Rejected: sidecar files can be valuable
  (recipes, bookmarks, provenance) and deletion must be explicit.
- Put maintenance actions inside the Doctor dialog. Rejected: diagnostics and
  destructive maintenance should stay visibly separate.

### Trade-offs

- VACUUM remains a manual CLI step.
- ANALYZE rewrites statistics and is not cancellable once started; it is
  non-destructive and the UI confirms it.
- Sidecar decoding relies on the store file naming convention; unknown files
  are ignored.

### References

- `design/adr/0061-decentdb-doctor-diagnostics-boundary.md` (Doctor boundary)
- `apps/decent-bench/lib/features/workspace/application/database_maintenance_service.dart`
- `apps/decent-bench/lib/features/workspace/presentation/maintenance_health_dialog.dart`
