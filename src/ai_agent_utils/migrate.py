"""Scale-ready repository migrator: trim legacy .gates/ bloat and upgrade to v1.0.0 SOTA."""
from __future__ import annotations

import argparse
from dataclasses import dataclass, field
import os
import pathlib
import re
import shutil
import stat
import subprocess
import sys


SAFE_GIT_READ_FLAGS = (
    "-c",
    "core.fsmonitor=false",
    "-c",
    "core.hooksPath=/dev/null",
    "-c",
    "core.sshCommand=false",
)

_GITHUB_REMOTE_RE = re.compile(
    r"^(?:https://github\.com/|git@github\.com:)([A-Za-z0-9][A-Za-z0-9-]{0,38})/([A-Za-z0-9._-]+?)(?:\.git)?$"
)
_FACT_ITEM_RE = re.compile(r"^\s*-\s+(?:id|key|name|claim)\s*:", re.MULTILINE)
_TOML_TABLE_RE = re.compile(r"^\s*\[([^\]]+)\]\s*$")


def _strip_tool_gates_toml(text: str) -> str:
    """Remove `[tool.gates]` / `[tool.gates.*]` sections safely without breaking TOML arrays."""
    out: list[str] = []
    skipping = False
    for line in text.splitlines(keepends=True):
        m = _TOML_TABLE_RE.match(line)
        if m:
            header = m.group(1).strip()
            skipping = header == "tool.gates" or header.startswith("tool.gates.")
            if skipping:
                continue
        if not skipping:
            out.append(line)
    return "".join(out).rstrip() + "\n"

CLEAN_PRE_COMMIT_HOOK = """#!/bin/bash
set -e

# --- pre-commit framework --------------------------------------------------
# Runs SHA-pinned checks from .pre-commit-config.yaml (ruff S, gitleaks,
# ai-sec-gate). A missing runner is an unmet precondition (exit 3), not a pass.
CONFIG="$(git rev-parse --show-toplevel)/.pre-commit-config.yaml"
if [ -f "$CONFIG" ]; then
  if command -v pre-commit >/dev/null 2>&1; then
    pre-commit run --hook-stage pre-commit || exit 1
  else
    echo "  -> .pre-commit-config.yaml is present but pre-commit is not installed." >&2
    echo "     Run: uv tool install pre-commit" >&2
    echo "     Not running a declared check is not a pass." >&2
    exit 3
  fi
fi
"""

