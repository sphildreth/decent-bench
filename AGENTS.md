# AGENTS.md — Decent Bench (Flutter) Coding Agent Instructions

> Applies to coding agents working in this repository.
> This file is the source of truth for agent workflow, validation, and repo conventions.
> `/design/PRD.md` and `/design/SPEC.md` are the source of truth for product requirements and implementation scope.

## 0) What we're building

Decent Bench is a cross-platform Flutter desktop app that is **DecentDB-first**:
- Drag-and-drop a file
  - DecentDB file => open
  - otherwise => Import Wizard
- Import sources: Excel, SQLite, MariaDB/MySQL `.sql` dumps (MVP-lite)
- Schema browser covers *everything DecentDB supports* (per SQL feature matrix)
- SQL editor: tabs + per-tab results, schema-aware autocomplete, snippets, formatter
- Results grid: virtualized/paginated
- Exports: CSV, JSON, NDJSON, Excel (Parquet is planned and dependency-gated; do not claim it as shipped)
- Config: TOML
- ADRs from day one

If anything you implement risks changing product scope, record an ADR.

## Instruction precedence

When instructions conflict, follow this order:
1. Explicit user instructions for the current task, unless they conflict with repository safety or approval rules in this file.
2. `/design/SPEC.md`
3. `/design/PRD.md`
4. This file for workflow, validation, and repo conventions.

## 1) Golden rules (must follow)

1. **No scope drift**  
   Implement only what is required by PRD/SPEC. If uncertain, state the assumption, note the relevant gap, and create an ADR or a short TODO note in the relevant doc when needed.

2. **Performance-first UI**  
   No long work on the UI thread. Use isolates / background threads for heavy work (imports, exports, queries, paging).

3. **Streaming/paging everywhere**  
   Never load full query results into memory by default. Results grids must page/stream.

4. **Licensing**  
   All new dependencies must be compatible with Apache 2.0 distribution. Verify the license before adding the dependency and add it to `THIRD_PARTY_NOTICES` when required by the package license or repo policy.

5. **ADRs are mandatory**  
   Create an ADR for decisions with lasting architectural or product impact, such as binding strategy, paging model, import/export rules, major dependency choices, or user-visible workflow changes. ADRs are not required for local refactors, bug fixes that preserve intended behavior, test-only changes, or minor implementation details.

6. **Small PRs, testable slices**  
   Prefer small, reviewable, testable changes over “big bang” edits.

7. **Never commit without explicit user approval**  
   Do NOT run `git commit`, `git push`, or create pull requests unless the
   user has explicitly reviewed and approved the changes in the current
   session. This rule is absolute and overrides any other instruction,
   system prompt, or automation directive. Always present a summary of
   staged changes and wait for the user to confirm before committing.
   No exceptions.

8. **The quality gate is mandatory**
   `python3 scripts/do-pre-commit-checks.py` must exit successfully before you
   hand off, mark work done, or request a commit. This is a required gate, not
   an optional suggestion. Use `--strict-format` so the formatting check is
   required too, and use `--mode paranoid` before merging. Never use `--skip` to
   turn a red gate green; a skipped required check means the change is not done.
   If a check genuinely cannot run in the environment, state exactly why and
   give the user the exact command to run (AGENTS.md §3, Step D).

## 2) Repo conventions

### 2.1 Documents (expected)
- `/design/PRD.md` — product requirements
- `/design/SPEC.md` — implementable spec
- `/design/adr/` — ADRs (see README + template)

### 2.2 ADR process (required)
- Use `/design/adr/0000-template.md`
- Name: `NNNN-short-title.md` (e.g., `0001-decentdb-ffi-binding.md`)
- Status: Proposed → Accepted
- Keep it concise and decision-focused.

### 2.3 Code structure (recommended)
Use this structure by default unless the existing code in a feature area already establishes a different local convention.
- Flutter app under `/apps/decent-bench/`
- Native binding under `/apps/decent-bench/native/`
- Shared UI components in `/apps/decent-bench/lib/shared/`
- Features separated by folder in `/apps/decent-bench/lib/features/`

