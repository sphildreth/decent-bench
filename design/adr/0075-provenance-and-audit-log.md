## Local Provenance And Audit Log
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Decent Bench records a bounded, local-only provenance log per workspace in
`<workspace-state>/<db-key>-provenance.json`. It records:

- successful imports: source path, source size and header SHA-256, format
  label, target tables and row counts, warnings, transform summary, and an
  optional recipe/profile name;
- successful mutating SQL statements: the statement text, affected-row count,
  and the tables extracted from `INSERT`/`UPDATE`/`DELETE`/`MERGE`/DDL.

The log retains at most 500 events, newest first, and can be cleared by the
user from the Provenance & Audit dialog. No data leaves the machine and no
credentials are recorded.

The dialog also performs read-only impact analysis for a selected table: which
provenance events mention it, which saved queries reference it, and which open
tabs currently reference it.

### Rationale

- The product's trust loop is import → prove what happened → query safely →
  export. Provenance is the "prove" half and complements the recipe and data
  quality records.
- A JSON document beside the existing recipe/query stores needs no schema
  migration and stays inspectable.
- Bounded retention keeps the file small and avoids turning an audit aid into
  unbounded workspace growth.
- Header hashing reuses the existing recipe fingerprint instead of reading
  multi-gigabyte sources on the UI thread. It detects accidental replacement
  (size/mtime/header change) but not an in-place edit that preserves all three.

### Alternatives Considered

- Store provenance in a new database table. Rejected: it couples audit data to
  the imported database and complicates read-only/exported copies.
- Cloud or telemetry sync. Rejected: the product is local-first by default.
- Full-content hashing for every source. Rejected for the interactive path;
  the bounded fingerprint is the documented trade-off.
- Unbounded history. Rejected: unbounded workspace files and slow dialog loads.

### Trade-offs

- Export events are not recorded in this slice; export recipes already record
  the export configuration.
- Mutating SQL is stored verbatim, which may include literals. The log is local
  and user-clearable, and the dialog is the only reader.
- Detecting the affected table is regex-based for v1; unusual SQL shapes may be
  recorded without a table link.

### References

- `design/adr/0018-database-backed-application-logging.md`
- `design/adr/0068-import-export-recipes-and-rerun-contract.md`
- `apps/decent-bench/lib/features/workspace/domain/provenance_models.dart`