CLEAN_PYTHON_CI_YML = """name: ci
on:
  pull_request:
  push:
    branches: [main]
  schedule:
    # Weekly Monday 12:00 UTC: re-audits dependencies & refreshes live posture badge
    - cron: "0 12 * * 1"

permissions:
  contents: read

jobs:
  test:   # required status-check context (least-privilege contents: read)
    runs-on: ubuntu-26.04
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
        with:
          persist-credentials: false
      - uses: astral-sh/setup-uv@37802adc94f370d6bfd71619e3f0bf239e1f3b78 # v7
      - run: |
          uv sync
          git config core.hooksPath .githooks   # hooks do not clone
          .venv/bin/pytest
          if [ -f package.json ] && command -v npm >/dev/null 2>&1; then
            npm test
            [ -f package-lock.json ] && npm audit --audit-level=high
          fi

  gates:  # required status-check context: pre-commit + Level-4 ai-sec-gate (contents: read)
    runs-on: ubuntu-26.04
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
        with:
          persist-credentials: false
      - uses: astral-sh/setup-uv@37802adc94f370d6bfd71619e3f0bf239e1f3b78 # v7
      - name: Cache pre-commit environments
        uses: actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9 # v6.1.0
        with:
          path: ~/.cache/pre-commit
          key: pre-commit-${{ runner.os }}-py3.12-${{ hashFiles('.pre-commit-config.yaml') }}
      - run: |
          command -v pre-commit >/dev/null 2>&1 || uv tool install pre-commit
          uv sync
          git config core.hooksPath .githooks   # hooks do not clone
          pre-commit run --all-files
          export GIT_AUTHOR_NAME=ci GIT_AUTHOR_EMAIL=ci@example.invalid
          export GIT_COMMITTER_NAME=ci GIT_COMMITTER_EMAIL=ci@example.invalid
          uvx ai-sec-gate check . --prove --with-deps-audit --min-level 4 --report /tmp/ai-sec-gate-report.md
          if grep -q '^\\[build-system\\]' pyproject.toml; then
            uv build --wheel --out-dir /tmp/ci-dist
            uvx ai-sec-gate check-wheel /tmp/ci-dist/*.whl
            rm -rf /tmp/ci-dist
          fi
          if [ -f /tmp/ai-sec-gate-report.md ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
            cat /tmp/ai-sec-gate-report.md >> "$GITHUB_STEP_SUMMARY"
          fi

  publish-badge:  # isolated main-only job with contents: write (never runs on pull_request)
    needs: [test, gates]
    if: always() && github.ref == 'refs/heads/main' && (github.event_name == 'push' || github.event_name == 'schedule')
    runs-on: ubuntu-26.04
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
      - uses: astral-sh/setup-uv@37802adc94f370d6bfd71619e3f0bf239e1f3b78 # v7
      - name: Cache pre-commit environments
        uses: actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9 # v6.1.0
        with:
          path: ~/.cache/pre-commit
          key: pre-commit-${{ runner.os }}-py3.12-${{ hashFiles('.pre-commit-config.yaml') }}
      - name: Compute and publish live security posture badge to badges branch
        run: |
          command -v pre-commit >/dev/null 2>&1 || uv tool install pre-commit
          git config core.hooksPath .githooks
          export GIT_AUTHOR_NAME=ci GIT_AUTHOR_EMAIL=ci@example.invalid
          export GIT_COMMITTER_NAME=ci GIT_COMMITTER_EMAIL=ci@example.invalid
          uvx ai-sec-gate check . --prove --with-deps-audit --min-level 4 --badge /tmp/sec-posture.json || true
          [ -f /tmp/sec-posture.json ] || exit 0
          REMOTE_URL="$(git config --get remote.origin.url)"
          AUTH_HEADER="$(git config --get http.https://github.com/.extraheader || true)"
          BADGE_TMP="$(mktemp -d)"
          git -C "$BADGE_TMP" init -q -b badges
          git -C "$BADGE_TMP" config user.name "github-actions[bot]"
          git -C "$BADGE_TMP" config user.email "41898282+github-actions[bot]@users.noreply.github.com"
          [ -n "$AUTH_HEADER" ] && git -C "$BADGE_TMP" config http.https://github.com/.extraheader "$AUTH_HEADER"
          if git -C "$BADGE_TMP" fetch -q --depth 1 "$REMOTE_URL" badges 2>/dev/null; then
            git -C "$BADGE_TMP" checkout -q -B badges FETCH_HEAD
          fi
          cp /tmp/sec-posture.json "$BADGE_TMP/sec-posture.json"
          git -C "$BADGE_TMP" add sec-posture.json
          if ! git -C "$BADGE_TMP" diff --cached --quiet; then
            git -C "$BADGE_TMP" commit -q -m "chore: update live security posture badge"
            git -C "$BADGE_TMP" push "$REMOTE_URL" badges:refs/heads/badges
          fi
          rm -rf "$BADGE_TMP"
"""


@dataclass
class MigrationPlan:
    repo_root: pathlib.Path
    owner: str
    repo_slug: str | None
    facts_count: int = 0
    actions: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)
    staged_paths: list[str] = field(default_factory=list)


