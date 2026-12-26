#!/usr/bin/env bash
# PreToolUse/Bash. Только анализ текста, без выполнения команды или вызова git.
set -euo pipefail
command -v jq >/dev/null 2>&1 || exit 0
input=$(jq -ce 'select(.tool_input.command | type == "string")' 2>/dev/null) || exit 0
cmd=$(jq -r '.tool_input.command' <<< "$input")
norm=$(printf '%s' "$cmd" | tr -s ' \t' ' ')

ask() {
  jq -nc --arg reason "$2" '{hookSpecificOutput:{
    hookEventName:"PreToolUse",permissionDecision:"ask",permissionDecisionReason:$reason}}'
  exit 0
}

check_git() {
  # Пропускаем глобальные опции git, не принимаем их значения за подкоманду.
  while (( $# )); do
    case "$1" in
      -C|-c|--git-dir|--work-tree|--namespace|--config-env) shift ;;
      -*) ;;
      *) break ;;
    esac
    shift || return 0
  done
  local sub=${1:-} flag force=0 dirs=0 match=0 dry_run=0
  case "$sub" in
    stash|restore) ;;
    checkout|reset|clean)
      shift
      while (( $# )); do
        flag=$1
        shift
        case "$sub:$flag" in
          checkout:--|reset:--hard) match=1; break ;;
          *:--) break ;;
          clean:--force) force=1 ;;
          clean:--*)
            # Git принимает сокращения. У --exclude следующее слово — значение,
            # а для dry-run важна последняя опция до границы --.
            if [[ --exclude == "$flag"* ]]; then
              shift || :
            elif [[ --no-dry-run == "$flag"* && $flag == --no-d* ]]; then
              dry_run=0
            elif [[ --dry-run == "$flag"* ]]; then
              dry_run=1
            fi ;;
          clean:-*)
            # После -e остаток слова (или следующее слово) — шаблон исключения.
            if [[ $flag == *e && ${flag#*e} == "" ]]; then
              shift || :
            fi
            flag=${flag%%e*}
            [[ $flag != *n* ]] || dry_run=1
            [[ $flag != *f* ]] || force=1
            [[ $flag != *d* ]] || dirs=1 ;;
        esac
      done
      if [[ $sub == clean ]]; then
        (( force && dirs && !dry_run )) || return 0
      else
        (( match )) || return 0
      fi ;;
    *) return 0 ;;
  esac
  ask "git $sub" "git $sub может затронуть незакоммиченную работу. Сначала сохраните её в WIP-ветке: git add -A && git commit -m wip. Продолжить?"
}

# Как в git-branch-guard, проверяем первое слово, без алиасов и обёрток.
norm=${norm# }
if [[ $norm == 'git '* ]]; then
  # Собираем аргументы с кавычками и экранированными пробелами без eval.
  word_re="^([^[:space:]<>&|;'\"\\\\]+|'[^']*'|\"([^\"\\\\]|\\\\.)*\"|\\\\.)+"
  rest=${norm#git }
  words=(git)
  # Комментарий начинается только на границе слова вне кавычек.
  while [[ $rest != '#'* && $rest =~ $word_re ]]; do
    token=${BASH_REMATCH[0]}
    rest=${rest:${#token}}
    rest=${rest# }
    arg=${token//\"/}
    arg=${arg//\'/}
    words+=("${arg//\\/}")
  done
  check_git "${words[@]:1}"
fi
