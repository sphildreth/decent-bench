## Bounded result retention for paged query results
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Each query tab now stops growing its in-memory result set once it reaches
`max_loaded_result_rows` (TOML `[top-level] max_loaded_result_rows`, default
`100000`). When a fetched page would cross the cap:

1. the page is still appended and rendered,
2. `QueryTabState.resultRowLimitReached` is set and `hasMoreRows` becomes
   `false`,
3. the native cursor is released with `cancelQuery`, and
4. the status bar and message history explain the cap and how to raise it
   (`max_loaded_result_rows` in `config.toml`, or a more selective query).

`fetchNextPage` short-circuits while the flag is set, and any new query run
clears it. The results pane shows a "Row limit reached" badge instead of
"More rows available".

### Rationale

`fetchNextPage` previously did
`resultRows: [...current.resultRows, ...page.rows]` with no cap. Every page
recopied the entire accumulated list (quadratic copying) and the list grew
without bound for as long as the user kept paging. On a scroll-to-end of a
10M-row `SELECT *`, that is thousands of pages, billions of element copies,
and a multi-GB heap — while the project's SPEC §6.2 and AGENTS golden rule 3
promise that results are never fully materialized by default. Tab switching
kept the rows alive, so the cost multiplied per tab.

A hard retention ceiling restores the memory guarantee without changing the
cursor/paging protocol (ADR-0002) or the incremental loading UX. The cap is
configurable so power users on large machines can raise it deliberately.

### Alternatives Considered

- **Windowed page eviction (drop offscreen pages and refetch on scroll).**
  Preserves arbitrary scrolling, but requires range-addressed fetches from the
  engine, index remapping for inline table edits and export ranges, and new
  cursor semantics. Deferred; it is the right long-term design if users need
  to browse very large results beyond the cap.
- **Leave rows unbounded but append in place (`addAll`).** Removes the
  quadratic copy but not the unbounded memory growth. Insufficient.
- **Cap silently at the bridge/page layer.** Loses the user-visible
  explanation and cannot clear the flag per query. Rejected.

### Trade-offs

- Results larger than the cap are truncated by default; users must refine the
  query (or raise the config) to see more. The status message and badge make
  the truncation explicit rather than silently dropping rows.
- The cursor is released when the cap is hit, so resuming the same result set
  requires re-running the query.
- The page that crosses the cap is appended, so a tab may briefly hold up to
  `max_loaded_result_rows + page_size` rows. The config values are documented
  as a soft ceiling rather than an exact byte budget.

### References

- `apps/decent-bench/lib/features/workspace/application/workspace_controller.dart`
  — `fetchNextPage`
- `apps/decent-bench/lib/features/workspace/domain/app_config.dart`
  — `maxLoadedResultRows`
- `apps/decent-bench/lib/features/workspace/domain/query_tab_models.dart`
  — `resultRowLimitReached`
- `apps/decent-bench/test/features/workspace/application/workspace_controller_test.dart`
  — "Result retention cap"
- ADR-0002 Results paging and streaming contract