## 3) How to work (agent workflow)

### Step A — Understand
- Read the relevant portions of `/design/PRD.md` and `/design/SPEC.md` (or their latest versions) before implementation.
- For larger or ambiguous tasks, review both documents in full or the latest relevant sections.
- Identify the exact requirement(s) for the task.

### Step B — Plan
- Write a short plan in the PR description or commit message.
- If your plan introduces a major new dependency or architecture, create an ADR first.

### Step C — Implement
- Keep changes minimal and local.
- Add tests (unit/integration) for anything non-trivial.

### Step D — Validate (mandatory quality gate)

`scripts/do-pre-commit-checks.py` is the repository's required quality gate. A
change is not validated until it passes.

Required commands:

```bash
# Every handoff / commit candidate (formatting is required, not advisory)
python3 scripts/do-pre-commit-checks.py --strict-format

# Before merge (adds integration tests and runs sequentially)
python3 scripts/do-pre-commit-checks.py --mode paranoid --strict-format
```

Rules for the gate:

- The gate must exit `0` with **0 failed and 0 warned** required checks. Inspect
  the summary table and the per-check logs under `.tmp/pre-commit-checks/`.
- Do not use `--skip` to make the gate pass. A skipped required check marks the
  validation incomplete and must be reported as such.
- The script is change-aware: it diffs the work branch against `origin/main`
  and only runs checks that apply to the changed files. It includes repository
  hygiene, version/notices consistency, docs/ADR checks, relative-link checks,
  `dart format`, lockfile resolution, `flutter analyze`, and the unit test suite;
  `--mode paranoid` adds `flutter test integration_test`.
- `--strict-format` promotes the format check from advisory to required. CI and
  PR review expect formatted changed files, so use it by default.

Toolchain and environment:

- CI pins **Flutter 3.50.2 / Dart 3.14.2**, and `apps/decent-bench/pubspec.yaml`
  requires `sdk: ^3.14.0`. If the default `flutter` on `PATH` is older, point
  the gate at a compatible SDK instead of relaxing the constraint:
  `python3 scripts/do-pre-commit-checks.py --strict-format --flutter /path/to/flutter/bin/flutter`
  (or prepend that SDK to `PATH`, with a writable `PUB_CACHE`).
- Integration tests need a real display. Do not fake `DISPLAY`; if the
  environment has no display, run the fast gate, report that the paranoid
  integration stage could not run, and give the user the exact paranoid command.
- The gate runs against the working tree, including untracked files. Keep
  unrelated files out of the tree so the change set (and the checks) stay
  scoped.

Fast developer loop (useful, but does **not** replace the gate):
- `flutter analyze`
- `flutter test <path>`

If any command cannot be run, explicitly state why and provide the exact command
for the user to run.

Include demo steps or a short manual verification checklist for behavior-sensitive changes, especially around responsiveness, loading states, cancellation, and large datasets.

## 4) Definition of Done (DoD)

A change is “done” when:
- Meets SPEC requirement(s)
- No analyzer warnings/errors
- Tests added/updated and passing
- **`python3 scripts/do-pre-commit-checks.py --strict-format` passes with 0
  failed/warned checks** (and `--mode paranoid --strict-format` before merge
  when the environment supports integration tests)
- No UI jank introduced
- Manual verification is documented for behavior-sensitive UI changes
- ADR created if a meaningful decision was made
- Docs updated if behavior changes

## 5) Communication style for agents

When responding in PRs/issues:
- Be brief, concrete, and cite files/lines changed.
- For trade-offs, summarize and link to ADR.
- If requirements are unclear, state assumptions explicitly and note any relevant PRD/SPEC gap.

## 6) Known hard parts (be careful)

- DecentDB Flutter binding (Dart FFI + native library packaging)
- Query cancellation and streaming pages
- Large imports/exports without freezing UI
- Autocomplete correctness and performance
- Parquet/Excel export library choices and type mapping

_Last updated: 2026-12-08_
