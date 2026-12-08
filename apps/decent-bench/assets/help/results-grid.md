# Reading Query Results

The results grid shows query output without assuming the whole result set should be loaded at once.

## Paged results

Decent Bench uses paged result loading so large queries remain manageable. You can inspect early rows quickly, then continue paging if you need more.

## Why paging matters

Large result sets can contain thousands or millions of rows. Loading every row into memory would make the app slow and could make your computer work harder than necessary.

Paging keeps common workflows fast:

- Preview a table
- Check whether a filter is correct
- Inspect a few suspicious rows
- Export the final query when ready

## Read columns carefully

Imported files sometimes contain surprising column names or mixed values. If the results do not look right, check:

- Column order
- Empty values
- Text that should be numeric
- Date-like values that may still be text
- Duplicate column names from joins

## Page tools

The results toolbar has view-only tools that work on the rows already loaded:

- **Find in page** searches the loaded page and selects the next or previous
  match.
- **Filter By This Value** and **Exclude This Value** hide rows locally. A
  filter chip shows the active filter, and clearing it restores the page.
- **Sort Ascending/Descending By This Column** reorders the loaded rows only.
  Sorting does not fetch more rows and does not change the query.
- **Conditional Formatting** colours cells that match a column rule.
- The cell menu can copy the value as SQL `WHERE`, `INSERT`, JSON, or Markdown.

Filters and sorts are page-local: they never materialise the full result set or
change the SQL. Use SQL when you need to shape the whole result.

## Use SQL to shape results

The grid is for viewing. Use SQL to sort, filter, rename, join, and compute values before exporting.

Examples:

```sql
SELECT
  artist_name AS artist,
  album_count
FROM artist_summary
ORDER BY album_count DESC
LIMIT 100;
```

## Compare two tables

Use **Tools > Compare Tables...** to compare two tables in the open database.
The schema section reports added, removed, and changed columns (type,
nullability, default, generated, and key changes) plus index and constraint
changes. The data section reports row counts and a bounded sample of changed or
missing rows.

Comparison reads both tables in pages, so it does not load full tables into
memory. Tables without a primary key are matched by `rowid`.

## When results are empty

An empty grid usually means the query ran successfully but returned no rows. Check filters, joins, and date ranges first.
