## Query Performance Baselines
**Date:** 2026-12-08
**Status:** Accepted

### Decision

`Tools > Performance Baselines...` records and compares query timings:

- A baseline stores the SQL, parameter JSON, median milliseconds, sample count,
  tolerance (default 25%), engine version, platform, machine label, dataset
  signature, and timestamp.
- Baselines are per workspace at
  `<workspace-state>/<db-key>-performance-baselines.json`, capped at 200.
- Comparison reports new/within-tolerance/regression/improvement with the delta
  percentage; the tolerance band is inclusive at the boundary.
- Measurement runs the query through the normal query gateway, cancels any
  remaining cursor, and reports wall-clock milliseconds. Baselines are advisory;
  they do not fail CI by themselves.

### Rationale

- Contract tests (`dbench contract`) cover correctness and a single elapsed
  threshold; baselines add environment-aware regression comparison without a
  second query runner.
- Recording environment context prevents misleading host-to-host comparisons.
- Local JSON storage matches the other workspace stores.

### Alternatives Considered

- Put baselines in the contract-test suite. Rejected: baselines are per-machine
  performance history, while contract suites are portable correctness checks.
- Automatically fail on regressions. Rejected: noisy shared machines would make
  the workbench unreliable.
- Store in the database. Rejected: performance history is workspace tooling,
  not user data.

### Trade-offs

- The dialog records one sample per measurement (`sampleCount: 1`); callers that
  pre-collect samples can pass a median.
- Dataset signature is caller-supplied (the current schema fingerprint).
- Baseline keys normalize case outside literals but retain comments.
- No CLI/CI gate consumes baselines yet.

### References

- `design/adr/0072-headless-query-and-export-cli-contract.md`
- `design/adr/0082-query-contract-tests.md`
- `apps/decent-bench/lib/features/workspace/domain/query_performance_baselines.dart`
