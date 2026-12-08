# Writing and Running SQL

The SQL editor is where you explore, reshape, and prepare data for export.

## Run the current statement

Use **Tools > Run Query** to run the statement around the cursor. This is the fastest way to iterate while editing a larger script.

## Run the whole buffer

Use **Tools > Run Buffer** when the editor contains a full script that should run together.

## Parameter sets and query forms

When a statement declares parameters, the SQL editor shows a typed field for
each position and a **Parameter set** picker. Use **Save current values as a
parameter set** (the bookmark button) to name the current values; later,
choosing the set fills every field at once. The **Run** button next to the
picker runs the query with the selected values.

Sets are validated against the current query contract before they are saved or
applied: a count, required value, or type mismatch is reported with the
parameter name instead of failing later. Sets live in the workspace query
library beside saved queries, so a report and its value presets stay together.

## Stop a query

Use **Tools > Stop Query** if a query takes longer than expected. Cancellation is best effort, but the app should stay responsive while it asks the database to stop.

## Format SQL

Use **Tools > Format SQL** to clean up spacing and indentation. Formatting is most useful before saving snippets or sharing a query with someone else.

## Work in tabs

Use **Tools > New Query Tab** for separate tasks. For example:

- One tab for quick table inspection
- One tab for a longer cleanup query
- One tab for the final export query

## Safer exploration

When you do not know the data yet, start small:

```sql
SELECT *
FROM table_name
LIMIT 100;
```

Add filters before removing the limit.

## Query workflows

Use **Tools > Query Workflows...** to record a sequence of queries as a named
workflow. Each step stores only the SQL, its parameter values, and the tab
title. Recording a step never captures credentials or unrelated editor content.

Replay runs the steps sequentially with per-step progress, a Stop button
between steps, and a clear failing-step message. A failure stops the run. The
workflow library lives beside the workspace state, so it follows the database.

## Provenance and audit

Use **Tools > Provenance & Audit...** to review what touched the open
workspace. Successful imports record the source path, a source fingerprint,
format, target tables and row counts, warnings, and transform summary.
Successful mutating SQL statements record the statement, affected-row count,
and target tables. The log is local, keeps the newest 500 events, and can be
cleared from the same dialog.

Choose a table in the dialog to see its impact: provenance events, saved
queries, and open tabs that reference it. This is a read-only audit view; it
does not change the database.

## Risky statements

When SQL can modify data, Decent Bench may ask for confirmation or offer a branch-based safety path when the current DecentDB binding supports it.

For technical users: Decent Bench sends SQL to DecentDB rather than using a separate app-specific SQL dialect. If a statement is valid for the pinned DecentDB engine, the editor should not block it just because there is no dedicated UI for that feature.

## SQL linting

The editor shows advisory lint chips above the SQL surface. Rules cover
missing `WHERE` on mutations, `SELECT *`, table scans without a filter,
quoted/literal coercion, and joins on columns without an index (when schema
metadata is loaded). Lints never block execution.

## Workload and performance analysis

- **Tools > Query Workload...** summarizes the most frequent, slowest, and
  failing queries, unused tables, advisory index hints, and an elapsed-time
  trend from the bounded query history.
- **Tools > Performance Baselines...** records the active query's timing with
  engine/platform context and compares later runs inside a tolerance band.
- **Execution Plan > Explain** turns the plan tree into a short description
  with advisory scan and join notes.