def _minimal_env() -> dict[str, str]:
    """Allowlisted subprocess environment (avoids leaking parent secrets)."""
    env: dict[str, str] = {
        "PATH": os.environ.get("PATH", "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"),
        "GIT_TERMINAL_PROMPT": "0",
        "GIT_LFS_SKIP_SMUDGE": "1",
        "GCM_INTERACTIVE": "never",
    }
    for key in ("HOME", "TMPDIR", "LANG", "LC_ALL", "XDG_CONFIG_HOME", "XDG_CACHE_HOME"):
        val = os.environ.get(key)
        if val:
            env[key] = val
    return env


def locate_templates_dir() -> pathlib.Path:
    """Resolve bundled templates directory from wheel or source checkout."""
    pkg_dir = pathlib.Path(__file__).resolve().parent
    bundled = pkg_dir / "_bundle" / "templates"
    if bundled.is_dir():
        return bundled
    checkout = pkg_dir.parent.parent / "templates"
    if checkout.is_dir():
        return checkout
    raise FileNotFoundError("Could not locate ai-agent-utils templates directory.")


def _safe_read_text(path: pathlib.Path) -> str | None:
    try:
        return path.read_text(encoding="utf-8")
    except (FileNotFoundError, IsADirectoryError, PermissionError, OSError):
        return None


def _count_registered_facts(repo_root: pathlib.Path) -> int:
    text = _safe_read_text(repo_root / ".gates" / "FACTS.yaml")
    if not text:
        return 0
    return len(_FACT_ITEM_RE.findall(text))


def _git_read(repo_root: pathlib.Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *SAFE_GIT_READ_FLAGS, "-C", str(repo_root), *args],
        env=_minimal_env(),
        capture_output=True,
        text=True,
        check=False,
    )


def _git_write(repo_root: pathlib.Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "-C", str(repo_root), *args],
        env=_minimal_env(),
        capture_output=True,
        text=True,
        check=False,
    )


def _check_public_origin(
    repo_root: pathlib.Path,
    *,
    allow_private: bool,
    skip_gh_check: bool = False,
) -> tuple[str | None, str, str | None]:
    """Verify repo has a public GitHub origin unless allow_private=True.

    Returns (repo_slug, owner, error_message).
    """
    proc = _git_read(repo_root, "remote", "get-url", "origin")
    remote_url = proc.stdout.strip() if proc.returncode == 0 else ""
    if not remote_url:
        if allow_private:
            return None, "<owner>", None
        return None, "<owner>", "Refusing migration: repository has no 'origin' remote (pass --allow-private to override)."

    match = _GITHUB_REMOTE_RE.match(remote_url)
    if not match:
        if allow_private:
            return None, "<owner>", None
        return None, "<owner>", f"Refusing migration: origin '{remote_url}' is not a GitHub repository (pass --allow-private to override)."

    owner, repo_name = match.group(1), match.group(2)
    slug = f"{owner}/{repo_name}"

    if not allow_private and not skip_gh_check:
        gh_bin = shutil.which("gh")
        if gh_bin:
            chk = subprocess.run(
                [gh_bin, "repo", "view", slug, "--json", "isPrivate", "-q", ".isPrivate"],
                env=_minimal_env(),
                capture_output=True,
                text=True,
                check=False,
            )
            if chk.returncode == 0 and chk.stdout.strip().lower() == "true":
                return slug, owner, (
                    f"Refusing migration: '{slug}' is a private GitHub repository "
                    "(policy targets public repos only; pass --allow-private to override)."
                )
    return slug, owner, None


def _is_legacy_ci_yml(content: str) -> bool:
    markers = (
        "prove_gates.sh",
        ".gates/",
        "check_wheel.py",
        "contents: write\n    steps:",
    )
    return any(m in content for m in markers)


