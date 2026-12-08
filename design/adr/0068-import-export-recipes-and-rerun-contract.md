## Import/export recipes and re-run contract

**Date:** 2026-12-08
**Status:** Accepted

### Decision

Decent Bench persists **recipes**: versioned, self-describing JSON documents that
fully describe a repeatable import or export so the GUI and the headless CLI can
re-run it.

- **Import recipe (`recipe_version: 1`)** captures the source path, source
  format key, `GenericImportOptions`, the selected table drafts (target names,
  column names, target types, transform plans), the target database path,
  `importIntoExistingTarget` / `replaceExistingTarget`, the
  `runQualityAfterImport` choice, and validation fingerprints.
- **Export recipe (`recipe_version: 1`)** captures a query-result export: the
  SQL, parameters, format and options (delimiter, headers, JSON
  metadata/pretty, Excel headers), the destination path, and the schema
  fingerprint used when the recipe was saved. Table export goes through the
  same query path and is covered; schema export is not recorded in v1.
- **Fingerprints:** a source fingerprint over `size`, `mtime`, and a SHA-256 of
  the first 64 KiB of the file; a target schema fingerprint produced by the
  existing schema-fingerprint helper. Recipes without matching fingerprints are
  never applied silently.
- **Storage:** a per-workspace `recipe-library.json` in the workspace state
  directory (same keying as the saved-query library), one entry per recipe id.
  A single recipe can also be represented as a standalone `RecipeDocument`
  JSON file (`document_version: 1`, one `recipe` object); the store can write
  and read that document, and `dbench --plan` accepts it in addition to
  `config_version: 1` profiles. The GUI recipe manager (browse/rename/export a
  recipe file) is follow-up work; v1 exposes only "re-run last" plus the
  portable format beneath it.
- **Plan application:** `header_row`, `delimiter`, `native_type_mappings`, and
  `table_targets` from the plan were previously parsed and ignored; they are
  applied from this change on (table/column names match the source name, the
  file stem, the source id, or the column name).
- **Re-run semantics:** `Import > Re-run Last Import` and
  `Export > Re-run Last Export` are enabled only when the stored recipe is
  present and validates. Re-running never silently overwrites: when the target
  file or destination path exists, a confirmation dialog names the path and the
  destructive effect. Cancel aborts with no writes.
- **Legacy wizard sources:** the first slice records and replays generic module
  imports only. The SQLite, Excel, and SQL-dump wizards do not yet return a
  serialized request, so recording them would either guess or overwrite a valid
  generic recipe. They stay on the normal wizard path until they expose a
  request; this is tracked as follow-up work.
- **Headless parity:** the same recipe/plan fields drive both surfaces, so a
  GUI-exported import recipe behaves the same in `dbench --plan`. Full
  per-table transform plans still require the GUI until the headless plan
  schema grows transform support.

### Rationale

`GenericImportRequest` already serializes everything needed to replay a generic
import, and the export gateway already accepts fully explicit options. The
missing pieces were persistence, fingerprint validation, and UI affordances;
the menu commands `import_rerun_last` / `export_rerun_last` already exist as
disabled stubs. A recipe is therefore mostly a durable wrapper around existing
contracts rather than a new import engine.

Re-running an import that originally replaced its target must keep that
destructive behavior explicit. Silently deleting a database because a recipe was
stale would be worse than refusing to re-run.

### Alternatives Considered

- **Persist recipes only in the existing workspace-state JSON.** Rejected:
  recipes are user artifacts that must be portable and shareable, while
  workspace state is per-database UI state that is safe to discard.
- **Persist only TOML profile files.** Rejected: the existing headless plan
  document is JSON and already versioned; a second format would split the
  contract.
- **Store full preview rows in the recipe.** Rejected: preview data is
  inspection output, can be large, and goes stale. Recipes store the source
  fingerprint instead and re-inspect on replay.

### Trade-offs

Source fingerprints over the first 64 KiB miss a change deep inside a large file
that keeps the same size and mtime. A full-file hash was rejected because it
would make replay of multi-gigabyte sources slow before any work starts. The
recipe is a convenience, not a correctness guarantee: the import preview is
still shown for generic replays unless the caller explicitly opts into silent
replay.

### References

- `design/HEADLESS_IMPORT_PLAN_DETAILS.md`
- ADR-0004, ADR-0022, ADR-0029
- `apps/decent-bench/lib/features/import/domain/import_models.dart`
- `apps/decent-bench/lib/features/workspace/domain/import_export_profiles.dart`
