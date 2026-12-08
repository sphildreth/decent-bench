## Workspace Organization And Portable Snapshots
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Per-workspace organization is stored at
`<workspace-state>/<db-key>-workspace-organization.json`:

- **Sessions** capture the open tabs as title + SQL + parameter JSON.
- **Templates** are sessions flagged `is_template`; applying one appends its
  tabs.
- **Bookmarks** point at a query or table with a note.
- **Collections** group saved-query ids; the saved-query library remains the
  owner of the query text.
- A **portable snapshot** is a JSON document with kind
  `decent-bench-portable-workspace` containing sessions/templates, bookmarks,
  and collections. It never embeds absolute paths or export destinations.
  Import merges by id. Because query text and parameter values are included,
  the UI warns to review the file before sharing.

### Rationale

- The project/query-library contract (ADR-0029) already owns saved queries;
  sessions and bookmarks are workspace tooling and belong in a separate,
  bounded store.
- Capturing only SQL/parameters avoids embedding machine paths and keeps
  snapshots portable.
- Explicit merge-by-id import is predictable and reversible (the source file is
  untouched).

### Alternatives Considered

- Put sessions in the project file. Rejected: the project file is a small
  declarative workspace manifest; session content can be large and changes
  frequently.
- Export absolute database/export paths. Rejected for portability and privacy.
- Auto-apply imported sessions. Rejected: import merges into the organizer;
  opening tabs stays a user action.

### Trade-offs

- Parameter values and query text may contain sensitive data; the export path
  warns and is local-only.
- Restoring a session appends tabs rather than replacing the current set.
- Collections reference saved-query ids; deleting a query leaves a dangling id
  until the collection is updated.

### References

- `design/adr/0029-workspace-project-file-and-query-library.md`
- `apps/decent-bench/lib/features/workspace/domain/workspace_organization.dart`
- `apps/decent-bench/lib/features/workspace/presentation/workspace_organizer_dialog.dart`
