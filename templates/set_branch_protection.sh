#!/bin/sh
# set_branch_protection.sh — harden GitHub branch protection & Actions settings.
#
#   set_branch_protection.sh                      detect required checks from ci.yml
#   set_branch_protection.sh --check <ctx>        override / repeat for multiple contexts
#   set_branch_protection.sh --reviews <N>        required PR approvals (default: 0 for solo)
#   set_branch_protection.sh --dry                print API calls without modifying GitHub
#
# Why server-side enforcement matters:
#   Local git hooks (.githooks/) are Layer 1 (advisory; bypassable with --no-verify).
#   Server-side branch protection + least-privilege Actions settings are Layer 2.
#
# Honest security boundary:
#   A repository administrator with GitHub Settings permission always holds root
#   control and can modify protection rules themselves. In practice, keep coding
#   agents on non-admin/scoped tokens, enable enforce_admins=true to prevent
#   accidental direct pushes, and disable workflow PR self-approval.
set -e

REPO="$(gh repo view --json nameWithOwner -q .nameWithOwner)"
BRANCH="$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name)"
WORKFLOW=".github/workflows/ci.yml"
if [ ! -f "$WORKFLOW" ] && [ -f ".github/workflows/test.yaml" ]; then
  WORKFLOW=".github/workflows/test.yaml"
fi
DRY=0
REVIEWS=0
CONTEXTS=""

while [ $# -gt 0 ]; do
  case "$1" in
    --dry) DRY=1 ;;
    --check)
      shift
      [ -n "${1:-}" ] || { echo "Error: --check requires a context name" >&2; exit 2; }
      CONTEXTS="${CONTEXTS:+$CONTEXTS,}$1"
      ;;
    --reviews)
      shift
      case "${1:-}" in
        ''|*[!0-9]*) echo "Error: --reviews requires a non-negative integer" >&2; exit 2 ;;
      esac
      REVIEWS="$1"
      ;;
    -h|--help)
      sed -n '2,18p' "$0"
      exit 0
      ;;
    *)
      echo "Error: unknown option '$1'" >&2
      exit 2
      ;;
  esac
  shift
done

# Auto-detect required status-check contexts from ci.yml + CodeQL (skip main-only publish jobs).
if [ -z "$CONTEXTS" ]; then
  if [ -f "$WORKFLOW" ]; then
    DETECTED="$(awk '
      /^jobs:/ { in_jobs=1; next }
      in_jobs && /^[^ ]/ { in_jobs=0 }
      in_jobs && /^  [a-zA-Z0-9_-]+:/ {
        name=$1; sub(/:.*/, "", name)
        cur=name
        if (name != "publish-badge" && name != "release" && name != "deploy" && name != "security") {
          out = (out ? out "," name : name)
        }
      }
      in_jobs && cur == "security" && /reusable-security\.yml/ {
        out = (out ? out ",security / gates" : "security / gates")
        has_codeql = 1
      }
      END {
        if (has_codeql) {
          out = (out ? out ",CodeQL" : "CodeQL")
        }
        print out
      }
    ' "$WORKFLOW")"
    CONTEXTS="$DETECTED"
  fi
  if [ -f ".github/workflows/codeql.yml" ]; then
    case ",$CONTEXTS," in
      *,CodeQL,*) ;;
      *) CONTEXTS="${CONTEXTS:+$CONTEXTS,}CodeQL" ;;
    esac
  fi
fi

if [ -z "$CONTEXTS" ]; then
  echo "Error: no check contexts found in $WORKFLOW; pass --check <name>." >&2
  exit 2
fi

echo "repo:     $REPO"
echo "branch:   $BRANCH"
echo "contexts: $CONTEXTS"
echo "reviews:  $REVIEWS"

# Verify every required context has already succeeded on the default branch so we
# never lock a repository waiting on a check name that no workflow emits.
# Note: GitHub's aggregate "CodeQL" check run is emitted on PRs; on push to the
# default branch, verify at least one "CodeQL (<lang>)" job succeeded.
SHA="$(gh api "repos/$REPO/commits/$BRANCH" --jq .sha)"
OLD_IFS="$IFS"
IFS=","
for CTX in $CONTEXTS; do
  if [ "$CTX" = "CodeQL" ]; then
    SEEN="$(gh api "repos/$REPO/commits/$SHA/check-runs" \
      --jq '[.check_runs[] | select((.name=="CodeQL" or (.name | contains("CodeQL ("))) and .conclusion=="success")] | length')"
  else
    SEEN="$(gh api "repos/$REPO/commits/$SHA/check-runs" \
      --jq "[.check_runs[] | select(.name==\"$CTX\" and .conclusion==\"success\")] | length")"
  fi
  if [ "${SEEN:-0}" -lt 1 ]; then
    echo "" >&2
    echo "REFUSING: '$CTX' has not been seen green on $BRANCH." >&2
    echo "  Requiring a context no workflow emits blocks every merge." >&2
    echo "  Run CI on $BRANCH first and retry." >&2
    exit 1
  fi
done
IFS="$OLD_IFS"

CTX_JSON="$(printf '%s' "$CONTEXTS" | awk -F',' '{
  printf "["
  for (i=1; i<=NF; i++) {
    printf "%s\"%s\"", (i>1 ? ", " : ""), $i
  }
  printf "]"
}')"

# Solo repos (--reviews 0) MUST keep require_code_owner_reviews=false, because
# GitHub refuses self-approval and would lock a solo owner out of merging PRs
# that touch CODEOWNERS files. Team repos (--reviews >= 1) enable it automatically.
if [ "$REVIEWS" -gt 0 ]; then
  CO_REVIEWS="true"
else
  CO_REVIEWS="false"
fi

PROT_BODY="$(printf '%s' "{
  \"required_status_checks\": { \"strict\": true, \"contexts\": ${CTX_JSON} },
  \"enforce_admins\": true,
  \"required_pull_request_reviews\": {
    \"dismiss_stale_reviews\": true,
    \"require_code_owner_reviews\": ${CO_REVIEWS},
    \"required_approving_review_count\": ${REVIEWS}
  },
  \"restrictions\": null,
  \"required_conversation_resolution\": true,
  \"allow_force_pushes\": false,
  \"allow_deletions\": false
}")"

ACTIONS_BODY='{"default_workflow_permissions":"read","can_approve_pull_request_reviews":false}'

if [ "$DRY" = "1" ]; then
  echo "would PUT repos/$REPO/branches/$BRANCH/protection:"
  echo "$PROT_BODY"
  echo "would PUT repos/$REPO/actions/permissions/workflow:"
  echo "$ACTIONS_BODY"
  echo "would PUT repos/$REPO/vulnerability-alerts"
  exit 0
fi

printf '%s' "$PROT_BODY" | gh api -X PUT "repos/$REPO/branches/$BRANCH/protection" --input - >/dev/null
printf '%s' "$ACTIONS_BODY" | gh api -X PUT "repos/$REPO/actions/permissions/workflow" --input - >/dev/null || true
gh api -X PUT "repos/$REPO/vulnerability-alerts" >/dev/null 2>&1 || true

gh api "repos/$REPO/branches/$BRANCH/protection" \
  --jq '"protected: checks=\(.required_status_checks.contexts) strict=\(.required_status_checks.strict) admins=\(.enforce_admins.enabled) force_push=\(.allow_force_pushes.enabled) deletions=\(.allow_deletions.enabled)"'
