# ai-agent-utils

[![CI](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml/badge.svg)](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml)
[![Security Posture](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/sec-posture.json)](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml)
[![PyPI](https://img.shields.io/pypi/v/ai-agent-utils?color=blue&cacheSeconds=300)](https://pypi.org/project/ai-agent-utils/)
[![Release](https://img.shields.io/github/v/tag/rctruta/ai-agent-utils?label=release&color=blue)](https://github.com/rctruta/ai-agent-utils/releases)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache_2.0-green.svg)](LICENSE)
[![Docs: CC BY 4.0](https://img.shields.io/badge/Docs-CC_BY_4.0-8b5cf6.svg)](https://creativecommons.org/licenses/by/4.0/)

Workspace bootstrapper for repositories shared by humans and AI coding agents — shipping git-hook guardrails, claim-integrity gates, and **Level-4 [`ai-sec-gate`](https://github.com/rctruta/ai-sec-gate) security verification out of the box**.

Rules written in prose do not hold under long sessions or context compaction. Every boundary `init-agent-project` provisions is enforced mechanically by git hooks, `pre-commit` (`ruff` `E9/F/B/S`, `gitleaks`, `ai-sec-gate`), stdlib Python gates, and 40-char SHA-pinned GitHub Actions CI with a live `Security Posture | Level 4 · verified` badge.

![ai-agent-utils architecture: Workspace with external scratch symlink flowing through Layer 1 Local Git Hooks and Layer 2 Remote CI & Branch Protection to main](assets/gates-architecture.svg)

## Install

Install globally via [`uv`](https://docs.astral.sh/uv/) (zero runtime Python dependencies):

```bash
# Run directly without installing:
uvx --from ai-agent-utils init-agent-project my-service

# Or install globally onto PATH:
uv tool install ai-agent-utils
```

Or install from source if you want to customize templates locally:

```bash
git clone https://github.com/rctruta/ai-agent-utils.git
cd ai-agent-utils
mkdir -p ~/.local/bin
ln -s "$PWD/init-agent-project.sh" ~/.local/bin/init-agent-project
```

Requires `bash`, `git`, `python3` (>= 3.11 for stdlib `tomllib` in gates), and `uv` for Python workspaces. `pre-commit` runs the declared commit hooks; `gh` is optional for creating the GitHub remote, applying branch protection, and setting repository topics.

## Usage

```bash
init-agent-project [OPTIONS] <project_name> [root_directory]
```

| Option | Effect |
| --- | --- |
| `--gates` | Full workspace with `.gates/`, `.pre-commit-config.yaml` (`ruff`, `gitleaks`, `ai-sec-gate`), `AGENTS.md`, `scratch/` symlink, hooks, and Level-4 CI (default). |
| `--no-gates` | Skips `.gates/` and `pre-commit`; keeps `.githooks/pre-push`, `AGENTS.md`, `scratch/`, and optional Python/CI setup. |
| `--lite` | Minimal workspace for quick prototypes or upstream issue reproductions: `git init`, `.gitignore`, minimal `README.md`, lightweight `.githooks/pre-push` (dirty tree, tracked `.env`, and `gitleaks` if installed), and optional Python `uv` venv. |
| `--python` | Provisions a Python `pyproject.toml`, `uv` environment, `pytest`, and Level-4 GitHub Actions CI without prompting. |
| `--lock` | Adds the optional same-tree `agent-lock` helper for two agents sharing one working directory (off by default). |
| `--owner <user>` | Sets the GitHub owner/org for generated README badges (auto-detected from `GITHUB_OWNER`, `git config github.user`, or `gh api user`). |
| `--portfolio` | Configures GitHub portfolio metadata (`--description` + `portfolio` topic + optional section topic; defaults remote visibility prompt to `public`). |
| `--description <text>` | Sets the one-line summary in `README.md`'s opening prose paragraph, `pyproject.toml`, and GitHub's About description. |
| `--section <topic>` | Adds an optional GitHub topic slug (e.g., `ai-security`, `ai-evaluation`, `benchmarking`, `data-engineering`); implies `--portfolio`. |
| `-V`, `--version` | Prints the installed version and exits. |
| `-h`, `--help` | Prints usage and exits. |

Examples:

```bash
# Full agent-safe Python workspace with Level-4 security out of the box
init-agent-project --python my-service

# Portfolio-ready Python project with description and topic
init-agent-project --python --portfolio \
  --description "Deterministic evaluator for agent memory graphs." \
  --section ai-evaluation my-eval-tool

# Non-interactive throwaway or upstream issue repro
init-agent-project --lite --python issue-repro /tmp
```

## What a seeded repository gets

| Path | What it does |
| --- | --- |
| `.githooks/pre-commit` | Runs `pre-commit` (`ruff` `E9/F/B/S`, `gitleaks`, [`ai-sec-gate`](https://github.com/rctruta/ai-sec-gate) semantic crypto/auth checks, AST/YAML/TOML checks, private-key detection) and the `.gates/` checks on every commit. |
| `.githooks/pre-push` | Refuses a dirty working tree (including untracked files) and runs `pytest` / `npm test` when present. |
| `.gates/` | Stdlib-only Python gates for claim integrity (`verify.py`, `scan.py`), hardcoded duplicates (`no_hardcoding.py`), dead modules (`no_orphans.py`), external `scratch/` (`scratch_external.py`), script standards (`check_script_standards.py`), wheel hygiene (`check_wheel.py`), and publishing contracts (`check_publish_contract.py`). See [GATES.md](GATES.md) for the full registry. |
| `.pre-commit-config.yaml`, `.gitleaks.toml`, `ruff.toml` | Frozen 40-char SHA-pinned hooks (`pre-commit autoupdate --freeze` runs on bootstrap for `ai-sec-gate`), Bandit (`S`) linting, and home-directory path detection. |
| `scratch` | Symlink to a directory outside the repository (`$AGENT_NOTES_ROOT/<project>`, default `~/scratch/<project>`). Git refuses to stage files through a symlink. |
| `.github/workflows/ci.yml` | Runs `uv sync`, `pytest`, `.gates/` + `prove_gates.sh`, and `uvx ai-sec-gate check . --prove --with-deps-audit --min-level 4` on PRs, pushes to `main`, and a weekly CVE schedule — publishing a live `Security Posture | Level 4 · verified` badge to the `badges` branch. |
| `AGENTS.md`, `.claude/`, `.cursor/` | Concise contract and editor adapters documenting the enforced rules. |

Gate engines in `.gates/` are generic mechanism. Project-specific paths, thresholds, and exclusions are declared in `pyproject.toml` under `[tool.gates.*]` (or `.gates.toml`) and read with stdlib `tomllib`.

## Limits

- **Hooks do not clone.** Anyone cloning a seeded repository must run `git config core.hooksPath .githooks` once per clone.
- **Local hooks are bypassable.** `--no-verify` skips local hooks; GitHub branch protection requiring the `test` CI status check is layer 2.
- **Private repositories on free GitHub plans** do not support branch protection via the API; the initializer prints the exact command to run once eligible.

## Verification & Runtime Overhead

Seeded repositories carry only lightweight, cached hooks; the ~20-second multi-repo generator suite (`tests/ci_checks.sh`) exists **only inside `ai-agent-utils` itself** to test the bootstrapper.

| Scope | Trigger | What runs | Warm runtime |
| --- | --- | --- | --- |
| **Seeded repo** | `init-agent-project` | Workspace files, `uv sync`, initial commit (`--lite` is < 1 s) | ~2 s |
| **Seeded repo** | `git commit` | Cached `pre-commit` (`ruff`, `gitleaks`, `ai-sec-gate`) + stdlib `.gates/` | ~1 s |
| **Seeded repo** | `git push` | Clean-tree check + the project's own `pytest` / `npm test` | < 1 s + test suite |
| **`ai-agent-utils` only** | `git push` / CI | `tests/ci_checks.sh` + `pytest` (wheel build + smoke install + 46 gate probes) | ~25 s |

```bash
pytest tests/ -q
bash tests/ci_checks.sh
```

## License

Copyright 2026 Ramona C. Truta. Code and templates are licensed under the [Apache License 2.0](LICENSE). Documentation (`README.md`, `GATES.md`, `AGENTS.md`) is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
