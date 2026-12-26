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
# Явный режим CLI/SDK имеет приоритет над defaultMode.
jq '.permissions.defaultMode="default" | del(.skipAutoPermissionPrompt)' "$work/orig" >"$file"
cp "$file" "$work/before"
expect 1 --startup auto
grep -Fq 'Bash(gh pr merge:*)' "$work/out"
grep -Fxq 'Проверка запуска: auto' "$work/out"
cmp "$work/before" "$file"
expect 0 --startup interactive --fix
expect 0 --startup default
test ! -e "$file.bak"
expect 0 --fix --startup auto
cmp "$work/before" "$file.bak"
jq -e --slurpfile old "$work/before" '
  . == ($old[0] | .autoMode.hard_deny = ["$defaults","Bash(gh pr merge:*)"])
' "$file" >/dev/null
expect 0 --startup auto

file="$work/start.json"
export CLAUDE_SETTINGS="$file"
cp "$work/orig" "$file"
expect 0 --startup default --fix
grep -Fq "Сверка правил пропущена" "$work/out"
expect 2 --startup
expect 2 --startup typo --fix
expect 2 --startup auto --startup default
expect 2 --fix --fix
cmp "$work/orig" "$file"
# Встроенный auto только в подходящей интерактивной сессии.
for filter in 'del(.skipAutoPermissionPrompt)' 'del(.skipAutoPermissionPrompt,.permissions.defaultMode)'; do
  jq "$filter" "$work/orig" >"$file"
  expect 0
  expect 1 --startup interactive
  grep -Fq "Bash(gh pr merge:*)" "$work/out"
  expect 0 --startup default
done
jq '.permissions.disableAutoMode="disable"' "$work/orig" >"$file"
expect 0 --startup auto --fix
expect 0 --startup interactive --fix
for filter in '.skipAutoPermissionPrompt="true"' '.permissions.defaultMode=false' '.permissions.disableAutoMode=true'; do
  jq "$filter" "$work/orig" >"$file"
  cp "$file" "$work/before"
  expect 2 --startup auto --fix
  cmp "$work/before" "$file"
done
test ! -e "$file.bak"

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
# Массив больше 128 КиБ не помещается в один аргумент jq на Linux.
file="$work/large.json"
export CLAUDE_SETTINGS="$file"
jq '.permissions.ask = [range(511) | "Read(" + ("x" * 260) + tostring + ")"]' "$work/orig" >"$file"
cp "$file" "$work/before"
expect 0 --fix
cmp "$work/before" "$file.bak"
jq -e --slurpfile old "$file.bak" '
  . == ($old[0] | .autoMode.hard_deny = (["$defaults"] + .permissions.ask))
' "$file" >/dev/null
expect 0
echo 'OK permission-doctor'
