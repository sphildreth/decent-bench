## Multi-file batch import contract

**Date:** 2026-12-08
**Status:** Accepted

### Decision

Decent Bench accepts a list of files and folders for one import operation and
runs them as a **batch job**:

- **Job shape:** a batch has an ordered list of items. Each item names one
  source file (already extracted when it came from an archive), an optional
  per-file recipe override, and an inferred target. Items execute sequentially
  by default; the order is the user's selection order, which is also the
  dependency order for sources that must land in a specific sequence.
- **Execution:** each item runs through the same automatic import path the
  headless CLI uses for generic module imports
  (`ImportPreviewService` + `ImportExecutionService`, streaming into the open
  database). SQLite, Excel, and SQL-dump sources are marked `needsWizard` in
  v1: their wizards collect options that the batch has no shared surface for
  yet. The result list offers a "Use wizard" action for each such item.
- **Isolation:** one item failing never aborts the remaining items. Each item
  reports `pending`, `running`, `succeeded`, `failed`, `cancelled`, or
  `needsWizard`. Failures carry the underlying message and are listed in the
  summary.
- **Progress and cancellation:** the batch emits one update per item transition
  plus per-file row progress. Cancel stops after the current item reaches a
  safe point, marks it `cancelled`, and marks the remaining items `cancelled`.
  No half-imported table is left behind (the executor already rolls back).
- **Targets:** the batch imports into the currently open database by default;
  each source is imported as new tables with `importIntoExistingTarget: true`
  and `replaceExistingTarget: false`. A per-file or batch-level "import into a
  new database" override is out of scope for v1.
- **Archives:** a dropped archive is handed to the existing single-candidate
  archive chooser, so only one member can enter a batch today. Multi-select
  from archive contents is follow-up work. Direct `.ddb` drops are reported as
  failures with an explanation because they open instead of importing.
- **Memory:** batch state holds paths and summaries only. File contents are
  never staged in memory; each item uses the existing streaming import path.
- **Persistence:** batch jobs are ephemeral; the summary can be exported as
  JSON from the result dialog. Saved batch definitions are recipes
  (ADR-0068), not a separate format.

### Rationale

The import executor, module dispatcher, and legacy gateways already run heavy
work in isolates and stream progress. The missing layer is orchestration and a
per-file result model. Reusing the headless automatic-import path keeps GUI and
CLI behavior aligned and avoids a second import implementation.

Sequential-by-default execution is deliberate: parallel imports into one
DecentDB file would contend on the same database and make failure attribution
and cancellation harder. Parallelism can be added later behind an explicit
setting without changing the contract.

### Alternatives Considered

- **Reuse the single-file wizard once per file.** Rejected: it keeps the modal
  wizard on screen N times and blocks the "drop a folder" job.
- **Parallel item execution.** Rejected for v1: write contention, unattributable
  errors, and cancellation complexity outweigh the speedup for typical import
  sizes.
- **One transaction for the whole batch.** Rejected: it would turn one bad file
  into a total failure and force re-importing good files.

### Trade-offs

A batch that targets the open database leaves successful items committed even
when later items fail. That is the intended failure isolation: the summary
shows exactly what landed and what did not, and the Quality pane can be run on
the result.

### References

- ADR-0068 (recipes)
- `apps/decent-bench/lib/app/headless_import_runner.dart`
- `apps/decent-bench/lib/features/import/infrastructure/import_execution_service.dart`
