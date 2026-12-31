#!/usr/bin/env bash
# claude-tools#17. PostToolUse/Bash после одиночного gh pr merge.
# Не исполняем входную строку. Неоднозначные команды пропускаем.
exec 2>/dev/null
input=$(cat)
cmd=$(jq -er '
  select(.hook_event_name == "PostToolUse" and .tool_name == "Bash")
  | select(.tool_input.run_in_background != true)
  | select(.tool_response | type == "object" and
      (.interrupted != true) and (.backgroundTaskId == null) and
      ((.exitCode // .exit_code // 0) == 0))
  | .tool_input.command | strings
' <<< "$input") || exit 0

# Простые аргументы без перенаправлений, подстановок, URL и цепочек.
pattern='^[[:blank:]]*gh[[:blank:]]+pr[[:blank:]]+merge([[:blank:]]+[a-zA-Z0-9_.=/-]+)*[[:blank:]]*$'
[[ $cmd =~ $pattern ]] || exit 0
# В группе коротких флагов перед R или h могут идти флаги без значения.
skip='[[:blank:]](-[dmrs]*[Rh][^[:blank:]]*|--(repo|auto|disable-auto|help)(=[^[:blank:]]*)?)([[:blank:]]|$)'
[[ $cmd =~ $skip ]] && exit 0

cwd=$(jq -er '.cwd | strings | select(startswith("/"))' <<< "$input") || exit 0
cd -- "$cwd" || exit 0
git remote get-url origin >/dev/null || exit 0
ref=refs/remotes/origin/main
# fetch разыменует символическую ссылку и может сдвинуть чужую ветку.
git symbolic-ref --quiet "$ref" >/dev/null && exit 0
before=$(git rev-parse --verify "$ref")
# Не применяем пользовательские refspec, не пишем FETCH_HEAD других операций.
GIT_TERMINAL_PROMPT=0 git fetch --quiet --no-tags --no-prune --no-recurse-submodules \
  --no-write-fetch-head --refmap= origin "refs/heads/main:$ref" >/dev/null || exit 0
after=$(git rev-parse --verify "$ref") || exit 0
[[ $before != "$after" ]] || exit 0
git merge-base --is-ancestor "$after" HEAD
if [[ $? == 1 ]]; then
  echo '{"systemMessage":"В origin/main появились новые коммиты, которых нет в текущей ветке. Рабочее дерево не изменено."}'
fi
exit 0
