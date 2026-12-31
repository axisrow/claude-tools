#!/usr/bin/env bash
# Команды передаются хуку как данные, git и gh не запускаются.
set -euo pipefail
HOOK="$(cd "$(dirname "$0")/.." && pwd)/hooks/git-branch-guard.sh"

run_hook() {
  jq -nc --arg cmd "$1" '{tool_input:{command:$cmd}}' | "$HOOK"
}

for cmd in 'gh pr merge 145 --squash --delete-branch' \
           '  gh pr merge 145 --squash --delete-branch' \
           $'\t  gh pr merge -d' \
           'gh -R example/project pr merge 145 --squash --delete-branch' \
           'gh --repo=example/project pr merge 145 -sd' \
           'gh pr -R example/project merge 145 -d' \
           'gh pr merge 145 --repo example/project -sd' \
           'gh -Rexample/project pr merge -d' \
           'gh pr -R=example/project merge -d' \
           'gh --repo example/project pr merge -d' \
           'gh pr merge --delete-branch' \
           $'gh\tpr  merge --delete-branch 145 --squash' \
           'gh pr merge 145 -d' \
           'gh pr merge 145 -sd' \
           'gh pr merge 145 -ds' \
           'gh pr merge 145 -md' \
           'gh pr merge 145 -rd' \
           'gh pr merge 145 -sdbtext' \
           'gh pr merge 145 --delete-branch=1' \
           'gh pr merge 145 -sd=True' \
           'gh pr merge 145 --delete-branch;' \
           'gh pr merge 145 --delete-branch&&echo done' \
           'gh pr merge 145 -d>log' \
           $'gh pr merge 145 --squash \\\n  --delete-branch' \
           $'gh\\\n pr merge --body "--delete-branch" -d' \
           'gh pr merge --body "" -d' \
           $'gh pr merge 145 --body "one\ntwo" --delete-branch' \
           $'gh -R example/project pr \\\n merge 145 --delete-\\\nbranch' \
           'gh pr merge 145 --delete-branch="true"' \
           "gh pr merge 145 -sd='1'" \
           'gh pr merge 145 "--delete-branch"' \
           'gh pr merge --delete-branch=true'; do
  output="$(run_hook "$cmd")"
  jq -es 'length == 1 and (.[0].hookSpecificOutput |
    .hookEventName == "PreToolUse" and .permissionDecision == "ask" and
    (.permissionDecisionReason | contains("stacked PR")))' <<<"$output" >/dev/null ||
    { echo "Ожидалось предупреждение о stacked PR: $cmd" >&2; exit 1; }
done

for cmd in 'gh pr merge 145 --squash' 'gh pr merge --delete-branch=false' \
           '  gh pr merge 145 --squash' \
           '  echo gh pr merge -d' \
           'gh -R example/project pr merge 145 --squash' \
           'gh pr --repo=example/project merge 145 -sd=false' \
           'gh -R example/project pr merge --delete-branch=bad' \
           'gh pr merge 145 -sd=false' \
           'gh pr merge 145 --delete-branch=0' \
           'gh pr merge 145 --delete-branch=bad' \
           'gh pr merge 145 -bdraft' \
           'gh pr merge 145 --delete-branch="false"' \
           "gh pr merge 145 --delete-branch='false'" \
           $'gh pr merge 145 --body "one\n --delete-branch example"' \
           'gh pr merge --body "--delete-branch"' \
           "gh pr merge -t '-sd'" \
           $'gh pr merge 145\necho --delete-branch' \
           'gh pr merge 145 -sx' \
           'gh pr merge --delete-branch-extra' 'echo gh pr merge -d'; do
  output="$(run_hook "$cmd")"
  [[ -z "$output" ]] || { echo "Лишний запрос: $cmd" >&2; exit 1; }
done
