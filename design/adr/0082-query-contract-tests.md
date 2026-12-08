## Query Contract Tests And CLI Regression Harness
**Date:** 2026-12-08
**Status:** Accepted

### Decision

A saved SQL query can be described by a versioned contract-test suite:

- Assertions cover expected columns (exact or contains), column types, minimum
  and maximum row counts, sample values (row/column expected value with numeric
  tolerance), and a maximum elapsed time.
- The runner executes tests sequentially against the open database and reports
  every result, not just the first failure.
- `dbench contract --database <db> --suite <file> [--json]` emits a
  machine-readable suite result and exits 0 when all tests pass, 1 when a test
  fails, and 2 for usage/suite errors.
- Type assertions use exact contract types when available and infer from the
  first non-null value otherwise; suites should target bounded queries because
  the runner materializes the result pages (capped at 100,000 rows).

### Rationale

- The query contract already describes columns and parameter types; turning it
  into assertions gives CI a stable regression check.
- Machine-readable output lets CI annotate failures without scraping text.
- Deterministic sample and row-count assertions are more maintainable than
  snapshotting whole result sets.

### Alternatives Considered

- Rely on unit-test fixtures only. Rejected: real user schemas and data shapes
  need executable checks.
- Streaming assertion evaluation. Rejected for v1: row-count and sample checks
  need complete results, and suites are expected to be bounded.
- Performance thresholds without tolerance. Rejected: flaky CI.

### Trade-offs

- Large unbounded queries are slow and memory-heavy; the runner caps
  materialization and documents the limit.
- Type assertions are best-effort when the result contract is unavailable.
- There is no per-test cancellation or parallel execution.

### References

- `design/adr/0072-headless-query-and-export-cli-contract.md`
- `apps/decent-bench/lib/features/workspace/domain/query_contract_tests.dart`
- `apps/decent-bench/lib/app/headless_contract_runner.dart`
