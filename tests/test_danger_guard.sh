#!/usr/bin/env bash
# Запускать через bash. Команды передаются как данные и не выполняются.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
hook="$repo/hooks/danger-guard.sh"
sandbox=$(mktemp -d)
sandbox=$(cd "$sandbox" && pwd -P)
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

for cmd in 'git stash' 'git   stash    push' $' \tgit\tstash pop' 'git stash list' \
  'git checkout -- file' 'git checkout HEAD -- file' 'git restore .' \
  'git reset --hard HEAD~' 'git clean -fd' 'git clean -xdf' 'git clean -f -d' \
  'git -C sub stash drop' 'git stash; echo done'; do
  check 'git add -A && git commit -m wip' "$cmd"
done
for cmd in 'git status' 'git checkout main' 'git reset --soft' 'git clean -nd' \
  'git clean -nfd' 'git stashx' 'echo git stash' 'sudo git stash' 'g stash' \
  'git log --grep=stash' 'git reset -- --hard'; do
  check pass "$cmd"
done
[[ -z $(PATH="$sandbox" /bin/bash "$hook" <<< '{"tool_input":{"command":"git stash"}}' 2>&1) ]]
[[ -z $("$hook" <<< '{}') ]]
jq -e '[.hooks[] | select(.id=="danger-guard")] | length==1 and
  (.[0] | .event=="PreToolUse" and .matcher=="Bash" and .enabled==false and
   .command=="hooks/danger-guard.sh")' "$repo/registry.json" >/dev/null
echo 'OK: git'

ln -s "$HOME" link
for cmd in 'rm -rf ../files' 'rm -r -f sub/../../out' 'mv file ~/out' \
  'mv ../src file' 'mv -t../target file' 'chmod 777 "../a b"' 'chown u /etc/f' \
  'dd if=input of=../out' 'printf x>../out' 'echo hi >> ~/log' 'pwd 2>link/file' \
  'rm -rf -- "$HOME/out"' "mv file ${CLAUDE_PROJECT_DIR}-other/out" \
  'ssh server status' 'scp file host:path' 'dokku apps:list' 'docker -H tcp://host ps' \
  'docker --host=ssh://host ps' 'docker -Htcp://host ps'; do
  check 'проекта' "$cmd"
done
for cmd in 'rm -rf sub/../cache' 'mv a "sub/file name"' 'chmod 600 f' 'chown u sub' \
  'dd if=/dev/zero of=sub/f' 'echo x>sub/file' 'echo "x > /etc/file"' \
  'echo ok 2>&1' 'docker ps' 'echo ssh test' 'sudo rm -rf /other' \
  "rm -rf '$CLAUDE_PROJECT_DIR/sub/f'"; do
  check pass "$cmd"
done
cd sub
check pass 'mv f ../f'
check 'проекта' 'mv f ../../f'
cd ..
CLAUDE_PROJECT_DIR='' check 'проекта' 'rm -rf data'
echo 'OK: scope'

export HOME="$sandbox/logtest"
log="$HOME/.claude/logs/danger-guard.jsonl"
stats="$repo/bin/guard-stats"
check pass 'git status'
[[ ! -e $log ]]
check 'git stash' $'git   stash push -m "test"\necho x'
check 'git stash' 'git stash list'
check 'проекта' 'ssh server status'
jq -se 'length==3 and all(.[]; .hookId=="danger-guard" and
  .sessionId=="mock" and .decision=="ask" and (.time | fromdateiso8601 > 0)) and
  .[0].command=="git   stash push -m \"test\"\necho x" and .[2].pattern=="ssh"' "$log" >/dev/null
[[ $(wc -l < "$log") -eq 3 ]]
[[ $(ls -l "$log" | cut -c1-10) == -rw------- ]]
echo 'broken' >> "$log"
cat >> "$log" <<'JSONL'
{"hookId":"danger-guard","decision":"ask","pattern":{}}
{"hookId":"danger-guard","decision":"ask"}
{"hookId":"danger-guard","decision":"ask","pattern":""}
{"hookId":"danger-guard","decision":"pass","pattern":"ssh"}
{"hookId":"danger-guard","decision":"deny","pattern":"ssh"}
JSONL
[[ $("$stats") == $'2\task\tgit stash\n1\task\tssh\n1\tdeny\tssh' ]]
HOME="$sandbox/missing" "$stats"
mkdir -p "$sandbox/blocked"
touch "$sandbox/blocked/.claude"
HOME="$sandbox/blocked" check 'git stash' 'git stash'
echo 'OK: log + stats'
