# Exploring Schema

The schema explorer helps you understand what is inside the open database before you write SQL.

## What you can inspect

Depending on the database, the schema explorer can show:

- Tables and views
- Columns and column types
- Indexes
- Triggers
- Constraints
- Generated column details
- Relationships used by the ERD view

Select an object to see more detail in **Properties / Details**.

## Tables and columns

Start with tables and columns when you are learning a new database. Check names, data types, and likely key columns before writing joins or filters.

## Views

Views appear alongside tables. Treat them like saved queries that can be selected from, unless the database reports a limitation.

## Indexes and constraints

Indexes and constraints help explain how a database is organized:

- Indexes often point to columns used for lookup or sorting.
- Primary keys identify rows.
- Foreign keys describe relationships between tables.

## Schema versions and migrations

Use **Tools > Schema Evolution...** to record the current schema as a version
and compare it with an earlier recorded version. The dialog generates
reviewable migration DDL: create/drop table, add/drop column, supported type
changes, and index/view changes. Destructive statements are flagged. Nothing is
applied automatically: copy the SQL or open it in the SQL editor, where the
normal safe-run confirmation applies.

If the engine cannot express a change (for example a type change on a primary
key, a CHECK-heavy table, or a trigger change), the dialog reports a warning
instead of emitting unsupported SQL.

## Search across tables and views

Use **Tools > Search Database...** when you have a value but not a table. Select
the tables and views to scan, enter text, and press **Search**. Results stream in
table by table, show the matching column and a short row preview, and are
capped so a large database cannot freeze the app. Use **Stop** to cancel between
tables.

Click a hit to open its row in a new query tab. Tables navigate by `rowid`; views
open a bounded preview because they do not expose a stable row identity. The
search is a discovery tool, not an indexed lookup: narrowing the table selection
keeps it fast.

## ERD view

Use **Tools > Entity Relationship Diagram** to open a read-only relationship view. This is for understanding and navigation, not schema design.

You can export the diagram as an image when you need to include it in notes or share it with someone else.

## When schema details are missing

Some details depend on what the current DecentDB binding exposes. When a detail is unavailable, Decent Bench should keep the rest of schema browsing usable and show a clear message instead of failing the whole view.

## Schema documentation and import lineage

- **Tools > Generate Schema Docs...** writes deterministic Markdown or
  standalone HTML for tables, views, columns, indexes, constraints, and
  triggers. Sample rows are opt-in and capped.
- **Tools > Import Lineage...** renders a read-only source → format →
  transforms → target graph for a recorded import, including row counts from
  provenance when available.
