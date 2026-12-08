#!/usr/bin/env python3
"""Run Decent Bench quality prechecks before committing.

The script inspects the changes on the current work branch (committed,
staged, unstaged, and untracked) relative to a base ref, then runs the quality
checks that apply to those changes.

Design notes
------------
* Checks are grouped into sequential stages; independent checks inside a
  stage run in parallel on a thread pool.
* The default ``fast`` mode runs hygiene, analysis, and unit tests. The
  ``paranoid`` mode adds integration tests and runs sequentially.
* Checks that are not relevant to the change set (for example a Markdown link
  check when no Markdown changed) are reported as ``n/a`` rather than skipped.
* Advisory checks (formatting, changelog/doc reminders) are reported but do
  not fail the run unless the related strict flag is passed.
* ``--skip`` is the only way to exclude a required check; the summary marks
  the validation as incomplete when a required check is skipped.
* Every command's full output is written to
  ``.tmp/pre-commit-checks/<timestamp>/<check>.log``.

Examples
--------
    python3 scripts/do-pre-commit-checks.py
    python3 scripts/do-pre-commit-checks.py --mode paranoid
    python3 scripts/do-pre-commit-checks.py --list
    python3 scripts/do-pre-commit-checks.py --only dart-analyze --only flutter-test
    python3 scripts/do-pre-commit-checks.py --base origin/main --strict-format
    python3 scripts/do-pre-commit-checks.py --self-test
"""

from __future__ import annotations

import argparse
import contextlib
import json
import math
import os
import platform
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from dataclasses import dataclass, field
from pathlib import Path
from typing import Callable, Iterable, Sequence

try:  # pragma: no cover - optional pretty output
    from rich.console import Console
    from rich.table import Table

    HAS_RICH = True
except ImportError:  # pragma: no cover - plain fallback
    HAS_RICH = False

REPO_ROOT = Path(__file__).resolve().parents[1]
APP_ROOT = REPO_ROOT / "apps" / "decent-bench"
LOG_ROOT = REPO_ROOT / ".tmp" / "pre-commit-checks"

STATUS_GLYPHS = {
    "pending": "·",
    "running": "…",
    "passed": "✓",
    "warned": "!",
    "failed": "✗",
    "n/a": "-",
    "skipped": "○",
    "cancelled": "○",
}
STATUS_COLORS = {
    "passed": "\033[32m",
    "warned": "\033[33m",
    "failed": "\033[31m",
    "n/a": "\033[2m",
    "skipped": "\033[33m",
    "cancelled": "\033[33m",
}


# ─── Data model ──────────────────────────────────────────────────────────────


@dataclass(frozen=True)
class ChangeSet:
    base: str
    base_sha: str
    changed: tuple[str, ...]
    untracked: tuple[str, ...]
    diff_text: str

    def touches(self, *prefixes: str) -> bool:
        return any(path.startswith(prefix) for path in self.changed for prefix in prefixes)

    def has_suffix(self, *suffixes: str) -> bool:
        return any(path.endswith(suffix) for path in self.changed for suffix in suffixes)


@dataclass
class Context:
    flutter: str | None
    dart: str | None
    color: bool
    require_native: bool


@dataclass
class Check:
    key: str
    title: str
    stage: int
    command: str | None = None
    func: Callable[[Context, ChangeSet], list[str]] | None = None
    cwd: Path = REPO_ROOT
    env: dict[str, str] = field(default_factory=dict)
    modes: tuple[str, ...] = ("fast", "paranoid")
    advisory: bool = False
    timeout_seconds: float = 1800.0
    applies: Callable[[ChangeSet], bool] | None = None
    requires: tuple[str, ...] = ()

    def applies_to(self, changes: ChangeSet) -> bool:
        return self.applies is None or self.applies(changes)


@dataclass
class CheckState:
    check: Check
    status: str = "pending"
    elapsed: float = 0.0
    return_code: int | None = None
    detail: str = ""
    log_path: Path | None = None


class Cancelled(Exception):
    pass


# ─── Process management ──────────────────────────────────────────────────────


_cancel = threading.Event()
_abort = threading.Event()
_running: set[subprocess.Popen] = set()
_running_lock = threading.Lock()
_print_lock = threading.Lock()


def _stop_process(process: subprocess.Popen) -> None:
    with contextlib.suppress(ProcessLookupError):
        if platform.system() == "Windows":
            process.terminate()
        else:
            os.killpg(os.getpgid(process.pid), signal.SIGTERM)
    try:
        process.wait(timeout=5)
    except subprocess.TimeoutExpired:
        with contextlib.suppress(ProcessLookupError):
            if platform.system() == "Windows":
                process.kill()
            else:
                os.killpg(os.getpgid(process.pid), signal.SIGKILL)


def _handle_signal(signum: int, frame: object) -> None:  # noqa: ARG001
    _cancel.set()
    with _running_lock:
        processes = list(_running)
    for process in processes:
        _stop_process(process)


def _run_command(
    command: str,
    cwd: Path,
    env: dict[str, str],
    timeout: float,
    log_path: Path,
) -> int:
    log_path.parent.mkdir(parents=True, exist_ok=True)
    with log_path.open("w", encoding="utf-8") as log:
        log.write(f"$ {command}\n\n")
        log.flush()
        process = subprocess.Popen(
            command,
            shell=True,
            cwd=str(cwd),
            env=env,
            stdout=log,
            stderr=subprocess.STDOUT,
            text=True,
            start_new_session=platform.system() != "Windows",
        )
        with _running_lock:
            _running.add(process)
        try:
            while True:
                if _cancel.is_set():
                    _stop_process(process)
                    raise Cancelled()
                try:
                    return process.wait(timeout=0.2)
                except subprocess.TimeoutExpired:
                    if time.monotonic() - _started_at(process) > timeout:
                        _stop_process(process)
                        return 124
        finally:
            with _running_lock:
                _running.discard(process)
            _PROCESS_STARTED.pop(process.pid, None)


