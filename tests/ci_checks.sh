#!/bin/bash
# ci_checks.sh — generator contract tests for ai-agent-utils v1.0.0.
set -e
cd "$(dirname "$0")/.."
SCRIPT="$PWD/init-agent-project.sh"
export SB_SKIP_AUTOUPDATE=1

echo "1) script parses and this repo's own pre-commit hook is wired"
bash -n "$SCRIPT"
bash -n "$PWD/templates/set_branch_protection.sh"
[ -x .githooks/pre-commit ]

echo "2) every branch-protection call sends a valid shape"
python3 "$(dirname "$0")/check_protection_call.py" --check

ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
run() { printf "$1" | bash "$SCRIPT" "$2" "$ROOT" "${@:3}" >/dev/null 2>&1; }

echo "3) default path: pre-push + SHA-pinned pre-commit + SECURITY.md + CODEOWNERS, zero .gates/"
run 'N\nN\n' plain --owner octocat
[ -f "$ROOT/plain/.githooks/pre-push" ]
grep -q 'package.json' "$ROOT/plain/.githooks/pre-push"
[ -f "$ROOT/plain/.githooks/pre-commit" ]
grep -q 'pre-commit run --hook-stage pre-commit' "$ROOT/plain/.githooks/pre-commit"
[ -f "$ROOT/plain/.pre-commit-config.yaml" ]
grep -q 'ai-sec-gate' "$ROOT/plain/.pre-commit-config.yaml"
[ -f "$ROOT/plain/SECURITY.md" ]
[ -f "$ROOT/plain/.github/CODEOWNERS" ]
grep -q '@octocat' "$ROOT/plain/.github/CODEOWNERS"
[ ! -e "$ROOT/plain/.gates" ]
[ ! -e "$ROOT/plain/scratch" ]
! grep -q 'agent-lock' "$ROOT/plain/.githooks/pre-commit"
[ ! -e "$ROOT/plain/agent-lock" ]
[ ! -e "$ROOT/plain/.github/workflows/ci.yml" ]
! grep -q 'Same-Tree Commit Lock' "$ROOT/plain/AGENTS.md"
! grep -q 'agent-lock' "$ROOT/plain/README.md"

echo "4) lock opt-in path (--lock): helper + pre-commit + documented"
run 'N\nN\n' locked --no-gates --lock
[ -x "$ROOT/locked/agent-lock" ]
[ -f "$ROOT/locked/.githooks/pre-commit" ]
grep -q 'Same-Tree Commit Lock' "$ROOT/locked/AGENTS.md"
grep -q 'Optional Same-Tree Lock' "$ROOT/locked/README.md"

echo "5) python path: central reusable security/CodeQL workflow, Dependabot, evergreen badges"
run 'y\nN\n' py --owner octocat
[ -f "$ROOT/py/.github/workflows/ci.yml" ]
[ ! -e "$ROOT/py/.github/workflows/codeql.yml" ]
[ -f "$ROOT/py/.github/dependabot.yml" ]
grep -q '^  test:' "$ROOT/py/.github/workflows/ci.yml"
grep -q '^  security:' "$ROOT/py/.github/workflows/ci.yml"
grep -q 'reusable-security.yml@' "$ROOT/py/.github/workflows/ci.yml"
grep -q 'with-deps-audit: true' "$ROOT/py/.github/workflows/ci.yml"
grep -q '^  publish-badge:' "$ROOT/py/.github/workflows/ci.yml"
grep -q 'reusable-publish-badge.yml@' "$ROOT/py/.github/workflows/ci.yml"
grep -q 'persist-credentials: false' "$ROOT/py/.github/workflows/ci.yml"
(cd "$ROOT/py" && git ls-files | grep -q 'workflows/ci.yml')
grep -q 'pytest' "$ROOT/py/pyproject.toml"
[ ! -e "$ROOT/py/requirements.txt" ]
[ ! -e "$ROOT/py/.gates" ]
grep -q 'github.com/octocat/py/actions/workflows/ci.yml' "$ROOT/py/README.md"
grep -q 'raw.githubusercontent.com/octocat/py/badges/sec-posture.json' "$ROOT/py/README.md"
grep -q 'raw.githubusercontent.com/octocat/py/badges/latest.json' "$ROOT/py/README.md"

