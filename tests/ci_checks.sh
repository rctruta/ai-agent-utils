#!/bin/bash
# ci_checks.sh — the generator's own gate. Run by .github/workflows/ci.yml.
# Asserts that init-agent-project.sh provisions exactly what the README claims,
# on each interactive path. Remote behavior (repo creation, branch protection)
# is NOT covered here — it can't run without side effects; see README §A for
# how those were verified live.
set -e
cd "$(dirname "$0")/.."
SCRIPT="$PWD/init-agent-project.sh"

echo "1) script parses and this repo's own pre-commit hook is wired"
bash -n "$SCRIPT"
[ -x .githooks/pre-commit ]

echo "2) every branch-protection call sends a valid shape (not just: not one bad one)"
# This banned ONE invalid form -- the dotted required_x.y that never worked.
# A different invalid form, strict without contexts, then sailed past: a check
# that blacklists one known-bad shape says nothing about the next one.
# check_protection_call.py asserts the shapes that
# WORK instead, across scripts, markdown and workflows, and follows a shell
# variable when the flags arrive through one.
python3 "$(dirname "$0")/check_protection_call.py" --check

ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
run() { printf "$1" | bash "$SCRIPT" "$2" "$ROOT" "${@:3}" >/dev/null 2>&1; }

echo "3) default path: pre-push + claim gate — no lock, no CI workflow"
run 'N\nN\nN\n' plain
[ -f "$ROOT/plain/.githooks/pre-push" ]
grep -q 'package.json' "$ROOT/plain/.githooks/pre-push"
grep -q 'badge.svg' "$ROOT/plain/README.md"
grep -q 'img.shields.io/badge/License' "$ROOT/plain/README.md"
# pre-commit now exists because the claim gate lives there. It must contain the
# gate and must NOT contain the optional same-tree lock.
[ -f "$ROOT/plain/.githooks/pre-commit" ]
grep -q 'claim integrity gate' "$ROOT/plain/.githooks/pre-commit"
grep -q 'check_script_standards.py' "$ROOT/plain/.githooks/pre-commit"
! grep -q 'agent-lock' "$ROOT/plain/.githooks/pre-commit"
[ ! -e "$ROOT/plain/agent-lock" ]
[ ! -e "$ROOT/plain/.github/workflows/ci.yml" ]
! grep -q 'same-tree commit lock' "$ROOT/plain/AGENTS.md"
! grep -q 'agent-lock' "$ROOT/plain/README.md"

echo "4) lock opt-in path: helper + pre-commit + documented"
run 'N\ny\nN\n' locked
[ -x "$ROOT/locked/agent-lock" ]
[ -f "$ROOT/locked/.githooks/pre-commit" ]
grep -q 'same-tree commit lock' "$ROOT/locked/AGENTS.md"
grep -q 'Optional same-tree lock' "$ROOT/locked/README.md"

echo "5) python path: CI workflow provisioned, committed, job named 'test'"
run 'y\nN\nN\n' py
[ -f "$ROOT/py/.github/workflows/ci.yml" ]
grep -q '^  test:' "$ROOT/py/.github/workflows/ci.yml"
(cd "$ROOT/py" && git ls-files | grep -q 'workflows/ci.yml')
grep -q 'pytest' "$ROOT/py/pyproject.toml"
[ ! -e "$ROOT/py/requirements.txt" ]

echo "5b) gates: installed by default, provable, and skippable"
[ -f "$ROOT/plain/.gates/FACTS.yaml" ]
[ -x "$ROOT/plain/.gates/verify.py" ]
[ -x "$ROOT/plain/.gates/scan.py" ]
[ -f "$ROOT/plain/.claude/skills/gates/SKILL.md" ]
[ -f "$ROOT/plain/.cursor/rules/gates.mdc" ]
grep -q 'Claim integrity (enforced)' "$ROOT/plain/AGENTS.md"
# every gate must actually fire, and the hook must be proven through git:
# a proof that was skipped prints nothing, so its line is required here
(cd "$ROOT/plain" && ./.gates/tests/prove_gates.sh >"$ROOT/prove.log" 2>&1) || {
  echo "  FAIL: the gate proofs fail in a freshly seeded project" >&2
  grep -vE '^  PASS ' "$ROOT/prove.log" >&2; exit 1; }
