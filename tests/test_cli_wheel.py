"""Tests for the Python CLI wrapper, built PyPI wheel distribution, and v1.0.0 invariants."""
from __future__ import annotations

import os
import pathlib
import shutil
import subprocess
import zipfile

from ai_agent_utils.cli import locate_init_script, main

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent


def test_locate_init_script_resolves_file() -> None:
    script = locate_init_script()
    assert script.is_file()
    assert script.name == "init-agent-project.sh"


def test_cli_version_and_help(capsys) -> None:
    assert main(["--version"]) == 0
    out = capsys.readouterr().out
    assert "init-agent-project" in out
    assert main(["--help"]) == 0


def test_built_wheel_hygiene_and_smoke_install(tmp_path: pathlib.Path) -> None:
    uv_bin = shutil.which("uv")
    assert uv_bin, "uv is required to build and verify the wheel"

    dist_dir = tmp_path / "dist"
    env = {
        "PATH": os.environ.get("PATH", "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"),
        "HOME": os.environ.get("HOME", str(tmp_path)),
        "TMPDIR": os.environ.get("TMPDIR", str(tmp_path)),
    }

    build = subprocess.run(
        [uv_bin, "build", "--wheel", "--out-dir", str(dist_dir)],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        env=env,
        timeout=60,
        check=False,
    )
    assert build.returncode == 0, build.stderr
    wheels = list(dist_dir.glob("*.whl"))
    assert len(wheels) == 1
    wheel = wheels[0]

    # Verify wheel contents: bundled v1.0.0 templates present, zero legacy .gates/ or maintainer scripts.
    with zipfile.ZipFile(wheel) as z:
        names = set(z.namelist())
    assert "ai_agent_utils/_bundle/init-agent-project.sh" in names
    assert "ai_agent_utils/_bundle/templates/pre-commit-config.yaml" in names
    assert "ai_agent_utils/_bundle/templates/codeql.yml" in names
    assert "ai_agent_utils/_bundle/templates/dependabot.yml" in names
    assert "ai_agent_utils/_bundle/templates/SECURITY.md" in names
    assert not any(".gates" in n or "templates/gates" in n for n in names)
    assert not any("verify.py" in n for n in names)
    for excluded in ("set_branch_protection.sh", "install_gates.sh", "update_gates.sh"):
        assert not any(n.endswith(excluded) for n in names), f"Maintainer script leaked into wheel: {excluded}"

    # Smoke-install into an isolated venv and run both `init-agent-project --lite` and `migrate --help`.
    smoke_venv = tmp_path / "smoke-venv"
    subprocess.run([uv_bin, "venv", str(smoke_venv)], check=True, capture_output=True, env=env, timeout=30)
    subprocess.run(
        [uv_bin, "pip", "install", "--python", str(smoke_venv / "bin" / "python"), str(wheel)],
        check=True,
        capture_output=True,
        env=env,
        timeout=60,
    )
    cli_bin = smoke_venv / "bin" / "init-agent-project"
    assert cli_bin.is_file()

    out_dir = tmp_path / "projects"
    smoke_env = dict(env)
    smoke_env["GIT_AUTHOR_NAME"] = "ci"
    smoke_env["GIT_COMMITTER_NAME"] = "ci"
    smoke_env["GIT_AUTHOR_EMAIL"] = "ci" + chr(64) + "example.invalid"
    smoke_env["GIT_COMMITTER_EMAIL"] = "ci" + chr(64) + "example.invalid"
    run = subprocess.run(
        [str(cli_bin), "--lite", "wheel-smoke", str(out_dir)],
        input="N\n",
        capture_output=True,
        text=True,
        env=smoke_env,
        timeout=30,
        check=False,
    )
    assert run.returncode == 0, run.stdout + run.stderr
    assert (out_dir / "wheel-smoke" / ".githooks" / "pre-push").is_file()
    assert (out_dir / "wheel-smoke" / "README.md").is_file()

    mig_help = subprocess.run(
        [str(cli_bin), "migrate", "--help"],
        capture_output=True,
        text=True,
        env=smoke_env,
        timeout=30,
        check=False,
    )
    assert mig_help.returncode == 0
    assert "--dry-run" in mig_help.stdout


def test_bootstrap_hardening_invariants(tmp_path: pathlib.Path) -> None:
    import re

    init_sh = (REPO_ROOT / "init-agent-project.sh").read_text(encoding="utf-8")
    assert 'norecursedirs = ["scratch", "dist", "build", ".venv"]' in init_sh
    assert "required_status_checks[strict]=true" in init_sh
    assert "required_status_checks[contexts][]=security / gates" in init_sh
    assert "required_status_checks[contexts][]=CodeQL" in init_sh
    assert "persist-credentials: false" in init_sh
    assert 'git -C "$BADGE_TMP" push -f' not in init_sh
    assert not (REPO_ROOT / "templates" / "gates").exists()

    # Both repo and template pre-commit configs pin ai-sec-gate to the same immutable 40-char SHA
    shas = set()
    for pc_path in (REPO_ROOT / ".pre-commit-config.yaml", REPO_ROOT / "templates" / "pre-commit-config.yaml"):
        pc_text = pc_path.read_text(encoding="utf-8")
        m = re.search(r"github\.com/rctruta/ai-sec-gate\s+rev:\s+([0-9a-f]{40})\b", pc_text)
        assert m is not None, f"{pc_path} must pin ai-sec-gate to a 40-char SHA"
        shas.add(m.group(1))
    assert len(shas) == 1, f"Repo and template ai-sec-gate SHAs drifted: {shas}"

    # Public SECURITY.md, CODEOWNERS, dependabot, and SHA-pinned reusable workflows present
    assert (REPO_ROOT / "SECURITY.md").is_file()
    assert (REPO_ROOT / ".github" / "CODEOWNERS").is_file()
    assert (REPO_ROOT / ".github" / "dependabot.yml").is_file()
    reusable_text = (REPO_ROOT / ".github" / "workflows" / "reusable-security.yml").read_text(encoding="utf-8")
    assert re.search(r"github/codeql-action/analyze@[0-9a-f]{40}\b", reusable_text)
    assert "persist-credentials: false" in reusable_text

    # Path traversal in PROJECT_NAME and invalid --owner MUST be rejected before creating any directory
    assert main(["--lite", "../escape", str(tmp_path)]) == 2
    assert main(["--lite", "--owner", "bad/owner", "demo", str(tmp_path)]) == 2
    assert not (tmp_path / "demo").exists()