_PROCESS_STARTED: dict[int, float] = {}


def _started_at(process: subprocess.Popen) -> float:
    return _PROCESS_STARTED.setdefault(process.pid, time.monotonic())


# ─── Git/change helpers ──────────────────────────────────────────────────────


def _git(*args: str, check: bool = True) -> str:
    result = subprocess.run(
        ["git", *args],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
        check=False,
    )
    if check and result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} failed: {result.stderr.strip()}")
    return result.stdout


def _ref_exists(ref: str) -> bool:
    return (
        subprocess.run(
            ["git", "rev-parse", "--verify", "--quiet", ref],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
        ).returncode
        == 0
    )


def resolve_base(explicit: str | None) -> str:
    if explicit:
        if not _ref_exists(explicit):
            raise SystemExit(f"--base ref not found: {explicit}")
        return explicit
    for candidate in ("origin/main", "main"):
        if _ref_exists(candidate):
            return candidate
    return "HEAD"


def _merge_base(base: str) -> str:
    result = subprocess.run(
        ["git", "merge-base", "HEAD", base],
        cwd=str(REPO_ROOT),
        capture_output=True,
        text=True,
    )
    if result.returncode == 0 and result.stdout.strip():
        return result.stdout.strip()
    return base


def collect_changes(base: str) -> ChangeSet:
    base_sha = _merge_base(base)
    diff_output = _git("diff", "--name-only", "--diff-filter=ACMRTUXB", base_sha)
    tracked = [line for line in diff_output.splitlines() if line.strip()]
    untracked_output = _git("ls-files", "--others", "--exclude-standard")
    untracked = [line for line in untracked_output.splitlines() if line.strip()]
    diff_text = _git("diff", base_sha, "--", ".")
    for path in untracked:
        file_path = REPO_ROOT / path
        if not file_path.is_file() or not _looks_textual(path):
            continue
        try:
            if file_path.stat().st_size > 2 * 1024 * 1024:
                continue
            content = file_path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        diff_text += f"\n+++ b/{path}\n"
        for line in content.splitlines():
            diff_text += f"+{line}\n"
    changed = tuple(sorted({*tracked, *untracked}))
    return ChangeSet(
        base=base,
        base_sha=base_sha,
        changed=changed,
        untracked=tuple(sorted(untracked)),
        diff_text=diff_text,
    )


