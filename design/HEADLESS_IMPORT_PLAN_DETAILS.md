# Headless Import Profile Details

This document describes the versioned JSON profile document accepted by the
headless import CLI:

```text
dbench --in <source-path> --out <target.ddb>
dbench --in <source-path> --out <target.ddb> --plan <profile.json>
```

`--plan` is valid only with `--in` and `--out`. The profile file defines
repeatable import/export preferences; the input and output paths stay on the
command line.

## Current Profile Shape

The current profile document uses `config_version: 1`:

```json
{
  "config_version": 1,
  "import": {
    "name": "Customers CSV",
    "source_format": "csv",
    "header_row": true,
    "delimiter": ",",
    "native_type_mappings": {
      "created_at": "TIMESTAMPTZ"
    },
    "table_targets": {
      "Customers": "customers"
    }
  },
  "exports": [
    {
      "id": "json-lossless",
      "name": "JSON Lossless",
      "format": "json",
      "output_dir": "exports",
      "include_headers": true,
      "delimiter": ",",
      "include_metadata": true,
      "native_type_mode": "lossless"
    }
  ]
}
```

## Top-Level Fields

### `config_version`

- type: integer
- required: no
- default: `1`
- supported value: `1`

Unsupported versions fail before import work starts.

### `import`

- type: object
- required: no

Current import profile fields:

- `name`: human-readable profile name
- `source_format`: optional source family hint such as `csv`, `excel`,
  `sqlite`, or `sql_dump`
- `header_row`: optional boolean
- `delimiter`: optional delimiter string for delimited imports
- `native_type_mappings`: object mapping column names to DecentDB target types
- `table_targets`: object mapping source object names to target table names
- `write_mode`: optional `create` (default), `append`, `replace`, `ignore`, or
  `upsert`
- `upsert_key_columns`: optional list of target column names used by
  `ignore`/`upsert`

The headless runner validates this profile, reports the profile name, and
applies:

- `header_row` and `delimiter` to the generic import options;
- `native_type_mappings` to the matching source column target type;
- `table_targets` to the matching source table target name (`source_name`, the
  file stem, `source_id`, in that order);
- `write_mode`/`upsert_key_columns` to the request's incremental write mode.
  `append` requires the target file to exist; `replace` drops and recreates the
  selected tables; `ignore` skips existing keys; `upsert` updates them (and
  requires `upsert_key_columns`).

`source_format` is informational in v1 (detection still decides the format).
Names that do not match a source table or column produce a warning on stderr.
The per-table transform plan is not applied headlessly yet; for transforms,
save a recipe and re-run it from the GUI. Unsupported profile versions or
malformed exports fail with exit code `2`.

### `exports`

- type: array
- required: no

Each export profile requires:

- `id`
- `name`
- `format`

Optional export profile fields:

- `output_dir`
- `include_headers`
- `delimiter`
- `include_metadata`
- `native_type_mode`

## Portable single import recipe

`dbench --plan` also accepts a GUI-exported recipe document:

```json
{
  "document_version": 1,
  "recipe": {
    "recipe_version": 1,
    "kind": "import",
    "name": "Customers CSV",
    "replay_mode": "generic",
    "source": { "path": "customers.csv", "format_key": "csv" },
    "target": { "path": "customers.ddb", "replace_existing": true },
    "options": { "headerRow": true, "delimiter": "," },
    "tables": [
      {
        "source_id": "primary_table",
        "source_name": "customers.csv",
        "target_name": "customers",
        "selected": true,
        "columns": [
          {
            "sourceName": "created_at",
            "targetName": "created_at",
            "inferredTargetType": "TEXT",
            "targetType": "TIMESTAMPTZ",
            "containsNulls": false
          }
        ]
      }
    ]
  }
}
```

The CLI still takes `--in` and `--out` from the command line; the recipe only
contributes options, target names, and type mappings. Recipe paths are advisory
and are not required to exist at the CLI location. See ADR-0068.

## Boundaries

These values belong on the CLI, not in the profile:

- input path (`--in`)
- output `.ddb` path (`--out`)
- progress display preferences such as `--silent`
- batch job arrays
- remote URL fetch instructions

## Future Transform Details

Generic import drafts now have a serializable row-local transform plan in code.
When the GUI exposes transform-plan editing and profile export, the profile
schema should be extended from the current compact import/export profile into a
full table/column transform manifest. That future schema must remain versioned
and must fail fast on unknown fields or unsupported transform operations.
