## Import Type Inference And Reusable Type Profiles
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Import type inference stays advisory and explainable. Each inferred column
reports a target type, a confidence, a reason, and optional suggestions
(enum labels, geo notation). The wizard shows that information next to the
column and keeps the target type editable per column.

The inference service additionally detects ISO date-only values, currency
notation, UUIDs, low-cardinality enum candidates, and geo-shaped values, and
uses column-name patterns (email, phone, postal code, monetary, temporal,
categorical) to avoid unsafe coercions such as turning a phone number into an
integer.

Enum inference is surfaced as a recommendation, not applied by default: the
wizard offers the generated `ENUM('...')` target in the type picker but selects
`TEXT` so a later import cannot silently fail against today's observed labels.
Geo-shaped values remain `TEXT` until a proven WKT/GeoJSON-to-spatial binding
path exists.

Reusable type profiles are named rule lists stored once per user at
`<config>/type-profiles.json`, next to `config.toml`. A rule maps a
case-insensitive column-name glob to a target type. Applying a profile changes
target types in the wizard and leaves the original inference visible; it never
bypasses the preview, warnings, or the final import confirmation.

### Rationale

- Consistent with the import trust loop: the user must be able to see why a
  type was recommended and override it.
- Predictable, lossless defaults matter more than aggressive coercion.
  Currency normalization and DATE parsing are reversible; ENUM and GEOMETRY
  schema constraints are not.
- Profiles are user-level because the recurring source shape is a property of
  the user's workflow, not of one database file.
- Keeping the profile format a small JSON document avoids a new dependency and
  matches the existing recipe-library pattern (ADR-0068).

### Alternatives Considered

- Auto-apply `ENUM(...)` whenever a low-cardinality categorical column is
  detected. Rejected because it constrains future imports and turns a display
  convenience into a schema migration problem.
- Auto-convert WKT/GeoJSON text into `GEOMETRY`/`GEOGRAPHY`. Rejected for this
  slice because the import path binds parameters as text and a lossy or failed
  conversion would break the whole table.
- Store profiles per workspace. Rejected because the same export is commonly
  imported into a fresh database, where a per-workspace store would be empty.
- Persist inference results in recipes. Rejected: recipes already persist the
  user's chosen `typeOverrides`; duplicating the inference would make old
  recipes look authoritative after inference changes.

### Trade-offs

- ENUM recommendations add one manual click for users who want an enum column.
- Currency detection only triggers on explicit markers or accounting notation,
  so plain decimal columns keep the existing `DECIMAL(18,6)` path.
- Profiles are name-matched, not position-matched; renaming a source column
  requires updating the profile.

### References

- `design/adr/0049-built-in-import-module-manifest-contract.md`
- `design/adr/0068-import-export-recipes-and-rerun-contract.md`
- `apps/decent-bench/lib/features/import/infrastructure/type_inference_service.dart`
- `apps/decent-bench/lib/features/import/domain/import_type_profiles.dart`
