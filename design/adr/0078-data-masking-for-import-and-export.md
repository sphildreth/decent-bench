## One Masking Rule Set For Import And Export
**Date:** 2026-12-08
**Status:** Accepted

### Decision

Import and export share one deterministic masking model:

- Kinds: `redact`, `hash` (SHA-256 with an optional salt), `pseudonymize`
  (deterministic `MASKED-<8 hex>`), `partial` (keep prefix/suffix), `email`,
  `name`, and `phone`.
- Rules are declared per column and serialized as a `MaskingRuleSet`.
- Import applies masking after row filters, defaults, and computed columns,
  immediately before rows are written, so no derived column can leak an
  unmasked source value.
- Export applies masking by wrapping the export query:
  `SELECT <masked projections> FROM (<original SQL>) AS ...`. The database
  engine evaluates the same kinds, and `NULL` stays `NULL`.
- Import masking is visible in the preview warnings, the import recipe, and the
  provenance transform summary. Export masking is shown in the export status
  and recorded as a provenance export event. Export recipes capture the active
  rule set, and a re-run uses the captured rules even if the workspace rules
  changed.
- Masking is irreversible; `hash`/`pseudonymize` are deterministic for
  correlation, not encryption.

### Rationale

- A single rule vocabulary means a value masked on import and on export uses
  the same semantics, and one audit summary describes both.
- The export wrapper preserves the existing streaming export paths instead of
  materializing rows in Dart.
- Applying masking last during import prevents a computed column from copying
  an unmasked value into the output.

### Alternatives Considered

- Apply export masking in Dart after fetching rows. Rejected: it would
  materialize results and duplicate the CSV/JSON/Excel writers.
- Separate import and export rule formats. Rejected: users would have to learn
  two models and the provenance summaries would not line up.
- Automatic encryption. Rejected: masking is for sharing, not access control.

### Trade-offs

- Export masking requires the original query to be valid as a subquery; a
  statement with side effects cannot be a masked export source.
- SQL and Dart implementations can differ in edge-case formatting for names,
  phones, and partial masks; both are irreversible and null-preserving.
- Hashing with an empty salt is allowed but offers no protection against
  dictionary attacks; the audit marks whether a salt was used.

### References

- `design/adr/0075-provenance-and-audit-log.md`
- `apps/decent-bench/lib/features/workspace/domain/data_masking.dart`
- `apps/decent-bench/lib/features/workspace/domain/export_masking.dart`