def migrate_repository(
    repo_path: pathlib.Path,
    *,
    dry_run: bool = False,
    open_pr: bool = False,
    allow_private: bool = False,
    branch_name: str = "chore/trim-gates-and-sota-v1",
    skip_gh_check: bool = False,
    no_commit: bool = False,
) -> tuple[int, MigrationPlan]:
    """Audit and migrate a repository from legacy .gates/ to v1.0.0 SOTA hygiene."""
    repo_root = repo_path.resolve()
    plan = MigrationPlan(repo_root=repo_root, owner="<owner>", repo_slug=None)

    if not (repo_root / ".git").exists():
        plan.warnings.append(f"Not a git repository: {repo_root}")
        return 2, plan

    slug, owner, err = _check_public_origin(
        repo_root, allow_private=allow_private, skip_gh_check=skip_gh_check
    )
    plan.repo_slug = slug
    plan.owner = owner
    if err:
        plan.warnings.append(err)
        return 2, plan

    if not dry_run and not no_commit:
        st = _git_read(repo_root, "status", "--porcelain")
        if st.stdout.strip():
            plan.warnings.append("Refusing migration: working tree has uncommitted or untracked files.")
            return 2, plan

    templates_dir = locate_templates_dir()
    plan.facts_count = _count_registered_facts(repo_root)

    # 1. Legacy .gates/ cleanup (preserving non-empty FACTS.yaml)
    gates_dir = repo_root / ".gates"
    if gates_dir.is_dir():
        tracked_gates = set(
            _git_read(repo_root, "ls-files", ".gates").stdout.splitlines()
        )
        if plan.facts_count > 0:
            plan.warnings.append(
                f"Preserving .gates/FACTS.yaml ({plan.facts_count} registered facts); "
                "removing executable legacy gate scripts (including verify.py)."
            )
            for child in sorted(gates_dir.iterdir()):
                if child.name == "FACTS.yaml":
                    continue
                rel = f".gates/{child.name}"
                is_tracked = any(p == rel or p.startswith(f"{rel}/") for p in tracked_gates)
                plan.actions.append(f"remove {rel}")
                if is_tracked:
                    plan.staged_paths.append(rel)
                if not dry_run:
                    if child.is_dir() and not child.is_symlink():
                        shutil.rmtree(child)
                    else:
                        child.unlink()
        else:
            plan.actions.append("remove .gates/ (0 registered facts)")
            if tracked_gates:
                plan.staged_paths.append(".gates")
            if not dry_run:
                shutil.rmtree(gates_dir)

    # 2. Remove stale agent adapter files pointing at deleted .gates/
    for stale_rel in (".claude/skills/gates", ".cursor/rules/gates.mdc", ".gates.toml"):
        stale = repo_root / stale_rel
        try:
            st_info = stale.lstat()
        except FileNotFoundError:
            continue
        plan.actions.append(f"remove stale {stale_rel}")
        plan.staged_paths.append(stale_rel)
        if not dry_run:
            if stat.S_ISDIR(st_info.st_mode):
                shutil.rmtree(stale)
            else:
                stale.unlink()

    # 3. Strip [tool.gates.*] from pyproject.toml
    pyproject_path = repo_root / "pyproject.toml"
    pyproject_text = _safe_read_text(pyproject_path)
    if pyproject_text is not None and "[tool.gates" in pyproject_text:
        cleaned = _strip_tool_gates_toml(pyproject_text)
        if cleaned != pyproject_text:
            plan.actions.append("strip [tool.gates.*] from pyproject.toml")
            plan.staged_paths.append("pyproject.toml")
            if not dry_run:
                pyproject_path.write_text(cleaned, encoding="utf-8")

    # 4. Upgrade SHA-pinned pre-commit, ruff, gitleaks, SECURITY.md
    for src_name, dst_rel in (
        ("pre-commit-config.yaml", ".pre-commit-config.yaml"),
        ("ruff.toml", "ruff.toml"),
        ("gitleaks.toml", ".gitleaks.toml"),
    ):
        src_text = (templates_dir / src_name).read_text(encoding="utf-8")
        dst_path = repo_root / dst_rel
        cur_text = _safe_read_text(dst_path)
        if cur_text != src_text:
            plan.actions.append(f"update {dst_rel}")
            plan.staged_paths.append(dst_rel)
            if not dry_run:
                dst_path.write_text(src_text, encoding="utf-8")

    sec_path = repo_root / "SECURITY.md"
    if _safe_read_text(sec_path) is None:
        plan.actions.append("add SECURITY.md")
        plan.staged_paths.append("SECURITY.md")
        if not dry_run:
            sec_path.write_text((templates_dir / "SECURITY.md").read_text(encoding="utf-8"), encoding="utf-8")

    # 5. Clean .githooks/pre-commit if it still invokes .gates/verify.py
    hook_path = repo_root / ".githooks" / "pre-commit"
    hook_text = _safe_read_text(hook_path)
    if hook_text is not None and (".gates/verify.py" in hook_text or ".gates/" in hook_text):
        plan.actions.append("replace legacy .githooks/pre-commit (remove .gates/verify.py calls)")
        plan.staged_paths.append(".githooks/pre-commit")
        if not dry_run:
            hook_path.write_text(CLEAN_PRE_COMMIT_HOOK, encoding="utf-8")
            hook_path.chmod(0o755)

    # 6. Add missing .github/CODEOWNERS, codeql.yml, dependabot.yml
    codeowners_path = repo_root / ".github" / "CODEOWNERS"
    if _safe_read_text(codeowners_path) is None:
        owner_handle = f"@{owner}" if owner != "<owner>" else "@<owner>"
        co_text = (
            "# Require explicit owner review on security, CI, hook, and agent-policy surfaces.\n"
            f"AGENTS.md {owner_handle}\n"
            f"SECURITY.md {owner_handle}\n"
            f".github/ {owner_handle}\n"
            f".githooks/ {owner_handle}\n"
            f".pre-commit-config.yaml {owner_handle}\n"
            f".gitleaks.toml {owner_handle}\n"
            f"ruff.toml {owner_handle}\n"
            f".ai-sec-gate.toml {owner_handle}\n"
        )
        plan.actions.append("add .github/CODEOWNERS")
        plan.staged_paths.append(".github/CODEOWNERS")
        if not dry_run:
            codeowners_path.parent.mkdir(parents=True, exist_ok=True)
            codeowners_path.write_text(co_text, encoding="utf-8")

    is_python = pyproject_text is not None
    if is_python:
        codeql_path = repo_root / ".github" / "workflows" / "codeql.yml"
        if _safe_read_text(codeql_path) is None:
            plan.actions.append("add .github/workflows/codeql.yml (SHA-pinned v4)")
            plan.staged_paths.append(".github/workflows/codeql.yml")
            if not dry_run:
                codeql_path.parent.mkdir(parents=True, exist_ok=True)
                codeql_path.write_text(
                    (templates_dir / "codeql.yml").read_text(encoding="utf-8"),
                    encoding="utf-8",
                )

        dep_path = repo_root / ".github" / "dependabot.yml"
        if _safe_read_text(dep_path) is None:
            plan.actions.append("add .github/dependabot.yml")
            plan.staged_paths.append(".github/dependabot.yml")
            if not dry_run:
                dep_path.parent.mkdir(parents=True, exist_ok=True)
                dep_path.write_text(
                    (templates_dir / "dependabot.yml").read_text(encoding="utf-8"),
                    encoding="utf-8",
                )

        ci_path = repo_root / ".github" / "workflows" / "ci.yml"
        ci_text = _safe_read_text(ci_path)
        if ci_text is not None and _is_legacy_ci_yml(ci_text):
            plan.actions.append("upgrade legacy .github/workflows/ci.yml to least-privilege v1.0.0")
            plan.staged_paths.append(".github/workflows/ci.yml")
            if not dry_run:
                ci_path.write_text(CLEAN_PYTHON_CI_YML, encoding="utf-8")

    if dry_run or no_commit or not plan.actions:
        return 0, plan

    # 7. Create feature branch, stage by name, and commit
    br = _git_write(repo_root, "checkout", "-b", branch_name)
    if br.returncode != 0:
        plan.warnings.append(f"Failed to create branch '{branch_name}': {br.stderr.strip()}")
        return 1, plan

    unique_paths = list(dict.fromkeys(plan.staged_paths))
    add_res = _git_write(repo_root, "add", "--", *unique_paths)
    if add_res.returncode != 0:
        plan.warnings.append(f"git add failed: {add_res.stderr.strip()}")
        return 1, plan

    commit_res = _git_write(
        repo_root,
        "commit",
        "-m",
        "chore: trim legacy .gates/ and upgrade to ai-agent-utils v1.0.0 SOTA hygiene",
    )
    if commit_res.returncode != 0:
        plan.warnings.append(f"git commit failed: {(commit_res.stdout + commit_res.stderr).strip()}")
        return 1, plan

    if open_pr:
        push_res = _git_write(repo_root, "push", "-u", "origin", branch_name)
        if push_res.returncode != 0:
            plan.warnings.append(f"git push failed: {push_res.stderr.strip()}")
            return 1, plan
        gh_bin = shutil.which("gh")
        if not gh_bin:
            plan.warnings.append("Branch pushed, but 'gh' CLI not found to open PR.")
            return 1, plan
        body = (
            "## Summary\n"
            "Trims legacy `.gates/` boilerplate and upgrades repository guardrails to `ai-agent-utils v1.0.0`:\n\n"
            + "\n".join(f"- {act}" for act in plan.actions)
        )
        pr_res = subprocess.run(
            [
                gh_bin,
                "pr",
                "create",
                "--title",
                "chore: trim legacy .gates/ and upgrade to SOTA v1.0.0 hygiene",
                "--body",
                body,
            ],
            cwd=str(repo_root),
            env=_minimal_env(),
            capture_output=True,
            text=True,
            check=False,
        )
        if pr_res.returncode != 0:
            plan.warnings.append(f"gh pr create failed: {pr_res.stderr.strip()}")
            return 1, plan
        plan.actions.append(f"opened PR: {pr_res.stdout.strip()}")

    return 0, plan


