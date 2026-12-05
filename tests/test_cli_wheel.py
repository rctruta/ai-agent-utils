"""Tests for the Python CLI wrapper and built PyPI wheel distribution."""
from __future__ import annotations

import os
import pathlib
import shutil
import subprocess
import sys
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
    env = dict(os.environ)
    env.pop("VIRTUAL_ENV", None)

    build = subprocess.run(
        [uv_bin, "build", "--wheel", "--out-dir", str(dist_dir)],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        env=env,
        timeout=60,
    )
    assert build.returncode == 0, build.stderr
    wheels = list(dist_dir.glob("*.whl"))
    assert len(wheels) == 1
    wheel = wheels[0]

    # Verify check_wheel.py accepts the built wheel (no stray top-level files or home paths).
    chk = subprocess.run(
        [sys.executable, str(REPO_ROOT / "templates" / "gates" / "check_wheel.py"), str(wheel)],
        capture_output=True,
        text=True,
        timeout=30,
    )
    assert chk.returncode == 0, chk.stdout + chk.stderr

    # Verify maintainer-only scripts are excluded from the wheel.
    with zipfile.ZipFile(wheel) as z:
        names = set(z.namelist())
    assert "ai_agent_utils/_bundle/init-agent-project.sh" in names
    assert "ai_agent_utils/_bundle/templates/install_gates.sh" in names
    for excluded in ("update_gates.sh", "promote_gate.sh", "migrate_scratch.sh", "set_branch_protection.sh"):
        assert not any(n.endswith(excluded) for n in names), f"Maintainer script leaked into wheel: {excluded}"

    # Smoke-install into an isolated venv and run `init-agent-project --lite` from the wheel.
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
    )
    assert run.returncode == 0, run.stdout + run.stderr
    assert (out_dir / "wheel-smoke" / ".githooks" / "pre-push").is_file()
    assert (out_dir / "wheel-smoke" / "README.md").is_file()


def test_bootstrap_hardening_invariants(tmp_path: pathlib.Path) -> None:
    init_sh = (REPO_ROOT / "init-agent-project.sh").read_text(encoding="utf-8")
    assert 'norecursedirs = ["scratch", ".gates", "dist", "build", ".venv"]' in init_sh
    assert 'required_status_checks[contexts][]=gates' in init_sh
    assert 'find .gates \\( -name \'*.py\' -o -name \'*.sh\' \\) -exec chmod +x {} +' in init_sh

    assert "git -C \"$BADGE_TMP\" push -f" not in init_sh

    # Both repo and template pre-commit configs pin ai-sec-gate v1.2.0 immutable SHA
    v120_sha = "65ef2b48785200fd9132b588779f72e47c983509"
    for pc_path in (REPO_ROOT / ".pre-commit-config.yaml", REPO_ROOT / "templates" / "pre-commit-config.yaml"):
        pc_text = pc_path.read_text(encoding="utf-8")
        assert v120_sha in pc_text
        assert "v0.2.3" not in pc_text

    # Public SECURITY.md and SHA-pinned CodeQL workflow present
    assert (REPO_ROOT / "SECURITY.md").is_file()
    codeql_text = (REPO_ROOT / ".github" / "workflows" / "codeql.yml").read_text(encoding="utf-8")
    assert "github/codeql-action/analyze@915412ff23e8b7659517e607487dbeae018f2934" in codeql_text

    # Path traversal in PROJECT_NAME and invalid --owner MUST be rejected before creating any directory
    assert main(["--lite", "../escape", str(tmp_path)]) == 2
    assert not (tmp_path.parent / "escape").exists()
    assert main(["--lite", "--owner", "bad/owner", "okname", str(tmp_path)]) == 2
    assert not (tmp_path / "okname").exists()
