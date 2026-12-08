## Import dry-run and sandbox contract

**Date:** 2026-12-08
**Status:** Accepted

### Decision

Before an import touches a user database, Decent Bench can **dry-run** it into
an isolated sandbox and report what would change.

- **Sandbox execution:** the sandbox is a temporary DecentDB file. The import
  request is rewritten to target the temp file with
  `importIntoExistingTarget: false` and `replaceExistingTarget: true`, then run
  through the normal `ImportExecutionService` (worker isolate, streaming,
  cancellation unchanged). The user's database is never opened for writing
  during a dry run.
- **Preview contents:**
  - planned tables and row counts read back from the sandbox;
  - schema diff between the sandbox schema and the current database schema
    (using the ADR-0070 diff core): new tables, name collisions, and columns
    that cannot be created because a same-named table already exists;
  - import warnings and any rolled-back status.
- **Apply:** applying re-executes the same recipe/request against the real
  target through the normal import path. The dry run is advisory; the real
  import is authoritative. The preview dialog states this explicitly.
- **Discard:** discarding deletes the sandbox file and its sidecars. Temp
  directories are always cleaned up in a `finally` block.
- **Limits:** sandbox import is bounded by the existing import limits and by a
  configurable preview timeout; exceeding either cancels the sandbox import and
  reports why.
- **Branch-backed sandboxing is deferred.** The Dart bridge exposes branch
  listing/creation/merge/restore, `runQueryOnBranch`, and single-statement
  branch-scoped writes through the engine's branch workflow. It exposes no
  branch-targeted *import* API: every import worker opens `targetPath` directly
  with `Database.open`, branch queries materialize all rows and reject more than
  one page, and there is no branch cursor. Using branches as an import sink
  would require new engine/binding surface. The temp-file sandbox provides the
  same user guarantee (no writes to the real file before approval) without
  overstating capability. When a branch-targeted streaming import lands, the
  sandbox service can switch its execution target without changing the preview
  contract.

### Rationale

The engine has no branch-scoped import, and opening a second live database
through the single bridge would disturb the open workspace. A temp file is
therefore the only correct isolation boundary available today. It is also the
safer default: the sandbox cannot affect the real file even if the import
engine rolls back incorrectly.

### Alternatives Considered

- **Import on a branch then merge/discard.** Deferred; see above. This remains
  the preferred model once the engine exposes branch-targeted writes.
- **Preview from the parsed source only, without executing an import.** Kept as
  the existing wizard preview, but it cannot prove the engine actually accepts
  the schema and types. The sandbox proves it.
- **Copy the target database and import into the copy.** Rejected for v1: the
  copy cost scales with database size and buys nothing over a fresh sandbox,
  because v1 imports create new tables rather than mutate existing ones.

### Trade-offs

A dry run costs one full import into a temp file, so it roughly doubles the
work when the user previews and then applies. The UI must say so and make the
default cheap path (no preview) available. Large imports may exceed the preview
timeout; the dialog then reports partial counts instead of pretending success.

### References

- ADR-0070 (diff core)
- ADR-0032 (database snapshot and safe run)
- ADR-0051 (worker-backed import module protocol)
- BEN-57 (source work item)
