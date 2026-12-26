#!/usr/bin/env bash
# Запускать через bash. Команды передаются как данные и не выполняются.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
hook="$repo/hooks/danger-guard.sh"
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
export HOME="$sandbox/home" CLAUDE_PROJECT_DIR="$sandbox/project"
mkdir -p "$HOME" "$CLAUDE_PROJECT_DIR/sub"
cd "$CLAUDE_PROJECT_DIR"

check() {
  local expected=$1 cmd=$2 out
  out=$(jq -nc --arg cmd "$cmd" --arg cwd "$PWD" \
    '{tool_input:{command:$cmd},cwd:$cwd,session_id:"mock"}' | "$hook")
  if [[ $expected == pass ]]; then
    [[ -z $out ]] || { echo "Лишний ask: $cmd"; exit 1; }
  else
    [[ -n $out ]] && jq -e --arg reason "$expected" '.hookSpecificOutput |
      .hookEventName=="PreToolUse" and .permissionDecision=="ask" and
      (.permissionDecisionReason | contains($reason))' <<< "$out" >/dev/null ||
      { echo "Нет ask: $cmd"; exit 1; }
  fi
}

# Git принимает все непустые однозначные префиксы этих опций.
for flag in --h --ha --har --hard; do
  check 'git reset' "git reset $flag"
  check pass "git reset -- $flag"
done
for flag in --f --fo --for --forc --force; do
  check 'git clean' "git clean $flag -d"
  check pass "git clean $flag -d -n"
done

# Редиректы не попадают в argv. Проверяем также цели, похожие на опции.
for redir in '2>/dev/null' '2>> "my log"' '2>&1' '<input' '&>out' '> -n' '2>err <in'; do
  check 'git checkout' "git checkout $redir -- file"
  check 'git clean' "git clean $redir -fd"
  check pass "git clean $redir -fd -n"
done
check 'git restore' 'git \
  restore .'
check 'git reset' 'git re\
set --ha\
rd'
check 'git stash' 'git>out stash'
check 'git clean' 'git clean>out -fd'
check pass 'git reset > --hard'
check pass 'git clean -fd >out -n'
check pass 'git -C "dir>name" status'

for cmd in 'git stash' 'git   stash    push' $' \tgit\tstash pop' 'git stash list' \
  'git checkout -- file' 'git checkout HEAD -- file' 'git restore .' \
  'git reset --hard HEAD~' 'git clean -fd' 'git clean -xdf' 'git clean -f -d' \
  'git -C "My Project" restore .' 'git -C "My Project" stash list' \
  "git -C 'My Project' reset --hard" 'git -C My\ Project checkout -- file' \
  'git clean -fd -enode_modules/' 'git clean -fdenode_modules/' \
  'git clean -fd -e -n' 'git clean -fd --exclude -n' \
  'git -C "My \"Project\"" restore .' 'git clean -fd -n --no-dry-run' \
  'git clean -fd --dry-run --no-d' 'git clean -fd --excl -n' \
  'git clean -fd --e -n' 'git clean -fd # preview with -n' \
  'git -C sub stash drop' 'git stash; echo done'; do
  check 'git add -A && git commit -m wip' "$cmd"
done
for cmd in 'git status' 'git checkout main' 'git reset --soft' 'git clean -nd' \
  'git clean -nfd' 'git stashx' 'echo git stash' 'sudo git stash' 'g stash' \
  'git -C "My Project" status' 'git clean -fd -enode_modules/ -n' \
  'git clean -fdnecache/' 'git clean -efd' 'git clean -e -fd' \
  'git -C "My \"Project\"" status' 'git clean -fd -n --no-dry-run -n' \
  'git clean -fd --excl=cache -n' 'git clean -fd -n # --no-dry-run' \
  'git clean -fd --excl "#cache" -n' 'git clean -fd -n -- --no-dry-run' \
  'git log --grep=stash' 'git reset -- --hard'; do
  check pass "$cmd"
done
[[ -z $(PATH="$sandbox" /bin/bash "$hook" <<< '{"tool_input":{"command":"git stash"}}' 2>&1) ]]
[[ -z $("$hook" <<< '{}') ]]
jq -e '[.hooks[] | select(.id=="danger-guard")] | length==1 and
  (.[0] | .event=="PreToolUse" and .matcher=="Bash" and .enabled==false and
   .command=="hooks/danger-guard.sh")' "$repo/registry.json" >/dev/null
echo 'OK: git'