def _read(rel_path: str) -> str:
    try:
        return (REPO_ROOT / rel_path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def _is_dart_change(changes: ChangeSet) -> bool:
    return changes.has_suffix(".dart") or any(
        path in {"apps/decent-bench/pubspec.yaml", "apps/decent-bench/pubspec.lock"}
        for path in changes.changed
    )


# ─── Internal checks ─────────────────────────────────────────────────────────


def check_conflict_markers(ctx: Context, changes: ChangeSet) -> list[str]:
    issues: list[str] = []
    for rel_path in changes.changed:
        if not _looks_textual(rel_path):
            continue
        text = _read(rel_path)
        for number, line in enumerate(text.splitlines(), start=1):
            if line.startswith("<<<<<<<") or line.startswith(">>>>>>>"):
                issues.append(f"{rel_path}:{number}: merge conflict marker: {line.strip()}")
    return issues


def check_artifacts(ctx: Context, changes: ChangeSet) -> list[str]:
    issues: list[str] = []
    artifact_re = re.compile(
        r"(^|/)(build|coverage|\.dart_tool|\.tmp|logs|node_modules)/"
        r"|(^|/)\.DS_Store$"
        r"|\.log$|\.dill$|\.snapshot$"
    )
    for rel_path in changes.changed:
        if artifact_re.search(rel_path):
            issues.append(f"{rel_path}: generated/ignored artifact must not be committed")
        if rel_path.endswith((".ddb", ".ddb.wal", ".ddb.sync-journal", ".ddb.coord")) and not rel_path.startswith(
            "test-data/"
        ):
            issues.append(f"{rel_path}: database files must not be committed (use test-data/ for fixtures)")
    return issues


def check_large_files(ctx: Context, changes: ChangeSet) -> list[str]:
    issues: list[str] = []
    limit = 5 * 1024 * 1024
    for rel_path in changes.changed:
        if rel_path.startswith(("test-data/", "assets/", "apps/decent-bench/assets/")):
            continue
        path = REPO_ROOT / rel_path
        try:
            size = path.stat().st_size
        except OSError:
            continue
        if size > limit:
            issues.append(f"{rel_path}: {size / (1024 * 1024):.1f} MiB exceeds the 5 MiB commit limit")
    return issues


_SECRET_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("private key block", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("AWS access key id", re.compile(r"\bAKIA[0-9A-Z]{16}\b")),
    ("GitHub token", re.compile(r"\b(?:ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{20,})\b")),
    ("Slack token", re.compile(r"\bxox[baprs]-[A-Za-z0-9-]{10,}\b")),
    ("OpenAI-style API key", re.compile(r"\bsk-[A-Za-z0-9]{32,}\b")),
)


def _added_lines(diff_text: str) -> Iterable[tuple[str, str]]:
    current = "<unknown>"
    for line in diff_text.splitlines():
        if line.startswith("+++ b/"):
            current = line[len("+++ b/") :]
            continue
        if line.startswith("+") and not line.startswith("+++"):
            yield current, line[1:]


def check_secrets(ctx: Context, changes: ChangeSet) -> list[str]:
    issues: list[str] = []
    seen: set[tuple[str, str]] = set()
    for rel_path, line in _added_lines(changes.diff_text):
        # The scanner's own pattern definitions and self-test fixtures are not
        # secrets.
        if rel_path == "scripts/do-pre-commit-checks.py":
            continue
        for label, pattern in _SECRET_PATTERNS:
            if pattern.search(line):
                key = (rel_path, label)
                if key in seen:
                    continue
                seen.add(key)
                issues.append(f"{rel_path}: possible {label} in added content")
    return issues


def _pubspec_dependencies(text: str) -> dict[str, str]:
    """Return direct runtime dependency names mapped to their constraint."""
    deps: dict[str, str] = {}
    section: str | None = None
    for raw_line in text.splitlines():
        if not raw_line.strip() or raw_line.lstrip().startswith("#"):
            continue
        if not raw_line.startswith(" "):
            section = raw_line.split(":", 1)[0].strip()
            continue
        if section != "dependencies":
            continue
        match = re.match(r"^  ([A-Za-z0-9_]+):\s*(.*)$", raw_line)
        if match:
            name, constraint = match.group(1), match.group(2).strip()
            if name == "flutter":
                continue
            deps[name] = constraint
    return deps


def _lock_versions(text: str) -> dict[str, str]:
    versions: dict[str, str] = {}
    name: str | None = None
    for line in text.splitlines():
        match = re.match(r"^  ([A-Za-z0-9_]+):\s*$", line)
        if match:
            name = match.group(1)
            continue
        match = re.match(r'^\s+version: "([^"]+)"', line)
        if match and name:
            versions[name] = match.group(1)
            name = None
    return versions


def _notice_versions(text: str) -> dict[str, str]:
    """Parse ``- `name` `` notice entries and their declared version.

    Entries may put the version on the same line (``- `archive` `3.6.1```) or
    inside the block (``- `decentdb` ... ref `v2.17.0```).
    """
    versions: dict[str, str] = {}
    blocks = re.split(r"\n(?=- `)", text)
    for block in blocks:
        match = re.match(r"- `([A-Za-z0-9_]+)`", block)
        if not match:
            continue
        name = match.group(1)
        same_line = re.match(r"- `[A-Za-z0-9_]+` `([^`]+)`", block)
        if same_line:
            versions[name] = same_line.group(1)
            continue
        version = re.search(r"v?([0-9]+\.[0-9]+\.[0-9]+)", block)
        if version:
            versions[name] = version.group(1)
    return versions


def check_third_party_notices(ctx: Context, changes: ChangeSet) -> list[str]:
    issues: list[str] = []
    pubspec = _read("apps/decent-bench/pubspec.yaml")
    lock = _lock_versions(_read("apps/decent-bench/pubspec.lock"))
    notices = _notice_versions(_read("THIRD_PARTY_NOTICES.md"))
    deps = _pubspec_dependencies(pubspec)

    if not deps:
        return ["could not parse dependencies from apps/decent-bench/pubspec.yaml"]
    for name in sorted(deps):
        if name not in notices:
            issues.append(f"THIRD_PARTY_NOTICES.md: missing entry for runtime dependency `{name}`")
            continue
        locked = lock.get(name)
        if locked and notices[name] != locked:
            issues.append(
                f"THIRD_PARTY_NOTICES.md: `{name}` is listed as `{notices[name]}` "
                f"but pubspec.lock resolves `{locked}`"
            )
    return issues


def check_version_sync(ctx: Context, changes: ChangeSet) -> list[str]:
    issues: list[str] = []
    pubspec_match = re.search(
        r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+[0-9]+)?\s*$",
        _read("apps/decent-bench/pubspec.yaml"),
        re.MULTILINE,
    )
    app_match = re.search(
        r"kDecentBenchVersion\s*=\s*'([^']+)'",
        _read("apps/decent-bench/lib/app/app_metadata.dart"),
    )
    if not pubspec_match:
        return ["apps/decent-bench/pubspec.yaml: version is missing or not semver"]
    version = pubspec_match.group(1)
    if not app_match:
        return ["apps/decent-bench/lib/app/app_metadata.dart: kDecentBenchVersion not found"]
    if app_match.group(1) != version:
        issues.append(
            f"kDecentBenchVersion is {app_match.group(1)} but pubspec.yaml is {version}"
        )
    runner_rc = _read("apps/decent-bench/windows/runner/Runner.rc")
    runner_match = re.search(r'#define VERSION_AS_STRING "([^"]+)"', runner_rc)
    if runner_match and runner_match.group(1) != version:
        issues.append(
            f"windows/runner/Runner.rc fallback is {runner_match.group(1)} but pubspec.yaml is {version}"
        )
    app_readme = _read("apps/decent-bench/README.md")
    readme_match = re.search(r"Bench `([0-9]+\.[0-9]+\.[0-9]+)`", app_readme)
    if readme_match and readme_match.group(1) != version:
        issues.append(
            f"apps/decent-bench/README.md mentions {readme_match.group(1)} but pubspec.yaml is {version}"
        )
    return issues


_LINK_RE = re.compile(r"\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")


