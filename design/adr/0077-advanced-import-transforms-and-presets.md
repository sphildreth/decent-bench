## Advanced Import Transforms And Reusable Presets
**Date:** 2026-12-08
**Status:** Accepted

### Decision

The import transform expression language gains advanced functions:

- `regexextract(value, pattern, group?)` and `regexreplace(value, pattern, replacement)`
- `splitpart(value, delimiter, index)` (one-based, negative from the end) and `join(separator, ...)`
- `lookup(value, key1, result1, ..., default?)` and `mapvalue(value, jsonObject)`
- `dateparse(value, preset)` with `iso`, `us`, `eu`, `unix`, `epochmillis`, and `auto`
- `contains`, `startswith`, `endswith`, and `length`

Expressions remain the existing structured `ImportExpression` model; the editor
parses a compact text form (`splitpart(region, "-", 2)`) into that model and
renders it back for editing. Invalid patterns and unparseable dates become
per-row warnings, never silent drops.

A whole `ImportTransformPlan` (filters, defaults, computed columns,
deduplication, column order, masking rules) can be saved as a named transform
preset. Presets are user-level JSON at `<config>/transform-presets.json` so the
same cleanup applies to the next file with the same shape.

### Rationale

- Regex/split/lookup/date parsing cover most of the remaining import shaping
  work without adding a scripting dependency.
- Keeping the structured plan as the source of truth means recipes, headless
  plans, presets, and preview all share one serialization.
- User-level presets match the type-profile decision (ADR-0073) and survive
  workspace changes.

### Alternatives Considered

- Add a general expression parser with operators and variables. Rejected for
  this slice: function forms already cover the browser-visible use cases and
  keep validation simple.
- Store presets per workspace. Rejected: the recurring file shape is a user
  workflow, not a database property.
- Allow presets to run unreviewed. Rejected: presets still go through the
  preview and per-row warning path.

### Trade-offs

- The text parser is intentionally limited (no arithmetic operators); users
  use `add`, `multiply`, and friends.
- A preset is matched by column names, so renamed sources need a preset update.
- Lookups use literal pairs/JSON objects rather than joining a second file;
  cross-file lookup tables remain a future item.

### References

- `design/adr/0068-import-export-recipes-and-rerun-contract.md`
- `design/adr/0073-import-type-inference-and-profiles.md`
- `apps/decent-bench/lib/features/import/domain/import_transforms.dart`
- `apps/decent-bench/lib/features/import/presentation/import_transform_editor_dialog.dart`