def migrate_main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        prog="init-agent-project migrate",
        description=(
            "Trim legacy .gates/ boilerplate and upgrade a bootstrapped repository to "
            "ai-agent-utils v1.0.0 SOTA hygiene (public-origin GitHub repos only by default)."
        ),
    )
    parser.add_argument("repo_path", type=pathlib.Path, help="Path to local git repository to migrate")
    parser.add_argument("--dry-run", action="store_true", help="Report planned changes without modifying files")
    parser.add_argument("--open-pr", action="store_true", help="Push branch and open a cleanup PR via gh")
    parser.add_argument(
        "--allow-private",
        action="store_true",
        help="Allow migrating repos without a public GitHub origin (off by default)",
    )
    parser.add_argument(
        "--branch",
        default="chore/trim-gates-and-sota-v1",
        help="Feature branch name to create (default: chore/trim-gates-and-sota-v1)",
    )
    parser.add_argument(
        "--no-commit",
        action="store_true",
        help="Apply edits in working tree without creating a branch or commit",
    )
    args = parser.parse_args(argv)

    rc, plan = migrate_repository(
        args.repo_path,
        dry_run=args.dry_run,
        open_pr=args.open_pr,
        allow_private=args.allow_private,
        branch_name=args.branch,
        no_commit=args.no_commit,
    )
    mode = "DRY RUN" if args.dry_run else "MIGRATE"
    print(f"[{mode}] {plan.repo_root} (origin={plan.repo_slug or 'local'}, facts={plan.facts_count})")
    for act in plan.actions:
        print(f"  + {act}")
    for warn in plan.warnings:
        print(f"  ! {warn}", file=sys.stderr)
    if rc == 0 and not plan.actions:
        print("  (already up to date — nothing to migrate)")
    return rc
