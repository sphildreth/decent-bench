## Query Workflow Recording And Replay
**Date:** 2026-12-08
**Status:** Accepted

### Decision

A query workflow is a named, ordered list of recorded tab steps. Each step
stores only the SQL, the parameter JSON, and the tab title. Workflows live per
workspace at `<workspace-state>/<db-key>-workflows.json`.

Replay runs steps sequentially through the same parameterized query gateway:
one step at a time, progress per step, stop between steps, and stop on the
first failure with the failing step named. Replay never captures credentials or
unrelated editor content, and it does not run steps in parallel.

### Rationale

- Query history is chronological; a workflow is an intentional, repeatable
  sequence.
- Sequential execution makes failures and side effects predictable.
- Reusing the query gateway keeps parameter binding and timeouts consistent
  with the editor.

### Alternatives Considered

- Store workflows in the saved-query library. Rejected: a workflow is a
  sequence, not a single report, and mixing them complicates both lists.
- Run steps concurrently. Rejected: most steps mutate or depend on prior
  steps.
- Record keystrokes. Rejected: capturing editor content is a privacy risk.

### Trade-offs

- Step results are not retained in the workflow document; only outcomes and
  counts are shown.
- A step failure stops the run; there is no per-step retry in v1.
- Workflows are positional and do not validate the current schema before
  replay; a failed step reports the engine error.

### References

- `design/adr/0068-import-export-recipes-and-rerun-contract.md`
- `design/adr/0072-headless-query-and-export-cli-contract.md`
- `apps/decent-bench/lib/features/workspace/application/query_workflow_runner.dart`
