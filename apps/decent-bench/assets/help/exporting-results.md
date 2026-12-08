# Exporting Results

Exports let you move shaped data out of Decent Bench after you have inspected or queried it.

## Export query results

Use the **Export** menu to export the active result set. This is the usual path after you write a query that produces the exact rows and columns you want.

Available result export formats depend on the current build. CSV, JSON, and Excel are app-owned export paths. Parquet is planned but intentionally not enabled until the app has a dedicated Parquet implementation.

## Re-run the last export

Decent Bench saves the exported query, options, and destination for the
workspace. **Export > Re-run Last Export** is enabled when that recipe still
validates. If the destination file already exists, re-run asks before
overwriting it.

## Headless export

From a terminal, `dbench query` runs SQL and exports or streams the result:

```bash
dbench query --database workspace.ddb --sql-file report.sql --format csv --out report.csv
dbench query --database workspace.ddb --sql "SELECT * FROM tasks" --format ndjson
```

File destinations reuse the same writers as the GUI. `--out -` (the default)
streams paged rows to stdout. `--limit` caps the row count. Excel requires a
file destination. See the in-app CLI help or `dbench query --help`.

## Mask export data

Use **Tools > Export Masking...** to declare masking rules for the active
result columns. The rules apply to every CSV, JSON, Excel, and recipe-rerun
export in the workspace until changed, and the export status plus provenance
record names the masked columns.

Kinds are redact, hash (with optional salt), pseudonymize, partial, email,
name, and phone. Masking is irreversible and runs inside the export query, so
paged exports stay streaming and `NULL` stays `NULL`. A masked export is not a
substitute for access control; it is for sharing a reduced dataset.

## Export a table

Use table export when you want data from one table without writing a custom query. If you need filtering, sorting, joins, or renamed columns, write a query first and export the results instead.

## Export schema SQL

Use schema export when you need a readable description of database structure. Schema SQL is useful for review, notes, and sharing the shape of a database without sharing all row data.

## Export an ERD image

Use **Tools > Export ERD Image** when you need a visual relationship diagram. This is useful in documentation, data review, or planning conversations.

## Export a quality report

Use **Tools > Export Quality Report** after running a quality profile. Quality
reports are available as Markdown, HTML, or JSON. Failing row sample values are
redacted by default; enable sample values only when the report destination is
allowed to contain source data.

## Choose the right format

- **CSV** is simple and works almost everywhere.
- **JSON** is useful for structured records and downstream tooling.
- **Excel** is useful when the recipient expects a spreadsheet.
- **Quality reports** are best for review and trust checks after imports.
- **Parquet** is best for analytics pipelines and large typed datasets, but it is not enabled yet.

## Before exporting

Check the result grid first:

- Are the rows correct?
- Are column names readable?
- Are dates and numbers in the expected shape?
- Did you include only the fields you need?

Exporting is easier to trust when the visible result already matches your intent.
