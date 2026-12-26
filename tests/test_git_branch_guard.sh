#!/usr/bin/env bash
# Команды передаются хуку как данные, git и gh не запускаются.
set -euo pipefail
HOOK="$(cd "$(dirname "$0")/.." && pwd)/hooks/git-branch-guard.sh"

run_hook() {
  jq -nc --arg cmd "$1" '{tool_input:{command:$cmd}}' | "$HOOK"
}

for cmd in 'gh pr merge 145 --squash --delete-branch' \
           'gh pr merge --delete-branch' \
           $'gh\tpr  merge --delete-branch 145 --squash' \
           'gh pr merge 145 -d' \
           'gh pr merge --delete-branch=true'; do
  output="$(run_hook "$cmd")"
  jq -es 'length == 1 and (.[0].hookSpecificOutput |
    .hookEventName == "PreToolUse" and .permissionDecision == "ask" and
    (.permissionDecisionReason | contains("stacked PR")))' <<<"$output" >/dev/null ||
    { echo "Ожидалось предупреждение о stacked PR: $cmd" >&2; exit 1; }
done

for cmd in 'gh pr merge 145 --squash' 'gh pr merge --delete-branch=false' \
           'gh pr merge --delete-branch-extra' 'echo gh pr merge -d'; do
  output="$(run_hook "$cmd")"
  [[ -z "$output" ]] || { echo "Лишний запрос: $cmd" >&2; exit 1; }
done