def check_docs_links(ctx: Context, changes: ChangeSet) -> list[str]:
    issues: list[str] = []
    for rel_path in changes.changed:
        if not rel_path.endswith(".md"):
            continue
        if rel_path.startswith(".github/instructions/"):
            continue
        text = _read(rel_path)
        for match in _LINK_RE.finditer(text):
            target = match.group(1).strip()
            if target.startswith(("http://", "https://", "mailto:", "#", "~")):
                continue
            if target.startswith("/"):
                issues.append(f"{rel_path}: absolute local link `{target}`")
                continue
            clean = target.split("#", 1)[0].split("?", 1)[0]
            if not clean:
                continue
            resolved = (REPO_ROOT / rel_path).parent / clean
            if not resolved.exists():
                issues.append(f"{rel_path}: broken relative link `{target}`")
    return issues


_ADR_NAME_RE = re.compile(r"^(\d{4})-[a-z0-9-]+\.md$")
_ADR_STATUS_RE = re.compile(
    r"^\*\*Status:\*\*\s+(Proposed|Accepted|Superseded|Rejected)\b", re.MULTILINE
)
_ADR_DATE_RE = re.compile(r"^\*\*Date:\*\*\s+\d{4}-\d{2}-\d{2}\s*$", re.MULTILINE)


def check_adr_format(ctx: Context, changes: ChangeSet) -> list[str]:
    issues: list[str] = []
    adr_dir = REPO_ROOT / "design" / "adr"
    seen: dict[str, str] = {}
    for path in sorted(adr_dir.glob("[0-9][0-9][0-9][0-9]-*.md")):
        number = path.name[:4]
        if number in seen:
            issues.append(f"design/adr: duplicate ADR number {number} ({seen[number]} and {path.name})")
        seen[number] = path.name
    for rel_path in changes.changed:
        if not rel_path.startswith("design/adr/"):
            continue
        name = Path(rel_path).name
        if name in {"README.md", "0000-template.md"}:
            continue
        match = _ADR_NAME_RE.match(name)
        if not match:
            issues.append(f"{rel_path}: ADR filename must be NNNN-short-title.md")
        text = _read(rel_path)
        if not _ADR_DATE_RE.search(text):
            issues.append(f"{rel_path}: missing `**Date:** YYYY-MM-DD`")
        if not _ADR_STATUS_RE.search(text):
            issues.append(
                f"{rel_path}: missing `**Status:** Proposed|Accepted|Superseded|Rejected`"
            )
        if not re.search(r"^#{2,3}\s+Decision\s*$", text, re.MULTILINE):
            issues.append(f"{rel_path}: missing `## Decision`/`### Decision` section")
    return issues


def check_docs_scope(ctx: Context, changes: ChangeSet) -> list[str]:
    lib_changed = any(path.startswith("apps/decent-bench/lib/") for path in changes.changed)
    if not lib_changed:
        return []
    if changes.touches("design/", "CHANGELOG.md", "README.md", "AGENTS.md"):
        return []
    return [
        "library code changed without a design, changelog, or documentation update; "
        "confirm this is a pure refactor or document the behavior change"
    ]


# ─── Text/binary helper ──────────────────────────────────────────────────────

_TEXT_EXTENSIONS = {
    ".dart",
    ".md",
    ".py",
    ".yaml",
    ".yml",
    ".toml",
    ".json",
    ".txt",
    ".sh",
    ".rc",
    ".xml",
    ".css",
    ".html",
    ".js",
    ".ts",
    ".gradle",
    ".cmake",
}


def _looks_textual(rel_path: str) -> bool:
    return Path(rel_path).suffix.lower() in _TEXT_EXTENSIONS or Path(rel_path).name in {
        "LICENSE",
        "AGENTS.md",
        "Makefile",
        "Dockerfile",
    }


# ─── Check registry ──────────────────────────────────────────────────────────