for proof in 'accepts a clean staged file' 'refuses a violating staged file'; do
  grep -q "PASS  the pre-commit hook $proof end to end" "$ROOT/prove.log" || {
    echo "  FAIL: the end-to-end hook proof did not run: no '$proof' line" >&2
    grep -vE '^  PASS ' "$ROOT/prove.log" >&2; exit 1; }
done
# --no-gates restores the minimal path
run 'N\nN\nN\n' nogates --no-gates
[ ! -e "$ROOT/nogates/.gates" ]
[ ! -e "$ROOT/nogates/.claude" ]
! grep -q 'Claim integrity' "$ROOT/nogates/AGENTS.md"

echo "5c) no editor is opened on a non-interactive run"
# Every automated run pipes its answers in, so stdin is not a TTY. Before this
# condition existed, each test run opened a VS Code window and left a
# repository behind to close and delete by hand. A fake `code` on PATH proves
# the step is skipped rather than merely absent from CI, where `code` does not
# exist and the check would pass for the wrong reason.
FAKEBIN="$(mktemp -d)"
printf '#!/bin/sh\necho OPENED >> "$FAKE_LOG"\n' > "$FAKEBIN/code"
chmod +x "$FAKEBIN/code"
FAKE_LOG="$FAKEBIN/opened.log"
export FAKE_LOG
PATH="$FAKEBIN:$PATH" run 'N\nN\nN\n' noeditor
[ ! -f "$FAKE_LOG" ]
rm -rf "$FAKEBIN"

echo "5d) GATES.md agrees with templates/gates/ (version + every script)"
python3 "$(dirname "$0")/check_registry.py" --check

echo "5e) a seeded Python project passes its own CI jobs from a fresh clone"
# The workflow text itself is executed, so the check cannot drift from what CI
# runs. Each job gets its own fresh clone, the condition CI has: no hooks
# path, no virtualenv, and nothing left behind by another job.
job_script() {
  awk -v job="  $1:" '
    /^  [a-z_-]+:/ { in_job = ($0 ~ "^" job) ; in_run = 0 }
    in_job && /- run: \|/ { in_run = 1; next }
    in_job && in_run { sub(/^          /, ""); print }
  ' "$ROOT/py/.github/workflows/ci.yml"
}
# A runner has no git identity either, and git must not guess one here.
printf '[user]\n\tuseConfigOnly = true\n' > "$ROOT/no-identity.gitconfig"
for job in test gates; do
  job_script "$job" > "$ROOT/$job.sh"
  [ -s "$ROOT/$job.sh" ] || { echo "  FAIL: no run block found for job '$job'" >&2; exit 1; }
  git clone -q "$ROOT/py" "$ROOT/clone-$job"
  (cd "$ROOT/clone-$job" && unset VIRTUAL_ENV && GIT_CONFIG_GLOBAL="$ROOT/no-identity.gitconfig" \
     GIT_CONFIG_SYSTEM=/dev/null sh -e "$ROOT/$job.sh" >"$ROOT/$job.log" 2>&1) || {
    echo "  FAIL: seeded CI job '$job' fails on a fresh clone" >&2
    tail -15 "$ROOT/$job.log" >&2; exit 1; }
done

echo "5f) invoked through a symlink, the gates are still found"
ln -s "$SCRIPT" "$ROOT/init-link"
printf 'N\nN\nN\n' | bash "$ROOT/init-link" vialink "$ROOT" >/dev/null 2>&1
[ -f "$ROOT/vialink/.gates/VERSION" ]

