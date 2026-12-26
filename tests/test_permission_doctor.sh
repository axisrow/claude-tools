#!/usr/bin/env bash
set -euo pipefail
cli="$(cd "$(dirname "$0")/.." && pwd)/bin/permission-doctor"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export HOME="$work"
unset CLAUDE_SETTINGS
mkdir "$HOME/.claude"
file="$HOME/.claude/settings.json"

expect() {
  local expected="$1" rc=0
  shift
  "$cli" "$@" >"$work/out" 2>&1 || rc=$?
  if [ "$rc" != "$expected" ]; then
    cat "$work/out" >&2
    echo "Ожидался exit $expected, получен $rc" >&2
    exit 1
  fi
}

# Сценарий #15. Проверяем только JSON, команды из правил не выполняются.
cat >"$work/orig" <<'JSON'
{"permissions":{"ask":["Bash(gh pr merge:*)"],"defaultMode":"auto"},
 "skipAutoPermissionPrompt":true,"env":{"TOKEN":"synthetic"}}
JSON
cp "$work/orig" "$file"
expect 1
grep -Fq 'Bash(gh pr merge:*)' "$work/out"
if grep -q synthetic "$work/out"; then exit 1; fi
cmp "$work/orig" "$file"
test ! -e "$file.bak"
expect 0 --fix
cmp "$work/orig" "$file.bak"
jq -e --slurpfile old "$work/orig" '
  . == ($old[0] | .autoMode.hard_deny = ["$defaults","Bash(gh pr merge:*)"])
' "$file" >/dev/null
expect 0
expect 0 --fix
cmp "$work/orig" "$file.bak"

file="$work/custom settings.json"
export CLAUDE_SETTINGS="$file"
for filter in 'del(.skipAutoPermissionPrompt)' '.skipAutoPermissionPrompt=false' \
              '.permissions.defaultMode="default"' '.permissions.disableAutoMode="disable"' \
              'del(.permissions.ask)' '.autoMode.hard_deny=["Bash(gh pr merge *)"]'; do
  jq "$filter" "$work/orig" >"$file"
  expect 0 --fix
  test ! -e "$file.bak"
done

jq '.permissions.ask += ["Read(x)", "Read(x)", "Edit"] |
    .autoMode = {hard_deny:["keep","Bash(gh pr merge *)"],allow:["ok"]}' "$work/orig" >"$file"
expect 1
if grep -q merge "$work/out"; then exit 1; fi
mkdir "$file.bak"
cp "$file" "$work/before"
expect 2 --fix
cmp "$work/before" "$file"
rmdir "$file.bak"
expect 0 --fix
jq -e --slurpfile old "$file.bak" '. == ($old[0] | .autoMode.hard_deny += ["Read(x)", "Edit"])' "$file" >/dev/null
expect 0

for invalid in '' '{' '{} {}' '{"permissions":{"ask":[false]}}' '{"autoMode":{"hard_deny":"oops"}}'; do
  echo "$invalid" >"$file"
  cp "$file" "$work/before"
  expect 2 --fix
  cmp "$work/before" "$file"
done
echo 'OK permission-doctor'
