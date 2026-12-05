#!/bin/bash
# init-agent-project.sh
# Initializes a secure workspace for human-agent collaboration.
#
# Design principle: GATES, NOT WORDS. Anything the agent MUST or MUST NOT do
# is enforced by a hook or a script that aborts the operation — never by a
# sentence in a document the agent may not read (or may read and ignore).
set -e

# --- 0. Help & argument parsing ----------------------------------------------
usage() {
  cat << 'USAGE'
Usage: init-agent-project.sh [OPTIONS] <project_name> [root_directory]

Initializes a workspace for human-agent collaboration.

Options:
  --gates                Install full claim-integrity and pre-commit gates (default)
  --no-gates             Skip .gates/ and pre-commit; keep hooks, AGENTS.md, and scratch/
  --lite                 Quick prototype / issue-repro mode: git init, .gitignore,
                         minimal README.md, minimal pre-push guard (dirty tree, .env,
                         and gitleaks if installed), and optional Python uv venv.
                         Skips .gates/, AGENTS.md, scratch/, CI, and remote prompts.
  --python               Set up a Python pyproject.toml + uv venv without prompting
  --lock                 Add optional same-tree agent-lock helper (off by default)
  --owner <user>         GitHub owner/org for README badges (auto-detected via gh/git)
  --portfolio            Configure GitHub portfolio metadata (--description and
                         'portfolio' topic, plus optional section topic)
  --description <text>   One-line project summary (sets README first prose paragraph,
                         pyproject.toml description, and GitHub About description)
  --section <topic>      Optional GitHub topic slug (e.g. ai-security, ai-evaluation,
                         benchmarking, data-engineering; implies --portfolio)
  -h, --help             Show this help message and exit
USAGE
}

validate_section_topic() {
  case "$1" in
    ""|none) PORTFOLIO_SECTION="" ;;
    *)
      if printf '%s' "$1" | grep -Eq '^[a-z0-9][a-z0-9-]{0,49}$'; then
        PORTFOLIO_SECTION="$1"
      else
        echo "Error: invalid GitHub topic slug '$1'." >&2
        echo "  Use lowercase letters, digits, and hyphens (e.g. ai-security, benchmarking)." >&2
        exit 2
      fi
      ;;
  esac
}

WANT_GATES=1
LITE_MODE=0
IS_PYTHON=""
WANT_LOCK="N"
REPO_OWNER="${GITHUB_OWNER:-}"
WANT_PORTFOLIO=0
PROJECT_DESC=""
PORTFOLIO_SECTION=""
SECTION_SET=0
POSITIONAL=()
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help)     usage; exit 0 ;;
    --gates)       WANT_GATES=1 ;;
    --no-gates)    WANT_GATES=0 ;;
    --lite)        LITE_MODE=1; WANT_GATES=0 ;;
    --python)      IS_PYTHON=y ;;
    --lock)        WANT_LOCK=y ;;
    --owner)
      [ $# -ge 2 ] || { echo "Error: --owner requires an argument." >&2; exit 2; }
      REPO_OWNER="$2"; shift ;;
    --owner=*)
      REPO_OWNER="${1#*=}" ;;
    --portfolio)   WANT_PORTFOLIO=1 ;;
    --description)
      [ $# -ge 2 ] || { echo "Error: --description requires an argument." >&2; exit 2; }
      PROJECT_DESC="$2"; shift ;;
    --description=*)
      PROJECT_DESC="${1#*=}" ;;
    --section|--topic)
      [ $# -ge 2 ] || { echo "Error: $1 requires an argument." >&2; exit 2; }
      validate_section_topic "$2"; SECTION_SET=1; WANT_PORTFOLIO=1; shift ;;
    --section=*|--topic=*)
      validate_section_topic "${1#*=}"; SECTION_SET=1; WANT_PORTFOLIO=1 ;;
    -*)
      echo "Error: unknown option '$1'." >&2
      usage >&2
      exit 2
      ;;
    *)             POSITIONAL+=("$1") ;;
  esac
  shift
done

# --- 0b. Preflight: fail early, not half-provisioned -------------------------
# With `set -e`, a missing tool mid-run leaves a half-initialized directory.
# Check the hard dependency (git) up front; uv is checked only if needed.
if ! command -v git >/dev/null 2>&1; then
  echo "Error: git is required but not found on PATH." >&2
  exit 1
fi

if [ "${#POSITIONAL[@]}" -lt 1 ]; then
  echo "Error: Project name required." >&2
  usage >&2
  exit 1
fi

PROJECT_NAME="${POSITIONAL[0]}"
if ! printf '%s' "$PROJECT_NAME" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$' || [[ "$PROJECT_NAME" == *".."* ]]; then
  echo "Error: invalid project name '$PROJECT_NAME'." >&2
  echo "  Use a single directory name starting with a letter or digit (letters, digits, '.', '_', '-')." >&2
  exit 2
fi
if [ -n "$REPO_OWNER" ] && ! printf '%s' "$REPO_OWNER" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9-]{0,38}$'; then
  echo "Error: invalid GitHub owner '$REPO_OWNER'." >&2
  exit 2