echo "5g) gates wanted but templates missing: refused before anything is created"
mkdir "$ROOT/bare"
cp "$SCRIPT" "$ROOT/bare/init-agent-project.sh"
if printf 'N\nN\nN\n' | bash "$ROOT/bare/init-agent-project.sh" orphan "$ROOT" >/dev/null 2>&1; then
  echo "  FAIL: seeded a project without the gates it was asked for" >&2; exit 1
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
echo "$HELP_OUT" | grep -q -- '--description'
echo "$HELP_OUT" | grep -q -- '--section'
[ ! -e "$ROOT/--help" ]
bash "$SCRIPT" -h >/dev/null

echo "8) --lite mode: minimal workspace with pre-push guard, no gates/AGENTS/scratch/CI"
run 'N\n' liteproj --lite
[ -d "$ROOT/liteproj/.git" ]
[ -f "$ROOT/liteproj/.gitignore" ]
[ -f "$ROOT/liteproj/README.md" ]
[ -x "$ROOT/liteproj/.githooks/pre-push" ]
grep -q 'ls-files --error-unmatch .env' "$ROOT/liteproj/.githooks/pre-push"
[ "$(git -C "$ROOT/liteproj" config core.hooksPath)" = ".githooks" ]
[ ! -e "$ROOT/liteproj/.gates" ]
[ ! -e "$ROOT/liteproj/AGENTS.md" ]
[ ! -e "$ROOT/liteproj/scratch" ]
[ ! -e "$ROOT/liteproj/.github" ]
git -C "$ROOT/liteproj" rev-parse HEAD >/dev/null

echo "8b) --lite --python: non-interactive Python venv"
bash "$SCRIPT" --lite --python litepy "$ROOT" >/dev/null 2>&1
[ -f "$ROOT/litepy/pyproject.toml" ]
[ ! -e "$ROOT/litepy/requirements.txt" ]
[ -x "$ROOT/litepy/.venv/bin/python" ]

echo "8c) --portfolio / --description / --section: README first prose paragraph & topic validation"
OUT_PORTFOLIO="$(printf 'N\nN\n' | bash "$SCRIPT" --no-gates --python --portfolio --description "Deterministic evaluator for agent memory graphs." --section ai-evaluation portproj "$ROOT" 2>&1)"
# First non-heading, non-badge prose line in README.md must be the project description (before HTML comments)
FIRST_PROSE="$(awk '/^#/ || /^\[\!/ || /^$/ { next } { print; exit }' "$ROOT/portproj/README.md")"
[ "$FIRST_PROSE" = "Deterministic evaluator for agent memory graphs." ]
grep -q 'description = "Deterministic evaluator for agent memory graphs."' "$ROOT/portproj/pyproject.toml"
echo "$OUT_PORTFOLIO" | grep -q -- '--add-topic portfolio --add-topic ai-evaluation'
# Default README also starts with a real prose paragraph (not an HTML comment)
PLAIN_FIRST_PROSE="$(awk '/^#/ || /^\[\!/ || /^$/ { next } { print; exit }' "$ROOT/plain/README.md")"
case "$PLAIN_FIRST_PROSE" in "<!--"*) echo "  FAIL: README starts with HTML comment instead of prose" >&2; exit 1 ;; esac
# Unknown section topic must be rejected up front
if bash "$SCRIPT" --section not-a-valid-topic badtopic "$ROOT" >/dev/null 2>&1; then
  echo "  FAIL: accepted an invalid --section topic" >&2; exit 1
fi
[ ! -e "$ROOT/badtopic" ]

echo "9) the protection-call checker itself refuses and spares the right lines"
# A checker is only trustworthy once it has been seen to do both. The dotted
# path is an error in a field that BUILDS the request and correct in a --jq
# expression that READS the response, so the narrow rule is the whole point.
PC="$(mktemp -d)"
mkdir -p "$PC/sends" "$PC/reads"
# Assembled, never literal: written out in full this line would itself be a
# finding, and the checker scans this file.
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
