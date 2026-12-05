# templates/

Canonical, SHA-pinned security and workspace templates installed into newly bootstrapped repositories by `init-agent-project` and applied to legacy repositories by `init-agent-project migrate`.

| File | Bundled in Wheel? | Purpose |
| --- | --- | --- |
| `pre-commit-config.yaml` | Yes | SHA-pinned commit hooks (`pre-commit-hooks`, `ruff`, `gitleaks`, `ai-sec-gate`). |
| `ruff.toml` | Yes | Ruff rule configuration (`E9`, `F`, `B`, `S` security rules). |
| `gitleaks.toml` | Yes | Gitleaks default rules extended with local home-directory path rules. |
| `codeql.yml` | Yes | SHA-pinned GitHub CodeQL workflow (`python` + `actions`, `+security-extended`, `persist-credentials: false`). |
| `dependabot.yml` | Yes | Weekly automated security/version updates for `github-actions` and `pip`. |
| `SECURITY.md` | Yes | Public vulnerability disclosure policy using GitHub Private Vulnerability Reporting. |
| `set_branch_protection.sh` | Maintainer-only | Hardens GitHub branch protection (`strict`, `enforce_admins`, `CODEOWNERS`, no force-push/deletion) and repo-level Actions permissions (`read`, no PR self-approval). |
