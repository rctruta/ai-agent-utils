"""Verify all shipped templates and freshly bootstrapped repositories pass structural & security checks."""
from __future__ import annotations

import os
import pathlib
import re
import subprocess
import tomllib

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
HEX40_RE = re.compile(r"^[0-9a-f]{40}$")
USES_RE = re.compile(r"^\s*(?:-\s*)?uses:\s*([^\s#]+)", re.MULTILINE)


def _check_all_uses_sha_pinned(workflow_text: str, label: str) -> None:
    for match in USES_RE.finditer(workflow_text):
        ref = match.group(1).strip("'\"")
        if ref.startswith("./"):
            continue
        assert "@" in ref, f"{label}: missing @ref in {ref}"
        _, rev = ref.rsplit("@", 1)
        assert HEX40_RE.fullmatch(rev), f"{label}: action/workflow ref not pinned to 40-char SHA: {ref}"


def test_shipped_templates_and_reusable_workflows_are_valid() -> None:
    """All TOML, shell, and central reusable workflow templates parse and pin every Action to a 40-char SHA."""
    # 1. TOML templates parse cleanly
    for toml_path in (
        REPO_ROOT / "templates" / "ruff.toml",
        REPO_ROOT / "templates" / "gitleaks.toml",
        REPO_ROOT / "pyproject.toml",
    ):
        data = tomllib.loads(toml_path.read_text(encoding="utf-8"))
        assert isinstance(data, dict)

    # 2. Reusable workflows exist, declare workflow_call, and pin every Action SHA
    reusable_sec = REPO_ROOT / ".github" / "workflows" / "reusable-security.yml"
    reusable_badge = REPO_ROOT / ".github" / "workflows" / "reusable-publish-badge.yml"
    for wf in (reusable_sec, reusable_badge):
        assert wf.is_file(), f"Missing central reusable workflow: {wf}"
        text = wf.read_text(encoding="utf-8")
        assert "workflow_call:" in text
        _check_all_uses_sha_pinned(text, wf.name)

    sec_text = reusable_sec.read_text(encoding="utf-8")
    assert "javascript-typescript" in sec_text
    assert "python" in sec_text
    assert "actions" in sec_text
    assert "check-wheel" in sec_text
    assert "if [ -f package.json ] && [ -f package-lock.json ]" in sec_text

    # 3. Dependabot template uses monthly grouped PRs (1 PR limit per ecosystem)
    dep_text = (REPO_ROOT / "templates" / "dependabot.yml").read_text(encoding="utf-8")
    assert 'interval: "monthly"' in dep_text
    assert "open-pull-requests-limit: 1" in dep_text
    assert "groups:" in dep_text

    # 3b. Pre-commit template and repo config enforce symlink & submodule hygiene
    for pc_path in (REPO_ROOT / ".pre-commit-config.yaml", REPO_ROOT / "templates" / "pre-commit-config.yaml"):
        pc_text = pc_path.read_text(encoding="utf-8")
        assert "id: check-symlinks" in pc_text, f"Missing check-symlinks in {pc_path.name}"
        assert "id: forbid-submodules" in pc_text, f"Missing forbid-submodules in {pc_path.name}"

    # 4. Branch protection script detects reusable-security.yml + CodeQL, never locks out solo owners, and parses cleanly
    bp = REPO_ROOT / "templates" / "set_branch_protection.sh"
    bp_text = bp.read_text(encoding="utf-8")
    assert "reusable-security" in bp_text
    assert "CodeQL" in bp_text
    assert 'CO_REVIEWS="false"' in bp_text
    assert '"require_code_owner_reviews\": true' not in bp_text
    init_text = (REPO_ROOT / "init-agent-project.sh").read_text(encoding="utf-8")
    assert "require_code_owner_reviews]=true" not in init_text
    res = subprocess.run(["sh", "-n", str(bp)], capture_output=True, text=True, check=False)
    assert res.returncode == 0, res.stderr


def test_bootstrapped_repo_passes_invariants_and_has_no_hardcoded_shas_in_readme(
    tmp_path: pathlib.Path,
) -> None:
    """A freshly bootstrapped Python repo has pinned workflows, zero hardcoded README SHAs, and clean tests."""
    env = dict(os.environ)
    env["SB_SKIP_AUTOUPDATE"] = "1"
    env.setdefault("GIT_AUTHOR_NAME", "ci")
    env.setdefault("GIT_COMMITTER_NAME", "ci")
    addr = "ci" + chr(64) + "example.invalid"
    env.setdefault("GIT_AUTHOR_EMAIL", addr)
    env.setdefault("GIT_COMMITTER_EMAIL", addr)

    proc = subprocess.run(
        ["bash", str(REPO_ROOT / "init-agent-project.sh"), "--python", "--owner", "octocat", "sample-app", str(tmp_path)],
        input="N\n",
        text=True,
        capture_output=True,
        env=env,
        check=False,
    )
    assert proc.returncode == 0, proc.stdout + proc.stderr

    seeded = tmp_path / "sample-app"
    ci_text = (seeded / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
    _check_all_uses_sha_pinned(ci_text, "seeded ci.yml")
    assert "reusable-security.yml@" in ci_text
    assert "reusable-publish-badge.yml@" in ci_text
    assert "with-deps-audit: true" in ci_text
    assert "if [ -f package-lock.json ]; then" in ci_text

    # No hardcoded 40-char SHAs or static security badges in seeded README.md
    readme = (seeded / "README.md").read_text(encoding="utf-8")
    assert not re.search(r"\b[0-9a-f]{40}\b", readme), "Seeded README must not contain hardcoded SHAs"
    assert "img.shields.io/endpoint?url=" in readme
    assert "badges/sec-posture.json" in readme
    assert "badges/latest.json" in readme
    assert readme.strip().endswith(
        '<sub>Workspace bootstrapped and hardened with <a href="https://github.com/rctruta/ai-agent-utils"><code>ai-agent-utils</code></a> (<a href="https://pypi.org/project/ai-agent-utils/">PyPI</a>).</sub>'
    )

    # Seeded pytest suite passes out of the box
    py_test = subprocess.run(
        [str(seeded / ".venv" / "bin" / "pytest"), "-q"],
        cwd=seeded,
        capture_output=True,
        text=True,
        check=False,
    )
    assert py_test.returncode == 0, py_test.stdout + py_test.stderr
