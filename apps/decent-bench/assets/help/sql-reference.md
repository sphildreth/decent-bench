# DecentDB SQL Quick Reference

Decent Bench sends SQL to the pinned DecentDB engine; this page is a compact,
offline reference for the surface the workbench uses. The engine remains the
source of truth.

## Types

`INTEGER`/`INT64`, `FLOAT64`, `DECIMAL(p,s)`, `TEXT`, `BOOLEAN`, `BLOB`,
`UUID`, `DATE`, `TIME`, `TIMESTAMP`, `TIMESTAMPTZ`, `INTERVAL`,
`ENUM('a','b')`, `GEOMETRY`, `GEOGRAPHY`, `IPADDR`/`INET`/`CIDR`,
`MACADDR`.

## Query basics

```sql
SELECT id, name
FROM customers
WHERE city = 'London'
ORDER BY name
LIMIT 100;
```

- Quote string literals with single quotes; double-quote identifiers with spaces.
- `LIKE '%text%'` is a pattern match; use `LOWER(...)` for case-insensitive
  comparisons.
- Parameters are positional: `$1`, `$2`, ... (the editor's parameter array).

## Joins and aggregates

```sql
SELECT c.name, COUNT(*) AS orders, SUM(o.total) AS total
FROM customers c
JOIN orders o ON o.customer_id = c.customer_id
GROUP BY c.name
HAVING SUM(o.total) > 100
ORDER BY total DESC;
```

## Writes and DDL

```sql
INSERT INTO customers (customer_id, name) VALUES ($1, $2);
UPDATE customers SET city = $1 WHERE customer_id = $2;
DELETE FROM customers WHERE customer_id = $1;

CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL);
ALTER TABLE notes ADD COLUMN created_at TIMESTAMP;
CREATE INDEX idx_notes_created ON notes(created_at);
```

Always review mutations; safe-run and SQL linting will warn about missing
`WHERE` clauses.

## Functions worth knowing

- Text: `LOWER`, `UPPER`, `TRIM`, `LENGTH`, `SUBSTR`, `REPLACE`,
  `REGEXP_REPLACE`, `SPLIT_PART`, `CONCAT`, `CONCAT_WS`.
- Numbers: `ABS`, `ROUND`, `CEIL`, `FLOOR`, `MOD`.
- Dates: `CURRENT_DATE`, `CURRENT_TIMESTAMP`, `DATE_TRUNC`, `EXTRACT`.
- Hashing: `MD5`, `SHA256`.
- JSON: `JSON_ARRAY_LENGTH`, JSON path accessors.
- Spatial: `ST_GeomFromText`, `ST_AsText`, `ST_AsGeoJSON`.

## EXPLAIN

```sql
EXPLAIN SELECT * FROM orders WHERE customer_id = 1;
EXPLAIN ANALYZE SELECT * FROM orders WHERE customer_id = 1;
```

The result grid's **Execution Plan** tab visualizes the plan; **Explain** turns
the tree into a short description.
