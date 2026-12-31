#!/usr/bin/env bash
# Только синтетические репозитории и локальный транспорт.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
hook="$root/hooks/sync-main-after-merge.sh"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
git init -q -b main "$tmp/source"
cd "$tmp/source"
git config user.name test
git config user.email test@example.invalid
echo base > file
git add file
git commit -qm base
base=$(git rev-parse HEAD)
git clone -q . "$tmp/local"
git -C "$tmp/local" worktree add -q -b worker "$tmp/worker"
echo local > "$tmp/local/file"
echo worker > "$tmp/worker/file"
git -C "$tmp/worker" add file
echo merged > tracked
git add tracked
git commit -qm merged
tip=$(git rev-parse HEAD)
git tag unrelated
cd "$tmp/worker"

success='{"stdout":"","interrupted":false}'
run_hook() {
  jq -nc --arg cwd "$PWD" --arg cmd "$1" --argjson result "${2-$success}" '
    {hook_event_name:"PostToolUse",tool_name:"Bash",cwd:$cwd,
     tool_input:{command:$cmd},tool_response:$result}' | "$hook" > "$tmp/out" 2> "$tmp/err"
  test ! -s "$tmp/err"
}
quiet() {
  run_hook "$@"
  test ! -s "$tmp/out"
}
# Символьный origin/main не должен сдвинуть HEAD соседнего worktree.
ref=refs/remotes/origin/main
git symbolic-ref "$ref" refs/heads/main
run_hook 'gh pr merge 1'
test "$(git -C ../local rev-parse HEAD)" = "$base"
git -C ../local diff --cached --quiet
test "$(git symbolic-ref "$ref")" = refs/heads/main
test ! -s "$tmp/out"
git update-ref --no-deref "$ref" "$base"

for cmd in 'gh pr view' 'echo gh pr merge' 'gh pr merge --auto' 'gh pr merge --help' \
           'gh pr merge 1 --auto=true' 'gh pr merge 1 --auto=false' \
           'gh pr merge 1 --help=true' 'gh pr merge 1 --disable-auto=true' \
           'gh pr merge 1 -sRother/repo' 'gh pr merge 1 -sR other/repo' \
           'gh pr merge 1 -sh' 'gh pr merge 1 -h=true' \
           'gh pr merge 1 || true' 'gh pr merge -R other/repo 1' 'gh pr merge 1 &'; do
  quiet "$cmd"
done
for result in '"error"' '{"exitCode":1}' '{"interrupted":true}' '{"backgroundTaskId":"job"}'; do
  quiet 'gh pr merge 1' "$result"
done
test "$(git rev-parse origin/main)" = "$base"
git config remote.origin.fetch "refs/heads/main:refs/heads/unrelated"
echo sentinel > "$(git rev-parse --git-path FETCH_HEAD)"
run_hook $'  gh  pr\tmerge 1 --squash'
test "$(git rev-parse origin/main)" = "$tip"
jq -e '.systemMessage | contains("origin/main")' "$tmp/out" >/dev/null
test "$(git branch --show-current)" = worker
test "$(git rev-parse HEAD)" = "$base"
test "$(git show :file)" = worker
test "$(cat file)" = worker
test "$(git -C ../local branch --show-current)" = main
test "$(git rev-parse main)" = "$base"
test "$(cat ../local/file)" = local
test -z "$(git tag)"
test -z "$(git branch --list unrelated)"
test "$(cat "$(git rev-parse --git-path FETCH_HEAD)")" = sentinel
quiet 'gh pr merge 1'
git update-ref "$ref" "$base"
run_hook 'gh pr merge 1 -sd'
test "$(git rev-parse origin/main)" = "$tip"
git remote set-url origin "$tmp/missing"
quiet 'gh pr merge 1'
cd "$tmp/source"
quiet 'gh pr merge'
cd "$tmp"
quiet 'gh pr merge'
jq -e '[.hooks[] | select(.id=="sync-main-after-merge")] | length==1 and
  (.[0] | .event=="PostToolUse" and .matcher=="Bash" and .enabled==false and
   .command=="hooks/sync-main-after-merge.sh")' "$root/registry.json" >/dev/null
echo 'OK sync-main-after-merge'