def check_format(ctx: Context, changes: ChangeSet) -> list[str]:
    if not ctx.dart:
        return ["Dart SDK not found"]
    files = [
        rel_path
        for rel_path in changes.changed
        if rel_path.endswith(".dart") and (REPO_ROOT / rel_path).is_file()
    ]
    if not files:
        return []
    try:
        result = subprocess.run(
            [
                ctx.dart,
                "format",
                "--output=none",
                "--set-exit-if-changed",
                *files,
            ],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
            timeout=300,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        return [f"could not run dart format: {error}"]
    if result.returncode == 0:
        return []
    lines = [
        line.strip()
        for line in (result.stdout + result.stderr).splitlines()
        if line.strip()
    ]
    changed = [
        line.split("Changed ", 1)[1].strip()
        for line in lines
        if line.startswith("Changed ")
    ]
    if changed:
        shown = ", ".join(changed[:5])
        suffix = f", and {len(changed) - 5} more" if len(changed) > 5 else ""
        return [
            f"{len(changed)} Dart file(s) would be reformatted: {shown}{suffix}"
        ]
    return lines[:20] or ["dart format reported unformatted files"]


def _flutter_path(ctx: Context) -> str:
    # Build the command even when the SDK is missing so `--list` works and the
    # preflight can report a clean error instead of a traceback.
    return shlex.quote(ctx.flutter or "flutter")


def _flutter_env(ctx: Context) -> dict[str, str]:
    env: dict[str, str] = {}
    if ctx.require_native:
        env["REQUIRE_NATIVE"] = "1"
    return env


def build_checks(ctx: Context, args: argparse.Namespace) -> list[Check]:
    return [
        # ── Stage 0: repository hygiene ──────────────────────────────────
        Check(
            key="whitespace",
            title="Whitespace and conflict errors in diff",
            stage=0,
            command="git diff --check && git diff --cached --check",
            requires=("git",),
        ),
        Check(
            key="conflict-markers",
            title="No merge conflict markers",
            stage=0,
            func=check_conflict_markers,
            requires=("git",),
        ),
        Check(
            key="artifacts",
            title="No generated artifacts or database files",
            stage=0,
            func=check_artifacts,
            requires=("git",),
        ),
        Check(
            key="large-files",
            title="No oversized committed files",
            stage=0,
            func=check_large_files,
            requires=("git",),
        ),
        Check(
            key="secrets",
            title="No high-confidence secrets in added lines",
            stage=0,
            func=check_secrets,
            requires=("git",),
        ),
        Check(
            key="version-sync",
            title="Version sources agree (pubspec/metadata/runner/readme)",
            stage=0,
            func=check_version_sync,
        ),
        Check(
            key="third-party-notices",
            title="Runtime dependencies are in THIRD_PARTY_NOTICES with locked versions",
            stage=0,
            func=check_third_party_notices,
        ),
        Check(
            key="docs-links",
            title="Relative Markdown links resolve",
            stage=0,
            func=check_docs_links,
            applies=lambda changes: changes.has_suffix(".md"),
        ),
        Check(
            key="adr-format",
            title="New/changed ADRs have date, status, and decision",
            stage=0,
            func=check_adr_format,
            applies=lambda changes: changes.touches("design/adr/"),
        ),
        Check(
            key="docs-scope",
            title="Library changes come with documentation",
            stage=0,
            func=check_docs_scope,
            advisory=True,
        ),
        Check(
            key="format",
            title="Changed Dart files are formatted",
            stage=0,
            func=check_format,
            advisory=not args.strict_format,
            applies=lambda changes: changes.has_suffix(".dart"),
            requires=("dart",),
        ),
        # ── Stage 1: dependency + static analysis ───────────────────────
        Check(
            key="pub-lockfile",
            title="Dependencies resolve from the committed lockfile",
            stage=1,
            command=f"{_flutter_path(ctx)} pub get --enforce-lockfile",
            cwd=APP_ROOT,
            applies=_is_dart_change,
            requires=("flutter",),
            timeout_seconds=600,
        ),
        Check(
            key="dart-analyze",
            title="flutter analyze",
            stage=1,
            command=f"{_flutter_path(ctx)} analyze",
            cwd=APP_ROOT,
            applies=_is_dart_change,
            requires=("flutter",),
            timeout_seconds=900,
        ),
        # ── Stage 2: tests ──────────────────────────────────────────────
        Check(
            key="flutter-test",
            title="flutter test (randomized order)",
            stage=2,
            command=f"{_flutter_path(ctx)} test --test-randomize-ordering-seed random --timeout 180s",
            cwd=APP_ROOT,
            env=_flutter_env(ctx),
            applies=_is_dart_change,
            requires=("flutter",),
            timeout_seconds=1800,
        ),
        # ── Stage 3: paranoid-only integration pass ─────────────────────
        Check(
            key="integration-test",
            title="flutter test integration_test",
            stage=3,
            command=f"{_flutter_path(ctx)} test integration_test",
            cwd=APP_ROOT,
            env=_flutter_env(ctx),
            modes=("paranoid",),
            requires=("flutter",),
            timeout_seconds=1800,
            applies=lambda changes: platform.system() == "Windows"
            or bool(os.environ.get("DISPLAY"))
            or platform.system() == "Darwin",
        ),
    ]


# ─── Execution ───────────────────────────────────────────────────────────────


def _color(text: str, status: str, enabled: bool) -> str:
    if not enabled:
        return text
    code = STATUS_COLORS.get(status, "")
    return f"{code}{text}\033[0m" if code else text


def _run_state(
    state: CheckState,
    ctx: Context,
    changes: ChangeSet,
    log_root: Path,
) -> CheckState:
    check = state.check
    if not check.applies_to(changes):
        state.status = "n/a"
        state.detail = "no relevant changes"
        return state
    started = time.monotonic()
    try:
        if check.func is not None:
            issues = check.func(ctx, changes)
            state.return_code = 0 if not issues else 1
            state.detail = "; ".join(issues)
        else:
            assert check.command is not None
            env = os.environ.copy()
            env.update(check.env)
            if not ctx.color:
                env["NO_COLOR"] = "1"
            log_path = log_root / f"{check.key}.log"
            state.log_path = log_path
            state.return_code = _run_command(
                check.command,
                check.cwd,
                env,
                args_timeout(state.check.timeout_seconds),
                log_path,
            )
            state.detail = _first_failure_line(log_path) if state.return_code else ""
    except Cancelled:
        state.status = "cancelled"
        state.return_code = 130
        state.elapsed = time.monotonic() - started
        return state
    except Exception as error:  # noqa: BLE001 - report, don't crash the runner
        state.return_code = 1
        state.detail = f"check raised {type(error).__name__}: {error}"
    state.elapsed = time.monotonic() - started
    if state.return_code == 0:
        state.status = "passed"
    elif state.check.advisory:
        state.status = "warned"
    else:
        state.status = "failed"
    return state


_TIMEOUT_OVERRIDE: float | None = None


def args_timeout(default: float) -> float:
    return _TIMEOUT_OVERRIDE if _TIMEOUT_OVERRIDE is not None else default


def _first_failure_line(log_path: Path | None) -> str:
    if log_path is None or not log_path.exists():
        return ""
    lines = [
        line.strip()
        for line in log_path.read_text(encoding="utf-8", errors="replace").splitlines()
        if line.strip()
    ]
    for line in reversed(lines):
        if any(token in line.lower() for token in ("error", "failed", "exception")):
            return line[:300]
    return lines[-1][:300] if lines else ""


def _tail(log_path: Path | None, max_lines: int = 40) -> str:
    if log_path is None or not log_path.exists():
        return ""
    lines = log_path.read_text(encoding="utf-8", errors="replace").splitlines()
    return "\n".join(lines[-max_lines:])


def _announce(index: int, total: int, state: CheckState, color: bool, quiet: bool) -> None:
    if quiet:
        return
    glyph = STATUS_GLYPHS.get(state.status, "?")
    label = _color(f"{glyph} {state.status.upper():<8}", state.status, color)
    timing = f"{state.elapsed:5.1f}s" if state.status not in {"pending", "running"} else "     "
    with _print_lock:
        print(f"[{index:>2}/{total:<2}] {label} {state.check.key:<22} {timing}  {state.check.title}")
        if state.detail and state.status in {"failed", "warned"}:
            print(f"          └─ {state.detail}")


# ─── Toolchain ───────────────────────────────────────────────────────────────


def resolve_flutter(explicit: str | None) -> str | None:
    candidates: list[str] = []
    if explicit:
        candidates.append(explicit)
    for env_name in ("FLUTTER_BIN", "FLUTTER_ROOT"):
        value = os.environ.get(env_name)
        if not value:
            continue
        if env_name == "FLUTTER_ROOT":
            candidates.append(str(Path(value) / "bin" / "flutter"))
        else:
            candidates.append(value)
    found = shutil.which("flutter")
    if found:
        candidates.append(found)
    home = Path.home()
    candidates.extend(
        str(path)
        for path in (
            REPO_ROOT / ".tmp" / "toolchains" / "flutter" / "bin" / "flutter",
            home / "develop" / "flutter" / "bin" / "flutter",
            home / "flutter" / "bin" / "flutter",
            Path("/opt/flutter/bin/flutter"),
        )
    )
    for candidate in candidates:
        path = Path(candidate).expanduser()
        if path.is_file() and os.access(path, os.X_OK):
            return str(path)
    return None


def resolve_dart(flutter: str | None) -> str | None:
    if flutter:
        dart = Path(flutter).resolve().parent / "cache" / "dart-sdk" / "bin" / "dart"
        if dart.is_file():
            return str(dart)
    return shutil.which("dart")


def validate_flutter(flutter: str) -> tuple[bool, str]:
    try:
        result = subprocess.run(
            [flutter, "--version"],
            capture_output=True,
            text=True,
            timeout=180,
            cwd=str(REPO_ROOT),
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        return False, f"could not run {flutter} --version: {error}"
    if result.returncode != 0:
        message = (result.stderr or result.stdout).strip().splitlines()
        return False, f"{flutter} --version failed: {message[-1] if message else 'unknown error'}"
    version_line = next(
        (
            line.strip()
            for line in result.stdout.splitlines()
            if line.strip().startswith("Flutter ")
        ),
        "Flutter (version output not recognized)",
    )
    return True, version_line


# ─── Selection ───────────────────────────────────────────────────────────────


def select_checks(all_checks: Sequence[Check], only: Sequence[str], mode: str) -> list[Check]:
    if only:
        selected = set(only)
        unknown = sorted(selected - {check.key for check in all_checks})
        if unknown:
            raise SystemExit(f"Unknown check key(s): {', '.join(unknown)}")
        return [check for check in all_checks if check.key in selected]
    return [check for check in all_checks if mode in check.modes]


def _list_checks(checks: Sequence[Check], color: bool) -> int:
    if HAS_RICH:
        console = Console(width=max(110, shutil.get_terminal_size((120, 24)).columns))
        table = Table(title="Decent Bench pre-commit checks", expand=True)
        table.add_column("Key", style="cyan", no_wrap=True)
        table.add_column("Stage", justify="center", no_wrap=True)
        table.add_column("Modes", no_wrap=True)
        table.add_column("Required", no_wrap=True)
        table.add_column("Title", overflow="fold", ratio=1)
        for check in checks:
            table.add_row(
                check.key,
                str(check.stage),
                ",".join(check.modes),
                "no (advisory)" if check.advisory else "yes",
                check.title,
            )
        console.print(table)
        return 0
    print(f"{'KEY':<22} {'STAGE':<6} {'MODES':<16} {'REQUIRED':<13} TITLE")
    for check in checks:
        print(
            f"{check.key:<22} {check.stage:<6} {','.join(check.modes):<16} "
            f"{'no (advisory)' if check.advisory else 'yes':<13} {check.title}"
        )
    return 0


# ─── Self-test ───────────────────────────────────────────────────────────────


def _self_test() -> int:
    failures: list[str] = []

    def expect(name: str, condition: bool, detail: str = "") -> None:
        if condition:
            print(f"  ✓ {name}")
        else:
            failures.append(f"{name}: {detail}")
            print(f"  ✗ {name} {detail}")

    print("self-test: version/notice/link/adr helpers")
    deps = _pubspec_dependencies(
        "name: x\ndependencies:\n  flutter:\n    sdk: flutter\n  path: ^1.9.0\n"
        "  decentdb:\n    git:\n      url: https://example\n"
    )
    expect("pubspec deps parse", deps.get("path") == "^1.9.0" and "decentdb" in deps and "flutter" not in deps, str(deps))
    expect("lock parse", _lock_versions('packages:\n  path:\n    dependency: "direct"\n    version: "1.9.1"\n') == {"path": "1.9.1"})
    expect(
        "notice parse",
        _notice_versions("- `path` `1.9.1`\n") == {"path": "1.9.1"},
    )
    # Build the fixture at runtime so the scanner's own source does not match
    # the pattern it is testing.
    fake_aws_key = "AKIA" + "A" * 16
    expect(
        "secret pattern",
        any(p.search(fake_aws_key) for _, p in _SECRET_PATTERNS),
    )
    expect("added lines", list(_added_lines("+++ b/a.dart\n+secret\n-old\n")) == [("a.dart", "secret")])
    expect("artifact predicate", bool(re.search(r"(^|/)build/", "apps/x/build/y")))

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / "docs").mkdir()
        (root / "docs" / "target.md").write_text("# ok\n")
        (root / "docs" / "source.md").write_text("[ok](target.md)\n[bad](missing.md)\n")
        text = (root / "docs" / "source.md").read_text()
        targets = [
            match.group(1)
            for match in _LINK_RE.finditer(text)
            if not match.group(1).startswith(("http", "#"))
        ]
        expect("link targets parse", targets == ["target.md", "missing.md"], str(targets))

        (root / "adr").mkdir()
        (root / "adr" / "0001-good.md").write_text(
            "## Title\n**Date:** 2026-01-01\n**Status:** Accepted\n\n### Decision\n"
        )
        text = (root / "adr" / "0001-good.md").read_text()
        expect("adr date", bool(_ADR_DATE_RE.search(text)))
        expect("adr status", bool(_ADR_STATUS_RE.search(text)))

    if failures:
        print(f"self-test FAILED ({len(failures)} failure(s))")
        return 1
    print("self-test passed")
    return 0


# ─── Main ────────────────────────────────────────────────────────────────────


def parse_args(argv: Sequence[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Run Decent Bench quality prechecks for the current work branch."
    )
    parser.add_argument("--mode", choices=("fast", "paranoid"), default="fast", help="fast (default) or full paranoid suite")
    parser.add_argument("--base", help="Git ref to diff against (default: origin/main, else main, else HEAD)")
    parser.add_argument("--only", action="append", default=[], metavar="CHECK", help="Run only the named check (repeatable)")
    parser.add_argument("--skip", action="append", default=[], metavar="CHECK", help="Exclude a check; marks validation incomplete")
    parser.add_argument("--list", action="store_true", help="List available checks and exit")
    parser.add_argument("--jobs", type=int, help="Parallel checks per stage (default: min(8, CPUs))")
    parser.add_argument("--sequential", action="store_true", help="Disable parallel execution")
    parser.add_argument("--fail-fast", action="store_true", help="Stop after the first failing stage")
    parser.add_argument("--timeout-seconds", type=float, help="Override the per-check timeout")
    parser.add_argument("--strict-format", action="store_true", help="Make the formatting check required")
    parser.add_argument("--require-native", action="store_true", help="Set REQUIRE_NATIVE=1 so engine tests cannot silently skip")
    parser.add_argument("--flutter", help="Path to the Flutter executable")
    parser.add_argument("--no-color", action="store_true", help="Disable ANSI colors")
    parser.add_argument("--quiet", action="store_true", help="Only print the summary and failures")
    parser.add_argument("--self-test", action="store_true", help="Run the script's internal self-tests and exit")
    return parser.parse_args(argv)


def main(argv: Sequence[str] | None = None) -> int:
    args = parse_args(argv)
    if args.self_test:
        return _self_test()

    color = sys.stdout.isatty() and not args.no_color and os.environ.get("NO_COLOR") is None
    global _TIMEOUT_OVERRIDE
    if args.timeout_seconds is not None:
        if not math.isfinite(args.timeout_seconds) or args.timeout_seconds <= 0:
            raise SystemExit("--timeout-seconds must be finite and greater than zero")
        _TIMEOUT_OVERRIDE = args.timeout_seconds

    if shutil.which("git") is None:
        print("FAILED preflight: git is required.", file=sys.stderr)
        return 2
    if shutil.which("bash") is None and platform.system() != "Windows":
        print("FAILED preflight: bash is required.", file=sys.stderr)
        return 2

    try:
        base = resolve_base(args.base)
        changes = collect_changes(base)
    except (RuntimeError, SystemExit) as error:
        print(f"FAILED preflight: {error}", file=sys.stderr)
        return 2

    flutter = resolve_flutter(args.flutter)
    dart = resolve_dart(flutter)
    ctx = Context(
        flutter=flutter,
        dart=dart,
        color=color,
        require_native=args.require_native,
    )
    all_checks = build_checks(ctx, args)
    if args.list:
        return _list_checks(all_checks, color)

    checks = select_checks(all_checks, args.only, args.mode)
    known = {check.key for check in checks}
    unknown_skip = sorted(set(args.skip) - known)
    if unknown_skip:
        raise SystemExit(f"--skip must name selected checks: {', '.join(unknown_skip)}")

    selected: list[Check] = []
    skipped: list[Check] = []
    for check in checks:
        if check.key in args.skip:
            skipped.append(check)
        else:
            selected.append(check)

    missing: list[tuple[Check, str]] = []
    active: list[Check] = []
    for check in selected:
        reason = _missing_reason(check, flutter, dart)
        if reason:
            missing.append((check, reason))
        else:
            active.append(check)
    if missing:
        print("FAILED preflight: required checks cannot run:", file=sys.stderr)
        for check, reason in missing:
            print(f"  {check.key}: {reason}", file=sys.stderr)
        print("Install the prerequisite or exclude the check with --skip CHECK.", file=sys.stderr)
        return 2
    if not active:
        print("FAILED: no checks selected to execute.", file=sys.stderr)
        return 2

    if any("flutter" in check.requires for check in active):
        assert flutter is not None
        ok, message = validate_flutter(flutter)
        if not ok:
            print(f"FAILED preflight: {message}", file=sys.stderr)
            print(
                "Pass --flutter /path/to/flutter/bin/flutter or set FLUTTER_BIN.",
                file=sys.stderr,
            )
            return 2
        if not args.quiet:
            print(f"Flutter: {message} ({flutter})")
    elif not args.quiet:
        print("Flutter: not required by the selected checks")

    LOG_ROOT.mkdir(parents=True, exist_ok=True)
    run_log_root = Path(
        tempfile.mkdtemp(prefix=time.strftime("%Y%m%d-%H%M%S-"), dir=str(LOG_ROOT))
    )
    states = [CheckState(check=check) for check in active]
    total = len(states)
    sequential = args.sequential or args.mode == "paranoid"
    jobs = 1 if sequential else min(args.jobs or 8, os.cpu_count() or 4, max(total, 1))

    signal.signal(signal.SIGINT, _handle_signal)
    if hasattr(signal, "SIGTERM"):
        signal.signal(signal.SIGTERM, _handle_signal)

    started_at = time.monotonic()
    if not args.quiet:
        print()
        print(f"Decent Bench pre-commit checks  (mode: {args.mode}, base: {base} @ {changes.base_sha[:8]})")
        print(f" Changed files: {len(changes.changed)}   Checks: {total}   Parallelism: {jobs}")
        print()

    stages: dict[int, list[tuple[int, CheckState]]] = {}
    for index, state in enumerate(states, start=1):
        stages.setdefault(state.check.stage, []).append((index, state))

    for stage in sorted(stages):
        stage_states = stages[stage]
        failed_in_stage = False
        with ThreadPoolExecutor(max_workers=jobs) as executor:
            futures = {
                executor.submit(_run_state, state, ctx, changes, run_log_root): (index, state)
                for index, state in stage_states
            }
            for future in as_completed(futures):
                index, state = futures[future]
                try:
                    future.result()
                except Exception as error:  # noqa: BLE001
                    state.status = "failed"
                    state.detail = f"runner error: {error}"
                _announce(index, total, state, color, args.quiet)
                if state.status == "failed":
                    failed_in_stage = True
                if state.status == "cancelled":
                    _abort.set()
        if _abort.is_set():
            for _, state in stage_states:
                if state.status == "pending":
                    state.status = "cancelled"
                    state.detail = "aborted after cancellation"
            break
        if failed_in_stage and args.fail_fast:
            for later in sorted(stages):
                if later <= stage:
                    continue
                for _, state in stages[later]:
                    state.status = "skipped"
                    state.detail = "fail-fast"
            break

    elapsed = time.monotonic() - started_at
    failed = [state for state in states if state.status == "failed"]
    warned = [state for state in states if state.status == "warned"]
    passed = [state for state in states if state.status == "passed"]
    not_applicable = [state for state in states if state.status == "n/a"]
    cancelled = [state for state in states if state.status == "cancelled"]

    if failed or warned:
        for state in [*failed, *warned]:
            if state.check.command:
                tail = _tail(state.log_path)
                if tail:
                    print()
                    print(f"── {state.check.key} (last lines) " + "─" * 40)
                    print(tail)

    print()
    if HAS_RICH:
        console = Console(width=max(110, shutil.get_terminal_size((120, 24)).columns))
        table = Table(title="Pre-commit summary", show_lines=False, expand=True)
        table.add_column("Check", style="cyan", no_wrap=True)
        table.add_column("Status", justify="left")
        table.add_column("Time", justify="right")
        table.add_column("Detail", overflow="fold")
        for state in states:
            style = {
                "passed": "green",
                "failed": "red bold",
                "warned": "yellow",
                "n/a": "dim",
                "cancelled": "yellow",
            }.get(state.status, "")
            table.add_row(
                state.check.key,
                f"[{style}]{state.status}[/{style}]" if style else state.status,
                f"{state.elapsed:.1f}s",
                state.detail[:120],
            )
        console.print(table)
    else:
        print("Summary:")
        for state in states:
            glyph = STATUS_GLYPHS.get(state.status, "?")
            print(
                f"  {glyph} {state.check.key:<22} {state.status:<10} "
                f"{state.elapsed:5.1f}s  {state.detail[:100]}"
            )
    print()
    print(
        f"Result: {len(passed)} passed, {len(warned)} warned, {len(failed)} failed, "
        f"{len(not_applicable)} n/a, {len(cancelled)} cancelled, {len(skipped)} skipped "
        f"({elapsed:.1f}s)"
    )
    if skipped:
        print("Validation incomplete: explicitly skipped: " + ", ".join(c.key for c in skipped))
    print(f"Logs: {run_log_root}")

    exit_code = 2 if cancelled else (1 if failed else 0)
    summary = {
        "base": base,
        "base_sha": changes.base_sha,
        "mode": args.mode,
        "sequential": sequential,
        "exit_code": exit_code,
        "complete": exit_code == 0 and not skipped and not args.only,
        "changed_files": len(changes.changed),
        "checks": [
            {
                "key": state.check.key,
                "status": state.status,
                "return_code": state.return_code,
                "seconds": round(state.elapsed, 3),
                "detail": state.detail,
            }
            for state in states
        ],
        "excluded": [check.key for check in skipped],
    }
    (run_log_root / "summary.json").write_text(
        json.dumps(summary, indent=2) + "\n", encoding="utf-8"
    )
    return exit_code


def _missing_reason(check: Check, flutter: str | None, dart: str | None) -> str | None:
    if "flutter" in check.requires and not flutter:
        return "Flutter SDK not found (use --flutter or FLUTTER_BIN)"
    if "dart" in check.requires and not dart:
        return "Dart SDK not found (it normally ships inside the Flutter SDK)"
    return None


if __name__ == "__main__":
    sys.exit(main())
