# ai-agent-utils

[![CI](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml/badge.svg)](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml)
[![Security Posture](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/sec-posture.json&cacheSeconds=300)](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml)
[![PyPI](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/pypi.json&cacheSeconds=300)](https://pypi.org/project/ai-agent-utils/)
[![Release](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/release.json&cacheSeconds=300)](https://github.com/rctruta/ai-agent-utils/releases/latest)
[![Pinned SHA](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/sha.json&cacheSeconds=300)](https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/latest.json)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache_2.0-green.svg)](LICENSE)
[![Docs: CC BY 4.0](https://img.shields.io/badge/Docs-CC_BY_4.0-8b5cf6.svg)](https://creativecommons.org/licenses/by/4.0/)

Zero-bloat **paved-road bootstrapper and repository migrator** for projects shared by humans and AI coding agents—composing SHA-pinned `ruff` (`E9/F/B/S`), `gitleaks`, **Level-4 [`ai-sec-gate`](https://github.com/rctruta/ai-sec-gate)**, CodeQL, Dependabot, least-privilege CI, `CODEOWNERS`, and evergreen dynamic badges out of the box.

## Why Use a Bootstrapper When Coding Agents Exist?

**Never ask an LLM to design its own jail.** Asking a coding agent to scaffold security guardrails drifts on every prompt—mutable `@v4` tags, missing secret scanners, overprivileged `contents: write` PR jobs, and ad-hoc helper scripts. `init-agent-project` gives both humans and coding agents a **2-second deterministic, audited Level-4 baseline** with zero custom `.gates/` baggage:

1. **SOTA Hygiene (Paved Road):** SHA-pinned `.pre-commit-config.yaml`, `SECURITY.md`, `.github/CODEOWNERS`, `dependabot.yml`, hardened `AGENTS.md`, and evergreen dynamic release badges (`badges/latest.json` + `/releases/latest`—zero hardcoded version pins in `README.md`).
2. **Composable Verification (No Wheel Reinvention):** Wires best-in-class tools together (`ruff --select S`, `gitleaks`, `ai-sec-gate --prove`, `ai-sec-gate check-wheel`, and `CodeQL`) instead of maintaining custom parsers.
3. **Containment & Anti-Bypass:** Least-privilege PR workflows (`contents: read`, `persist-credentials: false`), isolated `main`-only badge publishing, weekly CVE drift checks, and hardened GitHub branch protection + Actions defaults (`templates/set_branch_protection.sh`).

## Install

Zero runtime Python dependencies (Python >= 3.11 + `bash` + `git`):

```bash
# Run directly without installing:
uvx --from ai-agent-utils init-agent-project --python my-service

# Or install globally onto PATH:
uv tool install ai-agent-utils
```

## Usage

### 1. Bootstrap a New Repository

```bash
init-agent-project [OPTIONS] <project_name> [root_directory]
```

| Option | Effect |
| --- | --- |
| `--gates` | Full Level-4 workspace: SHA-pinned `.pre-commit-config.yaml` (`ruff S`, `gitleaks`, `ai-sec-gate`), `AGENTS.md`, `SECURITY.md`, `CODEOWNERS`, hooks, CodeQL, Dependabot, and least-privilege CI (default). |
| `--no-gates` | Skips `pre-commit`, `SECURITY.md`, `CODEOWNERS`, CodeQL, and Dependabot; keeps `.githooks/pre-push`, `AGENTS.md`, and optional Python setup. |
| `--lite` | Minimal workspace for quick prototypes or issue repros: `git init`, `.gitignore`, minimal `README.md`, lightweight `.githooks/pre-push`, and optional Python `uv` venv. |
| `--python` | Provisions `pyproject.toml`, `uv` environment, `pytest`, least-privilege `ci.yml`, `codeql.yml`, and `dependabot.yml` without prompting. |
| `--lock` | Adds optional same-tree `agent-lock` helper for two agents sharing one working directory (off by default). |
| `--owner <user>` | Sets GitHub owner/org for README badges and `.github/CODEOWNERS` (auto-detected via `GITHUB_OWNER`, `git config github.user`, or `gh`). |
| `--portfolio` | Configures GitHub portfolio metadata (`--description`, `portfolio` topic, optional `--section` topic). |
| `-V`, `--version` | Prints the installed version and exits. |
| `-h`, `--help` | Prints usage and exits. |

### 2. Migrate Existing Bootstrapped Repos (`init-agent-project migrate`)

Audit an older repository, remove legacy `.gates/` boilerplate (preserving non-empty `.gates/FACTS.yaml` automatically), upgrade hooks/CI/CodeQL/Dependabot/`CODEOWNERS`/`SECURITY.md`, and optionally open a cleanup PR:

```bash
# Preview changes safely without touching disk (public GitHub repos only by default)
init-agent-project migrate --dry-run /path/to/repo

# Apply on a feature branch (`chore/trim-gates-and-sota-v1`) and open a PR
init-agent-project migrate --open-pr /path/to/repo
```

### 3. Harden GitHub Repository & Branch Protection Settings

```bash
# Dry-run server-side branch protection + least-privilege GitHub Actions defaults
sh templates/set_branch_protection.sh --dry
```

Enforces strict required status checks (`test`, `gates`), `enforce_admins: true`, `dismiss_stale_reviews: true`, `require_code_owner_reviews: true`, `allow_force_pushes: false`, `allow_deletions: false`, `required_conversation_resolution: true`, `default_workflow_permissions: read`, `can_approve_pull_request_reviews: false`, and vulnerability alerts. *(Honest boundary: a GitHub repository admin always retains root control over repo settings; keep coding agents on non-admin scoped tokens.)*

## What a Seeded Repository Gets

| Path | What it enforces |
| --- | --- |
| `.githooks/pre-commit` | Runs SHA-pinned `pre-commit` (`ruff` `E9/F/B/S`, `gitleaks`, `ai-sec-gate`, AST/YAML/TOML/private-key checks). Refuses exit 3 if `pre-commit` is missing. |
| `.githooks/pre-push` | Refuses dirty working trees (including untracked files) and runs `pytest` / `npm test`. |
| `.github/workflows/ci.yml` | Least-privilege `test` & `gates` jobs (`contents: read`, `persist-credentials: false`, `ai-sec-gate --prove --with-deps-audit --min-level 4`, `check-wheel` for packages) + isolated `main`-only `publish-badge` job + weekly CVE schedule. |
| `.github/workflows/codeql.yml` | SHA-pinned CodeQL (`python` + `actions`, `+security-extended`, `persist-credentials: false`, weekly schedule). |
| `.github/dependabot.yml` | Weekly automated updates for pinned GitHub Actions and Python dependencies. |
| `.github/CODEOWNERS` | Protects `AGENTS.md`, `SECURITY.md`, `.github/`, `.githooks/`, `.pre-commit-config.yaml`, `ruff.toml`, `.gitleaks.toml`, and `.ai-sec-gate.toml`. |
| `AGENTS.md` | Concise (~45-line) contract explicitly documenting mechanical guardrails, anti-gaming rules, and untrusted-input boundaries. |
| `SECURITY.md` | Public responsible-disclosure & GitHub Private Vulnerability Reporting policy. |

## Development & Tests

```bash
git config core.hooksPath .githooks
uv sync
uv run pytest tests/ -q
bash tests/ci_checks.sh
```

## License

Copyright 2026 Ramona C. Truta. Code is licensed under the [Apache License 2.0](LICENSE). Documentation is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