echo "5b) --no-gates skips pre-commit, SECURITY.md, CodeQL, Dependabot"
run 'N\nN\n' nogates --no-gates
[ ! -e "$ROOT/nogates/.pre-commit-config.yaml" ]
[ ! -e "$ROOT/nogates/SECURITY.md" ]
[ ! -e "$ROOT/nogates/.gates" ]

echo "5c) no editor is opened on a non-interactive run"
FAKEBIN="$(mktemp -d)"
printf '#!/bin/sh\necho OPENED >> "$FAKE_LOG"\n' > "$FAKEBIN/code"
chmod +x "$FAKEBIN/code"
FAKE_LOG="$FAKEBIN/opened.log"
export FAKE_LOG
PATH="$FAKEBIN:$PATH" run 'N\nN\n' noeditor --no-gates
[ ! -f "$FAKE_LOG" ]
rm -rf "$FAKEBIN"

echo "5d) seeded Python test job passes from a fresh clone"
job_script() {
  awk -v job="  $1:" '
    /^  [a-z_-]+:/ { in_job = ($0 ~ "^" job) ; in_run = 0 }
    in_job && in_run && /^      - / { in_run = 0 }
    in_job && /- run: \|/ { in_run = 1; next }
    in_job && in_run { sub(/^          /, ""); print }
  ' "$ROOT/py/.github/workflows/ci.yml"
}
printf '[user]\n\tuseConfigOnly = true\n' > "$ROOT/no-identity.gitconfig"
job_script test > "$ROOT/test.sh"
[ -s "$ROOT/test.sh" ]
git clone -q "$ROOT/py" "$ROOT/clone-test"
(cd "$ROOT/clone-test" && unset VIRTUAL_ENV && GIT_CONFIG_GLOBAL="$ROOT/no-identity.gitconfig" \
   GIT_CONFIG_SYSTEM=/dev/null sh -e "$ROOT/test.sh" >"$ROOT/test.log" 2>&1) || {
  echo "  FAIL: seeded CI job 'test' fails on a fresh clone" >&2
  tail -15 "$ROOT/test.log" >&2; exit 1; }

echo "5e) invoked through a symlink, templates are still found"
ln -s "$SCRIPT" "$ROOT/init-link"
printf 'N\nN\n' | bash "$ROOT/init-link" vialink "$ROOT" >/dev/null 2>&1
[ -f "$ROOT/vialink/.pre-commit-config.yaml" ]

echo "5f) gates wanted but templates missing: refused before anything is created"
mkdir "$ROOT/bare"
cp "$SCRIPT" "$ROOT/bare/init-agent-project.sh"
if printf 'N\nN\n' | bash "$ROOT/bare/init-agent-project.sh" orphan "$ROOT" >/dev/null 2>&1; then
  echo "  FAIL: seeded a project without required templates" >&2; exit 1
fi
[ ! -e "$ROOT/orphan" ]

echo "6) hooks are wired (core.hooksPath) and first commit exists"
[ "$(git -C "$ROOT/plain" config core.hooksPath)" = ".githooks" ]
git -C "$ROOT/plain" rev-parse HEAD >/dev/null

echo "7) --help / -h prints usage without creating a directory"
HELP_OUT="$(bash "$SCRIPT" --help)"
echo "$HELP_OUT" | grep -q -- '--lite'
echo "$HELP_OUT" | grep -q -- '--python'
echo "$HELP_OUT" | grep -q -- '--portfolio'
echo "$HELP_OUT" | grep -q -- 'migrate'
[ ! -e "$ROOT/--help" ]
bash "$SCRIPT" -h >/dev/null

