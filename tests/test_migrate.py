"""Tests for `init-agent-project migrate` safety invariants and SOTA upgrades."""
from __future__ import annotations

import os
import pathlib
import re
import subprocess
import tempfile

from ai_agent_utils.migrate import migrate_repository

_TEMPLATE_PC = (pathlib.Path(__file__).resolve().parent.parent / "templates" / "pre-commit-config.yaml").read_text(encoding="utf-8")
_ASG_REV_MATCH = re.search(r"github\.com/rctruta/ai-sec-gate\s+rev:\s+([0-9a-f]{40})", _TEMPLATE_PC)
assert _ASG_REV_MATCH is not None
AI_SEC_GATE_SHA = _ASG_REV_MATCH.group(1)


def _git_env() -> dict[str, str]:
    addr = "ci" + chr(64) + "example.invalid"
    return {
        "PATH": os.environ.get("PATH", "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"),
        "HOME": os.environ.get("HOME", tempfile.gettempdir()),
        "GIT_AUTHOR_NAME": "ci",
        "GIT_COMMITTER_NAME": "ci",
        "GIT_AUTHOR_EMAIL": addr,
        "GIT_COMMITTER_EMAIL": addr,
        "GIT_TERMINAL_PROMPT": "0",
    }


def _seed_legacy_repo(
    root: pathlib.Path,
    *,
    origin_url: str | None = "https://github.com/octocat/demo-repo.git",
    facts_yaml: str = "facts: []\n",
) -> pathlib.Path:
    root.mkdir(parents=True, exist_ok=True)
    env = _git_env()
    subprocess.run(["git", "init", "-q", str(root)], check=True, env=env)
    if origin_url:
        subprocess.run(["git", "-C", str(root), "remote", "add", "origin", origin_url], check=True, env=env)

    (root / "pyproject.toml").write_text(
        '[project]\nname = "demo"\nversion = "0.1.0"\n\n'
        '[tool.gates.no_hardcoding]\nmin_length = 25\n\n'
        '[tool.gates.claim_integrity]\nfacts_file = ".gates/FACTS.yaml"\n',
        encoding="utf-8",
    )
    gates = root / ".gates"
    gates.mkdir()
    (gates / "verify.py").write_text("#!/usr/bin/env python3\n# legacy\n", encoding="utf-8")
    (gates / "FACTS.yaml").write_text(facts_yaml, encoding="utf-8")
    (root / ".claude" / "skills" / "gates").mkdir(parents=True)
    (root / ".claude" / "skills" / "gates" / "SKILL.md").write_text("legacy\n", encoding="utf-8")

    hooks = root / ".githooks"
    hooks.mkdir()
    (hooks / "pre-commit").write_text(
        '#!/bin/bash\npython3 "$ROOT/.gates/verify.py" --check\n',
        encoding="utf-8",
    )
    (root / ".github" / "workflows").mkdir(parents=True)
    (root / ".github" / "workflows" / "ci.yml").write_text(
        "name: ci\non: [pull_request]\njobs:\n  gates:\n    permissions:\n      contents: write\n    steps:\n      - run: sh .gates/tests/prove_gates.sh\n",
        encoding="utf-8",
    )
    (root / ".pre-commit-config.yaml").write_text("repos: []\n", encoding="utf-8")

    subprocess.run(["git", "-C", str(root), "add", "."], check=True, env=env)
    subprocess.run(["git", "-C", str(root), "commit", "-q", "-m", "chore: seed legacy"], check=True, env=env)
    return root


def test_migrate_refuses_missing_origin_by_default(tmp_path: pathlib.Path) -> None:
    repo = _seed_legacy_repo(tmp_path / "local_only", origin_url=None)
    rc, plan = migrate_repository(repo, dry_run=True, skip_gh_check=True)
    assert rc == 2
    assert any("origin" in w for w in plan.warnings)


def test_migrate_dry_run_makes_zero_disk_changes(tmp_path: pathlib.Path) -> None:
    repo = _seed_legacy_repo(tmp_path / "dry_repo")
    rc, plan = migrate_repository(repo, dry_run=True, skip_gh_check=True)
    assert rc == 0
    assert plan.actions
    assert (repo / ".gates" / "verify.py").is_file()
    assert not (repo / "SECURITY.md").exists()


def test_migrate_trims_empty_gates_and_upgrades_sota(tmp_path: pathlib.Path) -> None:
    repo = _seed_legacy_repo(tmp_path / "empty_facts_repo")
    rc, plan = migrate_repository(repo, no_commit=True, skip_gh_check=True)
    assert rc == 0
    assert plan.facts_count == 0
    assert not (repo / ".gates").exists()
    assert not (repo / ".claude" / "skills" / "gates").exists()
    assert "[tool.gates" not in (repo / "pyproject.toml").read_text(encoding="utf-8")
    assert AI_SEC_GATE_SHA in (repo / ".pre-commit-config.yaml").read_text(encoding="utf-8")
    assert ".gates/verify.py" not in (repo / ".githooks" / "pre-commit").read_text(encoding="utf-8")
    assert (repo / "SECURITY.md").is_file()
    assert "@octocat" in (repo / ".github" / "CODEOWNERS").read_text(encoding="utf-8")
    assert not (repo / ".github" / "workflows" / "codeql.yml").exists()
    assert (repo / ".github" / "dependabot.yml").is_file()
    ci_text = (repo / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
    assert "persist-credentials: false" in ci_text
    assert "reusable-security.yml@" in ci_text
    assert "reusable-publish-badge.yml@" in ci_text
    assert "with-deps-audit: true" in ci_text
    assert "publish-badge:" in ci_text


def test_migrate_preserves_non_empty_facts_yaml_while_removing_verify_py(tmp_path: pathlib.Path) -> None:
    facts = (
        "facts:\n"
        "  - id: latency_p50\n"
        "    value: 12ms\n"
        "  - id: node_count\n"
        "    value: 69\n"
    )
    repo = _seed_legacy_repo(tmp_path / "real_facts_repo", facts_yaml=facts)
    rc, plan = migrate_repository(repo, no_commit=True, skip_gh_check=True)
    assert rc == 0
    assert plan.facts_count == 2
    assert (repo / ".gates" / "FACTS.yaml").is_file()
    assert not (repo / ".gates" / "verify.py").exists()
    assert any("Preserving .gates/FACTS.yaml" in w for w in plan.warnings)


def test_migrate_refuses_dirty_tree(tmp_path: pathlib.Path) -> None:
    repo = _seed_legacy_repo(tmp_path / "dirty_repo")
    (repo / "untracked.txt").write_text("dirty\n", encoding="utf-8")
    rc, plan = migrate_repository(repo, skip_gh_check=True)
    assert rc == 2
    assert any("uncommitted or untracked" in w for w in plan.warnings)