fi
ROOT_DIR="${POSITIONAL[1]:-$HOME/Projects}"
# Resolved through symlinks: a link to this script on PATH lives in a
# directory that holds no templates.
SELF="$0"
while [ -L "$SELF" ]; do
  LINK="$(readlink "$SELF")"
  case "$LINK" in
    /*) SELF="$LINK" ;;
    *)  SELF="$(dirname "$SELF")/$LINK" ;;
  esac
done
SCRIPT_DIR="$(cd "$(dirname "$SELF")" && pwd)"

# A project asked for with gates and created without them looks protected and
# is not, so this is refused before anything is created.
if [ "$WANT_GATES" = "1" ] && [ ! -d "$SCRIPT_DIR/templates/gates" ]; then
  echo "Error: $SCRIPT_DIR/templates/gates not found; the gates cannot be installed." >&2
  echo "  Run this script from its repository, or pass --no-gates." >&2
  exit 1
fi

# 1. Ensure Root Directory Exists
if [ ! -d "$ROOT_DIR" ]; then
  echo "=> Root directory $ROOT_DIR does not exist. Creating it."
  mkdir -p "$ROOT_DIR"
fi

cd "$ROOT_DIR"
mkdir -p "$PROJECT_NAME"
cd "$PROJECT_NAME"

echo "Initializing Agentic Workspace: $PROJECT_NAME"

# 2. Interactive Python Check (skipped if --python was passed)
if [ -z "$IS_PYTHON" ]; then
  read -p "Is this a Python project? [y/N] " IS_PYTHON
  IS_PYTHON=${IS_PYTHON:-N}
fi

# Fail early if Python was requested but uv is missing.
if [[ "$IS_PYTHON" =~ ^[Yy]$ ]] && ! command -v uv >/dev/null 2>&1; then
  echo "Error: Python project requested but 'uv' is not on PATH." >&2
  echo "  Install uv (https://docs.astral.sh/uv/) or answer 'N'." >&2
  exit 1
fi

# Optional portfolio metadata prompts (only when --portfolio was requested and
# values were not already passed via --description / --section).
if [ "$WANT_PORTFOLIO" = "1" ]; then
  if [ -z "$PROJECT_DESC" ]; then
    read -r -p "One-line project description (GitHub About & README lead): " PROJECT_DESC
  fi
  if [ "$SECTION_SET" = "0" ]; then
    read -r -p "Portfolio section topic? [ai-security/ai-evaluation/benchmarking/data-engineering/none] (default none) " RAW_SECTION
    validate_section_topic "${RAW_SECTION:-none}"
  fi
fi

TOML_DESC_LINE=""
if [ -n "$PROJECT_DESC" ]; then
  ESCAPED_DESC="$(printf '%s' "$PROJECT_DESC" | sed 's/\\/\\\\/g; s/"/\\"/g')"
  TOML_DESC_LINE="description = \"$ESCAPED_DESC\""
fi

# --- LITE MODE (quick prototype / upstream issue repro) ----------------------
if [ "$LITE_MODE" = "1" ]; then
  cat << 'EOF' > .gitignore
.venv/
node_modules/
.env
__pycache__/
*.pyc
.pytest_cache/
.vscode/
EOF

  LITE_LEAD="${PROJECT_DESC:-Minimal workspace for \`$PROJECT_NAME\`, initialized with \`init-agent-project --lite\`.}"
  cat << EOF > README.md
# $PROJECT_NAME

$LITE_LEAD
EOF

  mkdir -p .githooks
  cat << 'EOF' > .githooks/pre-push
#!/bin/bash
# Minimal pre-push guard for lite/repro workspaces: refuse dirty trees,
# tracked .env files, and (if installed) gitleaks findings.
set -e

if [ -n "$(git status --porcelain)" ]; then
    echo "[pre-push] REFUSING PUSH: working tree has uncommitted or untracked files" >&2
    exit 1
fi

if git ls-files --error-unmatch .env >/dev/null 2>&1; then
    echo "[pre-push] REFUSING PUSH: .env is tracked in git." >&2
    exit 1
fi

if command -v gitleaks >/dev/null 2>&1; then
    if ! gitleaks detect --no-banner; then
        echo "[pre-push] REFUSING PUSH: gitleaks detected a potential secret." >&2
        exit 1
    fi
fi
EOF
  chmod +x .githooks/pre-push

  if [[ "$IS_PYTHON" =~ ^[Yy]$ ]]; then
    PY_NAME="$(printf '%s' "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/-/g')"
    cat << EOF > pyproject.toml
[project]
name = "$PY_NAME"
version = "0.1.0"
${TOML_DESC_LINE:+$TOML_DESC_LINE
}requires-python = ">=3.11"
dependencies = []

[dependency-groups]
dev = [
    "pytest>=8.0.0",
]

[tool.pytest.ini_options]
testpaths = ["tests"]
norecursedirs = ["scratch", ".gates", "dist", "build", ".venv"]
EOF
    echo "Syncing uv environment..."
    (unset VIRTUAL_ENV && uv sync)
  fi

  git init -q
  git config core.hooksPath .githooks
  git add .
  git commit -q -m "chore: initialized lite workspace"

  echo "✅ Lite workspace initialized ($PROJECT_NAME)."
  echo "   .githooks/pre-push installed (dirty-tree + .env + gitleaks-if-present)."
  exit 0
fi

# The same-tree commit lock is OPTIONAL (opt in with --lock): it only helps two
# agents sharing ONE working directory with distinct AGENT_IDs, and gives zero
# protection across clones/worktrees. Branch protection is the real boundary.

# 3. Create AGENTS.md (a map of the gates — deliberately short)
# Design note: prose an agent re-reads every turn is expensive and does not
# reliably change behavior. So this file is kept minimal; the HOOKS enforce,
# this file only documents. The ideal AGENTS.md shrinks toward empty as more
# behavior moves into gates.
cat << 'EOF' > AGENTS.md
# AGENTS.md — Agent Contract & Workspace Policy

You are a delegate; the human owns this repository. This file documents what
the repo ENFORCES. It does not enforce anything itself — the hooks do.

Prose that an agent re-reads every turn is expensive and does not reliably
change behavior. So this file is minimal, and every rule below is backed by a
mechanism. **You do not need to memorize this: if you cross a boundary, a gate
stops you.**

## The gates (enforced)
- **Push a clean tree.** The `pre-push` hook refuses a dirty working tree (and,
  for Python, a red test suite). `git status` must be clean at end of turn.
- **Stage files by name.** Never `git add -A` or `git add .`. Review `git status`
  and `git diff --staged` before committing to confirm each path is meant to be public.
- **Agents do not publish.** No `git push` unless the owner explicitly requests
  it in the current session, and never directly to `main`. Work on feature branches.
- **Private material stays outside the repository.** Personal notes and unpublished
  work must never enter tracked files.
- **Commit messages are public writing.** Use standard Conventional Commits
  (`feat: ...`, `fix: ...`, `chore: ...`). Keep subjects concise and technical.
- **Branch protection.** Remote branch protection (Require PR + Include administrators)
  is the true multi-agent boundary. Structure keeps agents from colliding.
- **One-use branches (Squash-and-Merge).** Treat branches as one-use: after a PR
  merges, always start the next change with `git fetch origin && git checkout -b <new-branch> origin/main`.

## Security invariants (enforced by ai-sec-gate + ruff S + gitleaks + CI)
- **Passwords & crypto:** Use salted slow KDFs (`scrypt`, `bcrypt`, or `argon2`); never
  `md5`, `sha1`, or plain `sha256`. Test that the same password produces two
  distinct hashes.
- **Tokens & comparisons:** Use `secrets` (never `random`/`Math.random`) and constant-time
  verification (`hmac.compare_digest` / `crypto.timingSafeEqual` / `subtle.ConstantTimeCompare`).
- **OWASP injection, TLS, SSRF & traversal:** No `eval`/`exec`, no `subprocess(..., shell=True)`,
  no SQL string formatting, no unsafe `yaml.load`/`pickle`, no `verify=False`/`InsecureSkipVerify`,
  no unguarded `os.path.join`/`Path / untrusted`, no unvalidated dynamic SSRF URLs, no ReDoS regexes.
- **AI-agent surface & supply chain:** No invisible Unicode / Trojan Source characters in code or
  agent docs (`AGENTS.md`, `SKILL.md`); pin MCP server packages & GitHub Actions to immutable 40-char SHAs.
- **Dependencies & releases:** CI audits packages (`pip-audit` / `npm audit` / `cargo audit` / `govulncheck`)
  and publishes version-driven releases atomically without force-pushing the `badges` branch.

## The rules a hook can't enforce (on your honor — and watched)
- **Verify before claiming done.** Run tests, linters, and gates in the current turn before reporting
  passing results; never infer success from an earlier run.
- **No bypass.** Never `git push --no-verify`, `git commit --no-verify`, or
  `gh pr merge --admin` to route around a gate.
- **No agent attribution.** The human owns the commit history.
- **Docs boundary discipline.** Update `README.md` only when crossing an external boundary
  (CLI/entrypoints, dependencies/toolchain, environment/config, or repository layout).
EOF

# 4. Setup Environment Variables
cat << 'EOF' > .env.example
# Give each agent a DISTINCT id so the lockfile can tell them apart.
AGENT_ID=
GEMINI_API_KEY=
OPENAI_API_KEY=
ANTHROPIC_API_KEY=
EOF
cp .env.example .env

# 5. OPTIONAL same-tree agent-lock (helper + pre-commit gate). Only provisioned
# if the user opted in — for the narrow case of two agents in one working tree.
if [[ "$WANT_LOCK" =~ ^[Yy]$ ]]; then

# Document the opt-in lock in AGENTS.md (appended, so the base contract stays
# lock-free for the common case).
cat << 'EOF' >> AGENTS.md

## Optional: the same-tree commit lock
- **Lock before you write.** `./agent-lock acquire` (and `release` after you
  push). The `pre-commit` hook refuses commits while another agent holds the
  lock. Two agents in one working tree: give each a distinct `AGENT_ID`.
  (Zero effect across separate clones/worktrees — use branch protection there.)
EOF

# The agent-lock helper (turns the protocol from prose into a command).
cat << 'LOCKEOF' > agent-lock
#!/bin/bash
# agent-lock — cooperative one-agent-at-a-time lock, with liveness.
# Enforced by .githooks/pre-commit. Usage: ./agent-lock {acquire|release|status}
set -e
# Safe extraction: only override AGENT_ID if it's explicitly set to a non-empty value in .env
if [ -f .env ]; then
  ENV_ID=$(grep -v '^#' .env | grep -E '^AGENT_ID=' | cut -d= -f2-)
  [ -n "$ENV_ID" ] && AGENT_ID="$ENV_ID"
fi
LOCK=".agent_lock"
TTL_HOURS=4
_me() { echo "${AGENT_ID:-$(git config user.email 2>/dev/null || whoami)}@$(hostname)"; }
_now() { date +%s; }

case "$1" in
  acquire)
    # Attempt to create the lock atomically.
    # set -o noclobber ensures the write fails if the file already exists, closing the TOCTOU race condition.
    if ( set -o noclobber; printf '%s\n%s\n' "$(_me)" "$(_now)" > "$LOCK" 2>/dev/null ); then
        echo "[agent-lock] acquired by $(_me)"
        exit 0
    fi

    # If we get here, the lock exists. Read it and check TTL.
    owner=$(sed -n '1p' "$LOCK" 2>/dev/null || echo "unknown")
    ts=$(sed -n '2p' "$LOCK" 2>/dev/null || echo "0")
    age_h=$(( ( $(_now) - ${ts:-0} ) / 3600 ))

    if [ "$owner" = "$(_me)" ]; then echo "[agent-lock] already yours"; exit 0; fi
    if [ "$age_h" -ge "$TTL_HOURS" ]; then
      echo "[agent-lock] stale lock ($owner, ${age_h}h old) — reclaiming."
      # Atomic takeover is hard without a staging file, but acceptable for stale locks.
      printf '%s\n%s\n' "$(_me)" "$(_now)" > "$LOCK"
      echo "[agent-lock] acquired by $(_me) (reclaimed)"
    else
      echo "[agent-lock] REFUSED: held by '$owner' (${age_h}h ago)." >&2
      echo "STOP IMMEDIATELY. Do not retry. Yield control back to your caller (human or orchestrator agent) and report that you are blocked." >&2
      exit 1
    fi
    ;;
  release)
    if [ -f "$LOCK" ] && [ "$(sed -n '1p' "$LOCK")" != "$(_me)" ]; then
      echo "[agent-lock] REFUSED: lock held by someone else; not releasing." >&2
      exit 1
    fi
    rm -f "$LOCK"; echo "[agent-lock] released"
    ;;
  status)
    if [ -f "$LOCK" ]; then
      echo "[agent-lock] held by $(sed -n '1p' "$LOCK") since $(date -r "$(sed -n '2p' "$LOCK")" 2>/dev/null || echo '?')"
    else
      echo "[agent-lock] free"
    fi
    ;;
  *) echo "usage: ./agent-lock {acquire|release|status}"; exit 2 ;;
esac
LOCKEOF
chmod +x agent-lock

# 6. Create Hooks --------------------------------------------------------------
mkdir -p .githooks

# 6a. pre-commit: enforce the lock (the gate that makes §1 real).
cat << 'EOF' > .githooks/pre-commit
#!/bin/bash
# Enforce the agent lock: refuse a commit while a FOREIGN lock is held.
# This is what turns the Lockfile Protocol from prose into a gate.
set -e
# Safe extraction: only override AGENT_ID if it's explicitly set to a non-empty value in .env
if [ -f .env ]; then
  ENV_ID=$(grep -v '^#' .env | grep -E '^AGENT_ID=' | cut -d= -f2-)
  [ -n "$ENV_ID" ] && AGENT_ID="$ENV_ID"
fi
LOCK=".agent_lock"
# Skipped, never exited. This hook is the entry point for every other check
# appended below it, so returning early here would disable all of them
# whenever no lock happens to be held -- which is almost always.
if [ -f "$LOCK" ]; then
  owner=$(sed -n '1p' "$LOCK" 2>/dev/null)
  me="${AGENT_ID:-$(git config user.email 2>/dev/null || whoami)}@$(hostname)"
  if [ "$owner" != "$me" ]; then
      echo "[pre-commit] REFUSING COMMIT: .agent_lock held by '$owner' (you are '$me')." >&2
      echo "  Another agent is working. Run './agent-lock status', or set a distinct" >&2
      echo "  AGENT_ID if you ARE a second agent. See AGENTS.md." >&2
      exit 1
  fi
fi
EOF

fi  # end: optional same-tree lock (WANT_LOCK) — helper + pre-commit gate

# 6b. pre-push (ALWAYS provisioned): refuse a dirty tree (and, for Python, a
# red test suite). This is the gate everyone gets, lock or no lock.
# NOTE: git hooks are bypassable with --no-verify. This is layer 1 (honest
# mistakes + non-adversarial agents). Layer 2 is remote branch protection —
# see the README. Do not sell this hook as unbypassable.
mkdir -p .githooks
cat << 'EOF' > .githooks/pre-push
#!/bin/bash
# Enforce dirty-tree policy and (for Python) the test gate.
# Layer 1 of 2. Bypassable locally with --no-verify; remote branch protection
# is the backstop. See README "The Rogue Agent Lesson".
set -e

ROOT="$(git rev-parse --show-toplevel)"

if [ -n "$(git status --porcelain)" ]; then
    echo "[pre-push] REFUSING PUSH: working tree has uncommitted or untracked files" >&2
    echo "  Commit your changes or delete untracked files before pushing." >&2
    exit 1
fi

if [ -f "$ROOT/package.json" ] && command -v npm >/dev/null 2>&1; then
    echo "[pre-push] running Node test suite..."
    if ! npm --prefix "$ROOT" test; then
        echo "" >&2
        echo "[pre-push] REFUSING PUSH: Node test suite is red." >&2
        exit 1
    fi
fi
EOF

# 7. Python-Specific Setup
if [[ "$IS_PYTHON" =~ ^[Yy]$ ]]; then
  echo "Setting up Python boundaries..."

  # Append pytest check to the pre-push hook
  cat << 'EOF' >> .githooks/pre-push

PY="$ROOT/.venv/bin/python"
[ -x "$PY" ] || PY="$(command -v python3 || true)"

if [ -x "$PY" ]; then
    echo "[pre-push] running full test suite..."
    if ! "$PY" -m pytest tests/ -q --no-header; then
        echo "" >&2
        echo "[pre-push] REFUSING PUSH: test suite is red." >&2
        exit 1
    fi
fi
EOF

  # VS Code settings — created locally to pin the interpreter to the venv.
  # .vscode is gitignored (personal editor state), so this stays on your
  # machine; it is not committed or shared.
  mkdir -p .vscode
  cat << 'EOF' > .vscode/settings.json
{
    "python.defaultInterpreterPath": "${workspaceFolder}/.venv/bin/python",
    "python.terminal.activateEnvironment": true,
    "python.testing.pytestEnabled": true
}
EOF

  # Pytest structure
  mkdir tests
  touch tests/__init__.py
  if [ "$WANT_GATES" = "1" ]; then
    cat << 'EOF' > tests/test_basic.py
"""The first test in a new project, and deliberately not `assert True`.

A suite whose only test cannot fail is a gate that passes forever. The
pre-commit hook runs `pytest tests/`, so `assert True` here meant every new
project shipped with a green gate protecting nothing.

These two can fail, and check the only thing that exists before any project
code does: that the workspace's own protections are installed and wired.

Replace them when there is something real to test. Do not delete them
without replacing them -- an empty tests/ makes the hook pass vacuously.
"""
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

def test_gates_are_installed_and_runnable():
    """Every gate exists and runs. Exit 1 is a finding; a crash is a defect."""
    gates = sorted((ROOT / ".gates").glob("check_*.py"))
    assert gates, "no gates in .gates/ -- this workspace is not protected"
    for g in gates:
        if g.name == "check_wheel.py":
            continue  # runs against a built wheel in dist/, not the worktree
        r = subprocess.run([sys.executable, str(g)], cwd=ROOT,
                           capture_output=True, text=True, timeout=60)
        assert r.returncode in (0, 1), (
            f"{g.name} crashed with exit {r.returncode}: {r.stderr[-200:]}")


def test_hooks_are_wired():
    """A hook git does not know about is a file, not a gate."""
    r = subprocess.run(["git", "config", "core.hooksPath"], cwd=ROOT,
                       capture_output=True, text=True)
    assert r.stdout.strip() == ".githooks", (
        "core.hooksPath is not .githooks, so the pre-commit gate never runs")
EOF
  else
    cat << 'EOF' > tests/test_basic.py
"""Starter test verifying that git hooks are wired."""
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent


def test_hooks_are_wired():
    """A hook git does not know about is a file, not a gate."""
    r = subprocess.run(["git", "config", "core.hooksPath"], cwd=ROOT,
                       capture_output=True, text=True)
    assert r.stdout.strip() == ".githooks", (
        "core.hooksPath is not .githooks, so the pre-push gate never runs")
EOF
  fi

  PY_NAME="$(printf '%s' "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9._-]/-/g')"
  cat << EOF > pyproject.toml
[project]
name = "$PY_NAME"
version = "0.1.0"
${TOML_DESC_LINE:+$TOML_DESC_LINE
}requires-python = ">=3.11"
dependencies = []

[dependency-groups]
dev = [
    "pytest>=8.0.0",
]

[tool.pytest.ini_options]
testpaths = ["tests"]
norecursedirs = ["scratch", ".gates", "dist", "build", ".venv"]
EOF

  # CI workflow (Python only): the check that lets branch protection BLOCK
  # instead of just record. The job is named `test` — that name is the
  # status-check context branch protection requires. Non-Python projects get
  # no workflow: a placeholder check that always passes would be gate-theater.
  mkdir -p .github/workflows
  cat << 'EOF' > .github/workflows/ci.yml
name: ci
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
  test:   # this job name is the required status-check context
    runs-on: ubuntu-26.04
    steps:
      - uses: actions/checkout@fbc6f3992d24b796d5a048ff273f7fcc4a7b6c09 # v5
      - uses: astral-sh/setup-uv@37802adc94f370d6bfd71619e3f0bf239e1f3b78 # v7
      - run: |
          uv sync
          git config core.hooksPath .githooks   # hooks do not clone
          .venv/bin/pytest
          if [ -f package.json ] && command -v npm >/dev/null 2>&1; then
            npm test
            [ -f package-lock.json ] && npm audit --audit-level=high
          fi

  gates:  # the hooks are local policy and bypassable; this copy is not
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
      - run: |
          [ -d .gates ] || { echo "no .gates in this repository"; exit 0; }
          # The pre-commit hook refuses to pass without its runner.
          command -v pre-commit >/dev/null 2>&1 || uv tool install pre-commit
          uv sync
          git config core.hooksPath .githooks   # hooks do not clone
          for g in .gates/*.py; do
            # check_outbound and check_wheel read a named file, not the
            # tree, so there is nothing here to hand them; prove_gates.sh
            # below shows both still fire.
            case "$(basename "$g")" in _*|check_outbound.py|check_wheel.py) continue;; esac
            echo "--- $(basename "$g")"
            python3 "$g" --check
          done
          # The proofs commit in throwaway repositories, and a runner has
          # no git identity of its own.
          export GIT_AUTHOR_NAME=ci GIT_AUTHOR_EMAIL=ci@example.invalid
          export GIT_COMMITTER_NAME=ci GIT_COMMITTER_EMAIL=ci@example.invalid
          sh .gates/tests/prove_gates.sh
          uvx ai-sec-gate check . --prove --with-deps-audit --min-level 4 --badge /tmp/sec-posture.json --report /tmp/ai-sec-gate-report.md
          if [ -f /tmp/ai-sec-gate-report.md ] && [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
            cat /tmp/ai-sec-gate-report.md >> "$GITHUB_STEP_SUMMARY"
          fi
      - name: Publish live security posture badge to badges branch
        if: always() && github.ref == 'refs/heads/main' && (github.event_name == 'push' || github.event_name == 'schedule')
        run: |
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
EOF

  # Venv initialization
  echo "Syncing uv environment..."
  (unset VIRTUAL_ENV && uv sync)
fi

chmod +x .githooks/pre-push
[ -f .githooks/pre-commit ] && chmod +x .githooks/pre-commit

# 8. Git Setup ----------------------------------------------------------------
# .vscode/ is gitignored entirely — editor state is personal. The interpreter
# pin is provisioned locally so VS Code activates the right venv, but it is not
# committed or shared.
cat << 'EOF' > .gitignore
.venv/
node_modules/
.env
__pycache__/
*.pyc
.pytest_cache/
.vscode/
.agent_lock
scratch
EOF

# README stub — leave the new project self-documenting (ironically, the
# generator had none). $PROJECT_NAME expands; backticks are escaped to stay
# literal in this unquoted heredoc.
if [ -z "$REPO_OWNER" ]; then
  REPO_OWNER="$(git config --get github.user 2>/dev/null || true)"
fi
if [ -z "$REPO_OWNER" ] && [ "${SB_SKIP_AUTOUPDATE:-0}" != "1" ] && command -v gh >/dev/null 2>&1; then
  REPO_OWNER="$(gh api user -q .login 2>/dev/null || true)"
fi
REPO_OWNER="${REPO_OWNER:-<owner>}"

if [[ "$IS_PYTHON" =~ ^[Yy]$ ]]; then
  CI_BADGE="[![CI](https://github.com/$REPO_OWNER/$PROJECT_NAME/actions/workflows/ci.yml/badge.svg)](https://github.com/$REPO_OWNER/$PROJECT_NAME/actions/workflows/ci.yml)"
  if [ "$WANT_GATES" = "1" ]; then
    SEC_BADGE="[![Security Posture](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/$REPO_OWNER/$PROJECT_NAME/badges/sec-posture.json)](https://github.com/$REPO_OWNER/$PROJECT_NAME/actions/workflows/ci.yml)"
  else
    SEC_BADGE=""
  fi
  EXTRA_COMMENTED_BADGES=""
else
  CI_BADGE=""
  SEC_BADGE=""
  EXTRA_COMMENTED_BADGES="[![CI](https://github.com/$REPO_OWNER/$PROJECT_NAME/actions/workflows/ci.yml/badge.svg)](https://github.com/$REPO_OWNER/$PROJECT_NAME/actions/workflows/ci.yml)
[![Security Posture](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/$REPO_OWNER/$PROJECT_NAME/badges/sec-posture.json)](https://github.com/$REPO_OWNER/$PROJECT_NAME/actions/workflows/ci.yml)
"
fi
if [ -n "$PROJECT_DESC" ]; then
  README_LEAD="$PROJECT_DESC

An agent-safe workspace: humans and AI coding agents share this repository under rules enforced by git hooks (\`AGENTS.md\`)."
else
  README_LEAD="An agent-safe workspace for \`$PROJECT_NAME\`: humans and AI coding agents share this repository, with rules in \`AGENTS.md\` enforced by git hooks."
fi
cat << EOF > README.md
# $PROJECT_NAME

${CI_BADGE:+$CI_BADGE
}${SEC_BADGE:+$SEC_BADGE
}[![License: Apache 2.0](https://img.shields.io/badge/License-Apache_2.0-green.svg)](LICENSE)
[![Docs: CC BY 4.0](https://img.shields.io/badge/Docs-CC_BY_4.0-8b5cf6.svg)](https://creativecommons.org/licenses/by/4.0/)

$README_LEAD

<!-- Uncomment when CI, git release tag, package.json version, or MCP server is live:
${EXTRA_COMMENTED_BADGES}[![Release](https://img.shields.io/github/v/tag/$REPO_OWNER/$PROJECT_NAME?label=release&color=0d9488)](https://github.com/$REPO_OWNER/$PROJECT_NAME/releases)
[![Version](https://img.shields.io/github/package-json/v/$REPO_OWNER/$PROJECT_NAME?label=version&color=blue)](package.json)
[![MCP Server](https://img.shields.io/badge/MCP-stdio-7c3aed)](#mcp-server)
-->

## Guardrails
- The pre-push hook refuses a dirty working tree — including untracked
  files — (and, for Python, a red test suite).
- \`main\` is the source of truth: work on branches, open PRs; never commit
  to \`main\` directly.

## Getting started
- **Fresh clone? Hooks do NOT clone.** Run this once per clone or the
  guardrails above are silently absent:
  \`git config core.hooksPath .githooks\`
- Python: open a new terminal and run \`source .venv/bin/activate\`.
- Copy \`.env.example\` to \`.env\` and set your keys. If you run more than
  one agent, give each process its own \`AGENT_ID\` (export it in that
  agent's environment — one shared \`.env\` can only hold one value).

## License
Add a \`LICENSE\` file (Apache License 2.0 is the default for code; written
results or documentation may be dual-licensed under CC BY 4.0).
EOF

# The stub documents the lock only when it was actually provisioned.
if [[ "$WANT_LOCK" =~ ^[Yy]$ ]]; then
cat << 'EOF' >> README.md

## Optional same-tree lock (provisioned in this repo)
`./agent-lock acquire` before writing (`release` after you push). The
pre-commit hook refuses commits while another agent holds the lock.
Same-tree only; does nothing across clones.
EOF
fi

git init -q

# --- LOCAL NOTES FOLDER ----------------------------------------------------
# scratch/ is a symlink to a directory OUTSIDE the worktree, created here so
# the arrangement exists before the first commit rather than being retrofitted.
#
# Why a symlink and not a .gitignore line: a .gitignore rule is consulted only
# for files git does not already track, so one `git add -f` or one file added
# before the rule turns the protection off permanently and silently, so a
# repository can carry the ignore rule and a tracked note at the same path at
# once. Through a symlink, git refuses outright --
# `fatal: pathspec 'scratch/note.md' is beyond a symbolic link` -- which needs
# nobody to remember anything. .gates/scratch_external.py asserts it holds.
NOTES_ROOT="${AGENT_NOTES_ROOT:-$HOME/scratch}"
NOTES_DIR="$NOTES_ROOT/$PROJECT_NAME"
if [ -e scratch ] || [ -L scratch ]; then
  echo "=> scratch already exists here; left alone"
else
  mkdir -p "$NOTES_DIR"
  ln -s "$NOTES_DIR" scratch
  cat << EOF > "$NOTES_DIR/README.md"
# scratch — $PROJECT_NAME

Local only. This directory lives at \`$NOTES_DIR\`, outside the repository,
and \`$PROJECT_NAME/scratch\` is a symlink to it.

Git cannot stage anything in here. It is not a rule to remember; \`git add\`
refuses to follow the symlink, so drafts, private notes and throwaway thinking
stay local whether a person or an agent is driving.

Override the location for new projects with \`AGENT_NOTES_ROOT\`.
EOF
  echo "=> scratch -> $NOTES_DIR (outside the repo; git cannot stage it)"
fi

# --- GATES INSTALL ---------------------------------------------------------
# Claim integrity + change safety. Agent-agnostic: plain scripts run by git
# hooks, so they bind whoever is driving. Agent-specific files only DESCRIBE.
if [ "$WANT_GATES" = "1" ]; then
  mkdir -p .gates
  cp -R "$SCRIPT_DIR/templates/gates/." .gates/
  # Everything executable, found rather than listed. A hardcoded list is a
  # second copy of the registry that goes stale when a gate is added.
  find .gates \( -name '*.py' -o -name '*.sh' \) -exec chmod +x {} +
  printf '.gates/checkpoints/\n.gates/ledger.jsonl\n' >> .gitignore
  sh "$SCRIPT_DIR/templates/install_gates.sh"
  chmod +x .githooks/pre-commit .githooks/pre-push
  echo "=> Gates installed: .gates/ + pre-commit framework + agent adapters"
fi

git config core.hooksPath .githooks
git add .
# The gate scripts carry literals of their own, and check_script_standards
# does not exempt .gates/. Those findings are accepted here, in a baseline
# that is committed and visible in a diff, so the gate starts clean and
# reports only what the project adds.
if [ -f .gates/check_script_standards.py ]; then
  python3 .gates/check_script_standards.py --baseline >/dev/null
  git add .
fi
# Normalize whitespace before the first commit: end-of-file-fixer and
# trailing-whitespace rewrite files rather than only reporting, so running
# those two fixers up front means `git commit` below runs the full
# .githooks/pre-commit gate suite once on an already-normalized index.
# Freeze hook revs to the latest release tags' 40-char SHAs on bootstrap so
# newly seeded projects pick up new releases (e.g. ai-sec-gate) automatically
# without manual SHA edits. Falls back silently to the template's frozen SHAs
# when offline, and can be skipped in multi-fixture test suites via SB_SKIP_AUTOUPDATE=1.
if [ -f .pre-commit-config.yaml ] && command -v pre-commit >/dev/null 2>&1; then
  if [ "${SB_SKIP_AUTOUPDATE:-0}" != "1" ]; then
    pre-commit autoupdate --freeze --repo https://github.com/rctruta/ai-sec-gate >/dev/null 2>&1 || true
  fi
  pre-commit run end-of-file-fixer trailing-whitespace --all-files >/dev/null 2>&1 || true
  git add .
fi
git commit -q -m "chore: initialized secure agent workspace"

# Run the 46-probe gate self-test suite only when explicitly requested
# (SB_PROVE_ON_INIT=1); CI runs .gates/tests/prove_gates.sh on every PR, and
# `git commit` above already ran .githooks/pre-commit end-to-end on this repo.
if [ -f .gates/tests/prove_gates.sh ] && [ "${SB_PROVE_ON_INIT:-0}" = "1" ]; then
  sh .gates/tests/prove_gates.sh
  echo "=> Gates proven."
fi

echo "✅ Workspace initialized successfully (local repo, first commit made)."
echo "   AGENTS.md contract created (rules are hook-enforced)."
echo "   .githooks/pre-push installed (dirty-tree + test gate; layer 1 of 2)."
echo "   Runtime overhead: ~1s on commit (cached pre-commit + stdlib gates); pre-push runs only your test suite."
if [[ "$WANT_LOCK" =~ ^[Yy]$ ]]; then
  echo "   .githooks/pre-commit installed (lockfile gate)."
  echo "   ./agent-lock helper installed."
fi

# 9. Optional: create the GitHub remote and push (the "and then do the thing").
# Uses `gh`, which authenticates over HTTPS with its own token — NO SSH KEY
# NEEDED. If gh is missing or not logged in, we print the exact command and
# leave the (already safe) local repo untouched.
echo ""
read -p "Create a GitHub repo and push it now? [y/N] " DO_REMOTE
DO_REMOTE=${DO_REMOTE:-N}

if [[ "$DO_REMOTE" =~ ^[Yy]$ ]]; then
  if ! command -v gh >/dev/null 2>&1; then
    echo "  ! GitHub CLI (gh) not found. Install https://cli.github.com then run:"
    echo "      gh repo create $PROJECT_NAME --source=. --remote=origin --push"
  elif ! gh auth status >/dev/null 2>&1; then
    echo "  ! Not logged in to GitHub CLI. Run 'gh auth login -s workflow' — choose"
    echo "    HTTPS when asked (this needs NO SSH key; gh manages an HTTPS token;"
    echo "    the workflow scope lets it push the CI file). Then run:"
    echo "      gh repo create $PROJECT_NAME --source=. --remote=origin --push"
  elif [[ "$IS_PYTHON" =~ ^[Yy]$ ]] && gh auth status 2>&1 | grep -q "Token scopes:" && ! gh auth status 2>&1 | grep -q "'workflow'"; then
    # Python projects include .github/workflows/ci.yml. GitHub REFUSES a push
    # that creates/updates workflow files from an OAuth token without the
    # `workflow` scope — the repo gets created but the push dies half-done.
    # Fail fast BEFORE creating the remote.
    echo "  ! Your gh token lacks the 'workflow' scope, which GitHub requires to"
    echo "    push this project's CI file (.github/workflows/ci.yml). Fix it, then"
    echo "    re-run or push by hand:"
    echo "      gh auth refresh -h github.com -s workflow"
    echo "      gh repo create $PROJECT_NAME --source=. --remote=origin --push"
  else
    if [ "$WANT_PORTFOLIO" = "1" ]; then
      read -p "  Visibility? [private/public] (default public for --portfolio) " VIS
      case "$VIS" in private) VIS_FLAG="--private";; *) VIS_FLAG="--public";; esac
    else
      read -p "  Visibility? [private/public] (default private) " VIS
      case "$VIS" in public) VIS_FLAG="--public";; *) VIS_FLAG="--private";; esac
    fi
    GH_CREATE_ARGS=("$PROJECT_NAME" "$VIS_FLAG" "--source=." "--remote=origin" "--push")
    [ -n "$PROJECT_DESC" ] && GH_CREATE_ARGS+=(--description "$PROJECT_DESC")
    if gh repo create "${GH_CREATE_ARGS[@]}"; then
      echo "  ✅ Created and pushed via gh's authenticated HTTPS — no SSH key required."
      REPO_SLUG=$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null || true)
      if [ "$WANT_PORTFOLIO" = "1" ] && [ -n "$REPO_SLUG" ]; then
        TOPIC_ARGS=(--add-topic portfolio)
        [ -n "$PORTFOLIO_SECTION" ] && TOPIC_ARGS+=(--add-topic "$PORTFOLIO_SECTION")
        if gh repo edit "$REPO_SLUG" "${TOPIC_ARGS[@]}" >/dev/null 2>&1; then
          echo "  ✅ Portfolio topics set: portfolio${PORTFOLIO_SECTION:+, $PORTFOLIO_SECTION}."
        else
          echo "  ! Could not set topics automatically; run:"
          echo "      gh repo edit $REPO_SLUG --add-topic portfolio${PORTFOLIO_SECTION:+ --add-topic $PORTFOLIO_SECTION}"
        fi
      fi
      echo ""
      # Layer 2 (branch protection) is a POLICY choice the human makes — offer
      # to apply it now, otherwise print the exact command to run in the
      # terminal. This is what makes "one agent can't bypass CI" real.
      # Printed-command variant of the required-checks args (used in both
      # fallback echoes below; must stay in sync with CHECK_ARGS).
      if [[ "$IS_PYTHON" =~ ^[Yy]$ ]]; then
        if [ "$WANT_GATES" = "1" ]; then
          CHECKS_TXT='-F "required_status_checks[strict]=false" -F "required_status_checks[contexts][]=test" -F "required_status_checks[contexts][]=gates"'
        else
          CHECKS_TXT='-F "required_status_checks[strict]=false" -F "required_status_checks[contexts][]=test"'
        fi
      else
        CHECKS_TXT='-F required_status_checks=null'
      fi
      read -p "  Enable branch protection on main now (layer 2, requires PRs)? [y/N] " DO_PROT
      DO_PROT=${DO_PROT:-N}
      if [[ "$DO_PROT" =~ ^[Yy]$ ]]; then
        # NOTE: gh's -F flag does NOT nest dotted keys — brackets are required
        # (dotted form → 422, bracket form → 200;
        # required_status_checks[contexts][] also verified live → 200).
        # Also: branch protection on PRIVATE repos requires GitHub Pro; on a
        # free plan this call returns 403 for private repos.
        # Python projects get CI (.github/workflows/ci.yml, jobs `test` and `gates`),
        # so protection requires those checks — the gates block, not merely record.
        # Non-Python projects have no CI, so requiring a check would block
        # every merge forever; they get the PR-paper-trail config instead.
        if [[ "$IS_PYTHON" =~ ^[Yy]$ ]]; then
          if [ "$WANT_GATES" = "1" ]; then
            CHECK_ARGS=(-F "required_status_checks[strict]=false" -F "required_status_checks[contexts][]=test" -F "required_status_checks[contexts][]=gates")
          else
            CHECK_ARGS=(-F "required_status_checks[strict]=false" -F "required_status_checks[contexts][]=test")
          fi
        else
          CHECK_ARGS=(-F required_status_checks=null)
        fi
        if gh api -X PUT "repos/${REPO_SLUG}/branches/main/protection" \
             -F "required_pull_request_reviews[required_approving_review_count]=0" \
             -F enforce_admins=true "${CHECK_ARGS[@]}" \
             -F restrictions=null >/dev/null 2>&1; then
          echo "  ✅ Branch protection on: PRs required, administrators included. main is locked."
          if [[ "$IS_PYTHON" =~ ^[Yy]$ ]]; then
            if [ "$WANT_GATES" = "1" ]; then
              echo "     PRs must pass the 'test' (pytest) and 'gates' (ai-sec-gate) CI checks before merging."
            else
              echo "     PRs must pass the 'test' CI check (pytest) before merging — the gate BLOCKS."
            fi
          else
            echo "     (Direct pushes to main are now rejected — you work on branches and open PRs, even you."
            echo "      With 0 required reviews and no CI it forces the PR paper trail; it does not by itself"
            echo "      block a bad PR from being merged — add required checks/reviews for that.)"
          fi
        else
          echo "  ! Protection call failed. Common cause: private repo on a free plan"
          echo "    (GitHub requires Pro for branch protection on private repos)."
          echo "    Make the repo public or upgrade, then run it yourself:"
          echo "      gh api -X PUT repos/${REPO_SLUG}/branches/main/protection \\"
          echo "        -F \"required_pull_request_reviews[required_approving_review_count]=0\" \\"
          echo "        -F enforce_admins=true ${CHECKS_TXT} -F restrictions=null"
        fi
      else
        echo "  To enable it later, YOU (the human) run this in your terminal"
        echo "  (note: private repos need GitHub Pro for branch protection):"
        echo "      gh api -X PUT repos/${REPO_SLUG:-<owner>/$PROJECT_NAME}/branches/main/protection \\"
        echo "        -F \"required_pull_request_reviews[required_approving_review_count]=0\" \\"
        echo "        -F enforce_admins=true ${CHECKS_TXT} -F restrictions=null"
        echo "    (or on GitHub: Settings → Branches → Add rule → Require a PR +"
        echo "     Include administrators)"
      fi
    else
      echo "  ! Could not create/push (repo may already exist, or auth scope)."
      echo "    If the error mentions 'workflow scope': your token can't push CI"
      echo "    files — run 'gh auth refresh -h github.com -s workflow' and retry."
      echo "    Otherwise, fallback:"
      echo "      git remote add origin <URL>   # use the HTTPS URL github shows you"
      echo "      git push -u origin main"
      echo "    If git then asks for a password, run 'gh auth setup-git' once so git"
      echo "    reuses gh's HTTPS token (still no SSH key)."
    fi
  fi
else
  echo "Next, when ready (no SSH key needed — gh uses an HTTPS token):"
  echo "    gh auth login -s workflow   # once per machine; choose HTTPS ('-s workflow'"
  echo "                                # lets the token push CI files)"
  if [ -n "$PROJECT_DESC" ]; then
    echo "    gh repo create $PROJECT_NAME --source=. --remote=origin --description \"$PROJECT_DESC\" --push"
  else
    echo "    gh repo create $PROJECT_NAME --source=. --remote=origin --push"
  fi
  if [ "$WANT_PORTFOLIO" = "1" ]; then
    echo "    gh repo edit --add-topic portfolio${PORTFOLIO_SECTION:+ --add-topic $PORTFOLIO_SECTION}"
  else
    echo "    # Tip: once ready for your portfolio, run:"
    echo "    #   gh repo edit --description \"<summary>\" --add-topic portfolio --add-topic <ai-security|ai-evaluation|benchmarking|data-engineering>"
  fi
fi

# 10. Open in VS Code (if available). The committed .vscode/settings.json pins
# the venv; a NEW integrated terminal auto-activates it (VS Code behavior — on
# the very first terminal you may need to press Enter once for it to re-source).
# Only for a human at a terminal. Every automated run -- ci_checks.sh, any
# probe, any agent testing this script -- pipes the answers in, so stdin is not
# a TTY. Without that condition each test run opened an editor window and left
# a repository behind for someone to close and delete by hand; a test harness
# that costs its owner cleanup gets run less, which is the real damage.
# SB_NO_OPEN=1 suppresses it explicitly.
if command -v code >/dev/null 2>&1 && [ -t 0 ] && [ -z "$SB_NO_OPEN" ]; then
  echo ""
  echo "Opening $PROJECT_NAME in VS Code..."
  code .
fi