echo "8) --lite mode: minimal workspace with pre-push guard, no pre-commit/AGENTS/CI"
run 'N\n' liteproj --lite
[ -d "$ROOT/liteproj/.git" ]
[ -f "$ROOT/liteproj/.gitignore" ]
[ -f "$ROOT/liteproj/README.md" ]
[ -x "$ROOT/liteproj/.githooks/pre-push" ]
grep -q 'ls-files --error-unmatch .env' "$ROOT/liteproj/.githooks/pre-push"
[ "$(git -C "$ROOT/liteproj" config core.hooksPath)" = ".githooks" ]
[ ! -e "$ROOT/liteproj/.gates" ]
[ ! -e "$ROOT/liteproj/AGENTS.md" ]
[ ! -e "$ROOT/liteproj/.github" ]
git -C "$ROOT/liteproj" rev-parse HEAD >/dev/null

echo "8b) --lite --python: non-interactive Python venv"
bash "$SCRIPT" --lite --python litepy "$ROOT" >/dev/null 2>&1
[ -f "$ROOT/litepy/pyproject.toml" ]
[ ! -e "$ROOT/litepy/requirements.txt" ]
[ -x "$ROOT/litepy/.venv/bin/python" ]

echo "8c) --portfolio / --description / --section: README prose & topic validation"
OUT_PORTFOLIO="$(printf 'N\n' | bash "$SCRIPT" --no-gates --python --portfolio --description "Deterministic evaluator for agent memory graphs." --section ai-evaluation portproj "$ROOT" 2>&1)"
FIRST_PROSE="$(awk '/^#/ || /^\[\!/ || /^$/ { next } { print; exit }' "$ROOT/portproj/README.md")"
[ "$FIRST_PROSE" = "Deterministic evaluator for agent memory graphs." ]
grep -q 'description = "Deterministic evaluator for agent memory graphs."' "$ROOT/portproj/pyproject.toml"
echo "$OUT_PORTFOLIO" | grep -q -- '--add-topic portfolio --add-topic ai-evaluation'
PLAIN_FIRST_PROSE="$(awk '/^#/ || /^\[\!/ || /^$/ { next } { print; exit }' "$ROOT/plain/README.md")"
case "$PLAIN_FIRST_PROSE" in "<!--"*) echo "  FAIL: README starts with HTML comment instead of prose" >&2; exit 1 ;; esac
if bash "$SCRIPT" --section "Invalid Topic!" badtopic "$ROOT" >/dev/null 2>&1; then
  echo "  FAIL: accepted an invalid --section topic" >&2; exit 1
fi
[ ! -e "$ROOT/badtopic" ]

echo "9) the protection-call checker refuses and spares the right lines"
PC="$(mktemp -d)"
mkdir -p "$PC/sends" "$PC/reads"
_A="required_status"; _B="_checks"; DOT="$_A$_B.strict"
printf 'gh api -X PUT "repos/$R/branches/main/protection" \\\n  -F "%s=false"\n' "$DOT" \
  > "$PC/sends/x.sh"
printf 'gh api "repos/$R/branches/main/protection" \\\n  --jq %s"strict \\(.required_status_checks.strict)"%s\n' "'" "'" \
  > "$PC/reads/x.sh"
if python3 "$(dirname "$0")/check_protection_call.py" --check --root "$PC/sends" >/dev/null 2>&1; then
  echo "  FAIL: the checker did NOT refuse a dotted field in a sending position" >&2
  rm -rf "$PC"; exit 1
fi
if ! python3 "$(dirname "$0")/check_protection_call.py" --check --root "$PC/reads" >/dev/null 2>&1; then
  echo "  FAIL: the checker flagged a dotted path inside a --jq read" >&2
  rm -rf "$PC"; exit 1
fi
rm -rf "$PC"

echo "ALL CHECKS PASSED"
