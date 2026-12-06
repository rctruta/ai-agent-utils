# ai-agent-utils

[![CI](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml/badge.svg)](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml)
[![Security Posture](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/sec-posture.json&cacheSeconds=300)](https://github.com/rctruta/ai-agent-utils/actions/workflows/ci.yml)
[![PyPI](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/pypi.json&cacheSeconds=300)](https://pypi.org/project/ai-agent-utils/)
[![Release](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/release.json&cacheSeconds=300)](https://github.com/rctruta/ai-agent-utils/releases/latest)
[![Pinned SHA](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/sha.json&cacheSeconds=300)](https://raw.githubusercontent.com/rctruta/ai-agent-utils/badges/latest.json)
[![License: Apache 2.0](https://img.shields.io/badge/License-Apache_2.0-green.svg)](LICENSE)
[![Docs: CC BY 4.0](https://img.shields.io/badge/Docs-CC_BY_4.0-8b5cf6.svg)](https://creativecommons.org/licenses/by/4.0/)

Repository starter, reusable GitHub Actions security workflow host, and migration tool for repositories worked on by humans and coding agents.

## Design

Instead of copying long CI and security workflows into every repository—where fixes have to be repeated across every repo—`ai-agent-utils` centralizes shared security checks into two reusable GitHub Actions workflows and leaves each repository with a small caller workflow:

1. **Central Reusable Workflows (`.github/workflows/reusable-security.yml` & `reusable-publish-badge.yml`):**
   - Runs `pre-commit` (`ruff` `E9/F/B/S`, `gitleaks`, [`ai-sec-gate`](https://github.com/rctruta/ai-sec-gate)).
   - Runs `ai-sec-gate check . --prove --with-deps-audit --min-level 4` plus `check-wheel` (for Python packages) and `npm audit` (when `package-lock.json` is present).
   - Auto-detects repository languages (`actions`, `python`, `javascript-typescript`) and runs CodeQL (`+security-extended`) over all of them.
   - Publishes the version-stamped live posture badge (`sec-posture.json`) only from `main` / weekly cron via an isolated `contents: write` job.
2. **Established Tools Only:** Composes `ruff`, `gitleaks`, `CodeQL`, monthly grouped Dependabot (1 PR per ecosystem), and `ai-sec-gate`.
3. **Server-Side Enforcement (`templates/set_branch_protection.sh`):** Configures GitHub branch protection on `main` requiring `test`, `security / gates` (or `gates`), and `CodeQL` with `enforce_admins: true`, `CODEOWNERS` reviews, and read-only default Actions tokens.

## Install

Zero runtime Python dependencies (Python >= 3.11 + `bash` + `git`):

```bash
# Run latest release without installing (--refresh bypasses uvx's local cache):
uvx --refresh --from ai-agent-utils init-agent-project --python my-service

# Or install globally (upgrade later with `uv tool upgrade ai-agent-utils`):
uv tool install ai-agent-utils
```

## Usage

### 1. Create a New Repository

```bash
init-agent-project [OPTIONS] <project_name> [root_directory]
```

| Option | Effect |
| --- | --- |
| `--gates` | Full setup: SHA-pinned `.pre-commit-config.yaml` (`ruff S`, `gitleaks`, `ai-sec-gate`), `AGENTS.md`, `SECURITY.md`, `CODEOWNERS`, hooks, monthly grouped Dependabot, and reusable-workflow CI (default). |
| `--no-gates` | Skips `pre-commit`, `SECURITY.md`, `CODEOWNERS`, and Dependabot; keeps `.githooks/pre-push`, `AGENTS.md`, and optional Python setup. |
| `--lite` | Minimal repo for prototypes or repros: `git init`, `.gitignore`, minimal `README.md`, `.githooks/pre-push`, and optional Python `uv` venv. |
| `--python` | Provisions `pyproject.toml`, `uv` environment, `pytest`, caller `ci.yml`, and `dependabot.yml` without prompting. |
| `--lock` | Adds optional same-tree `agent-lock` helper for two agents sharing one working directory (off by default). |
| `--owner <user>` | Sets GitHub owner/org for README badges and `.github/CODEOWNERS` (auto-detected via `GITHUB_OWNER`, `git config github.user`, or `gh`). |
| `--portfolio` | Sets GitHub portfolio metadata (`--description`, `portfolio` topic, optional `--section` topic). |
| `-V`, `--version` | Prints the installed version and exits. |
| `-h`, `--help` | Prints usage and exits. |

### 2. Migrate an Existing Repository (`init-agent-project migrate`)

Removes legacy `.gates/` scripts (preserving non-empty `.gates/FACTS.yaml`), upgrades hooks/CI/Dependabot/`CODEOWNERS`/`SECURITY.md` to the reusable workflow caller, and optionally opens a PR:

```bash
# Dry-run without modifying files (public GitHub repos only by default)
init-agent-project migrate --dry-run /path/to/repo

# Apply on a feature branch and open a PR
init-agent-project migrate --open-pr /path/to/repo
```

### 3. Lock Server-Side Branch Protection

```bash
# Preview the exact GitHub API calls
sh templates/set_branch_protection.sh --dry

# Apply after main has one green CI + CodeQL run
sh templates/set_branch_protection.sh
```

Enforces strict required status checks (`test`, `security / gates` or `gates`, `CodeQL`), `enforce_admins: true`, `dismiss_stale_reviews: true`, `allow_force_pushes: false`, `allow_deletions: false`, `required_conversation_resolution: true`, `default_workflow_permissions: read`, `can_approve_pull_request_reviews: false`, and vulnerability alerts. For solo repos (`--reviews 0`, default), `require_code_owner_reviews` stays `false` so a solo owner is never locked out of merging their own PRs; passing `--reviews 1` (team repos) enables `require_code_owner_reviews: true`. *(Note: a GitHub repository admin always retains root control over repository settings; keep coding agents on non-admin scoped tokens.)*

## Files Installed in a Seeded Repository

| Path | Purpose |
| --- | --- |
| `.githooks/pre-commit` | Runs SHA-pinned `pre-commit` (`ruff` `E9/F/B/S`, `gitleaks`, `ai-sec-gate`, AST/YAML/TOML/private-key checks). Exits 3 if `pre-commit` is missing. |
| `.githooks/pre-push` | Refuses dirty working trees (including untracked files) and runs `pytest` / `npm test`. |
| `.github/workflows/ci.yml` | Runs the repo's own `test` job and calls the central SHA-pinned `reusable-security.yml` (gates + auto-detected CodeQL) and `main`-only `reusable-publish-badge.yml`. |
| `.github/dependabot.yml` | Monthly grouped updates (1 PR per ecosystem) for pinned GitHub Actions, workflows, and Python dependencies. |
| `.github/CODEOWNERS` | Requires owner review on `AGENTS.md`, `SECURITY.md`, `.github/`, `.githooks/`, `.pre-commit-config.yaml`, `ruff.toml`, `.gitleaks.toml`, and `.ai-sec-gate.toml`. |
| `AGENTS.md` | Short (~45-line) operational contract documenting hooks, CI checks, and untrusted-input rules. |
| `SECURITY.md` | Responsible-disclosure policy and GitHub Private Vulnerability Reporting link. |

## Development & Tests

```bash
git config core.hooksPath .githooks
uv sync
uv run pytest tests/ -q
bash tests/ci_checks.sh
```

## License

Copyright 2026 Ramona C. Truta. Code is licensed under the [Apache License 2.0](LICENSE). Documentation is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
