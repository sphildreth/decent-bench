## File-based JSON.CLEF application logging
**Date:** 2026-12-08
**Status:** Accepted (supersedes ADR-0018)

### Decision

Application logging writes one JSON-lines (CLEF-shaped) file per app session to
a configurable log directory, defaulting to `logs/` under the platform app
support directory:

- file name: `decent-bench-<session timestamp>.log`
- one JSON object per line with `@t`, `@l`, `@mt`, and structured properties
  (`category`, `operation`, `databasePath`, `sql`, `elapsedNanos`, `error`,
  and optional `details`)
- verbosity is configurable in `config.toml` (`[logging] verbosity`)
- logging failures are non-fatal
- `Tools → View Logs` opens the log directory

No `decent-bench-log.ddb` database or `app_logs` table is created.

### Rationale

ADR-0018 proposed a DecentDB-backed log store. That design was never
implemented, and the shipped logging path is file-based: a per-session
append-only JSON-lines file that can be tailed, shipped, or read with any
JSON-aware tool. File logging also avoids the recursion hazard of using the
database engine to record failures that occur while opening or querying the
database, and avoids putting operational logs inside the user's data directory.

Keeping an Accepted ADR that describes a different subsystem causes drift
between docs and code, so this ADR records the implemented decision and
supersedes ADR-0018.

### Alternatives Considered

- **Implement ADR-0018 as written.** Rejected: a log database fails exactly
  when it is most needed (native library load failures, unopenable/corrupt
  databases, engine ABI mismatches) and adds a second engine handle to the
  lifecycle.
- **Single flat text log.** Rejected: loses structured fields and makes
  filtering/parsing brittle.
- **Per-workspace logs inside the active database.** Rejected: logs from a
  broken workspace would be unreadable precisely when troubleshooting it, and
  they would pollute user data.

### Trade-offs

- Logs are per-session files and are not automatically rotated or deleted.
  Users manage retention under the log directory.
- There is no built-in SQL query surface over historical logs; users can
  parse the JSON-lines files with external tooling.
- Sensitive SQL text and database paths are recorded (ADR-0018 required SQL
  text). Log files rely on the platform directory permissions; redaction of
  literals remains a follow-up hardening item.

### References

- `apps/decent-bench/lib/app/logging/app_logger.dart`
- `apps/decent-bench/lib/features/workspace/domain/logging_settings_model.dart`
- `apps/decent-bench/lib/features/workspace/presentation/log_viewer_dialog.dart`
- ADR-0018 Database-backed application logging (superseded)
