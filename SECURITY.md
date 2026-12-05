# Security Policy

## Supported Versions

Security fixes are released on the latest `0.x` version line and published to PyPI and GitHub Releases via OIDC Trusted Publishing.

| Version | Supported |
| --- | --- |
| Latest `0.5.x` | Yes |
| `< 0.5.1` | Upgrade to latest |

## Reporting a Vulnerability

Please **do not** open a public GitHub issue for an unpatched security vulnerability in `ai-agent-utils`.

Instead, report vulnerabilities privately via **GitHub Private Vulnerability Reporting** under the repository's **Security** tab (`Security -> Advisories -> Report a vulnerability`). Include:

- A minimal reproduction (command, flags, and expected vs. actual behavior).
- The `init-agent-project --version` output, OS, and shell/Python version.

## Threat Model & Built-In Defenses

`ai-agent-utils` scaffolds local developer/agent repositories using bundled shell/Python templates:

- **Input validation:** `PROJECT_NAME`, `--owner`, and `--section` are strictly validated before creating directories, writing files, or invoking `git` / `gh`.
- **Zero runtime dependencies:** stdlib-only Python CLI shim; no third-party packages executed at install or runtime.
- **Pinned supply chain:** All provisioned `.pre-commit-config.yaml` hooks (`pre-commit-hooks`, `ruff`, `gitleaks`, `ai-sec-gate`) and GitHub Actions workflows are pinned to immutable 40-character commit SHAs.
- **Verification in CI:** Every PR runs `pre-commit`, `pytest` (including wheel hygiene & smoke-install tests), `ai-sec-gate check . --prove --with-deps-audit --min-level 4`, end-to-end generator checks (`tests/ci_checks.sh`), and independent **CodeQL** (`python` + `actions`).
