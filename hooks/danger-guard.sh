#!/usr/bin/env bash
# PreToolUse/Bash. Только анализ текста, без выполнения команды или вызова git.
set -euo pipefail
command -v jq >/dev/null 2>&1 || exit 0
input=$(jq -ce 'select(.tool_input.command | type == "string")' 2>/dev/null) || exit 0
cmd=$(jq -r '.tool_input.command' <<< "$input")
norm=$(printf '%s' "$cmd" | tr -s ' \t' ' ')

# Журнал содержит исходную команду. Создаём приватно, не пишем в симлинки.
log_match() (
  [[ -n ${HOME:-} ]] || return 1
  local dir="$HOME/.claude/logs"
  local log="$dir/danger-guard.jsonl"
  umask 077
  mkdir -p "$dir" || return 1
  [[ ! -L $log && ( ! -e $log || -f $log ) ]] || return 1
  jq -c --arg pattern "$1" '{
    time:(now | todateiso8601),hookId:"danger-guard",pattern:$pattern,
    command:.tool_input.command,decision:"ask",sessionId:(.session_id // .sessionId // null)
  }' <<< "$input" >> "$log"
)

ask() {
  log_match "$1" 2>/dev/null || :  # Ошибка записи не должна отменить ask.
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
  local sub=${1:-} flag force=0 dirs=0 match=0
  case "$sub" in
    stash|restore) ;;
    checkout|reset|clean)
      shift
      for flag in "$@"; do
        case "$sub:$flag" in
          checkout:--|reset:--hard) match=1; break ;;
          *:--) break ;;
          clean:--dry-run|clean:-[!-]*n*|clean:-n*) return 0 ;;
          clean:--force) force=1 ;;
          clean:--*) ;;
          clean:-*)
            [[ $flag != *f* ]] || force=1
            [[ $flag != *d* ]] || dirs=1 ;;
        esac
      done
      if [[ $sub == clean ]]; then
        (( force && dirs )) || return 0
      else
        (( match )) || return 0
      fi ;;
    *) return 0 ;;
  esac
  ask "git $sub" "git $sub может затронуть незакоммиченную работу. Сначала сохраните её в WIP-ветке: git add -A && git commit -m wip. Продолжить?"
}

# Как в git-branch-guard, проверяем первое слово, без алиасов и обёрток.
IFS=' ;|&<>' read -r -a words <<< "$norm"
if [[ ${words[0]:-} == git ]]; then
  check_git "${words[@]:1}"
fi

scope_ask() {
  ask "$1" "Команда ($1) может затронуть данные вне проекта или удалённый сервер. Продолжить?"
}

# Физические пути для существующих каталогов. Для новых файлов разбираем
# компоненты сами, включая .., без зависимости от GNU realpath -m.
check_path() {
  local pattern=$1 path=$2 part resolved='' rest
  if [[ -z $root ]]; then
    [[ ${CLAUDE_PROJECT_DIR:-} == /* ]] || scope_ask "$pattern"
    root=$(cd -P -- "$CLAUDE_PROJECT_DIR" 2>/dev/null && pwd -P) || scope_ask "$pattern"
    cwd=$(jq -r '.cwd // empty' <<< "$input")
    cwd=$(cd -P -- "${cwd:-$PWD}" 2>/dev/null && pwd -P) || scope_ask "$pattern"
  fi
  case "$path" in
    '~'|'~/'*) [[ -n ${HOME:-} ]] || scope_ask "$pattern"
               path="$HOME${path#\~}" ;;
    '~'*) scope_ask "$pattern" ;;
    /*) ;;
    *) path="$cwd/$path" ;;
  esac
  # Раскрытия shell и симлинки считаем неоднозначными. Никогда не используем eval.
  case "$path" in
    *'$'*|*'`'*|*'*'*|*'?'*|*'['*|*'{'*) scope_ask "$pattern" ;;
  esac
  rest=$path/
  while [[ -n $rest ]]; do
    part=${rest%%/*}
    rest=${rest#*/}
    case "$part" in
      ''|.) ;;
      ..) resolved=${resolved%/*} ;;
      *) resolved="$resolved/$part"
         [[ ! -L $resolved ]] || scope_ask "$pattern" ;;
    esac
  done
  [[ $root == / || $resolved == "$root" || $resolved == "$root/"* ]] || scope_ask "$pattern"
}

# Разбираем простую команду без подстановок. Сохраняем пробелы в путях.
# Перенаправление проверяем независимо от имени программы.
first= options=1
root=
word_re="^([^[:space:]<>&|;'\"\\\\]+|'[^']*'|\"[^\"]*\"|\\\\.)+"
redirect_re='^([0-9]*|&)>>?\|?'
fd_re='^&([0-9]+|-)'
redirect=0
while [[ -n $cmd ]]; do
  if [[ $cmd =~ ^[[:blank:]]+ ]]; then
    token=${BASH_REMATCH[0]}
  elif [[ $cmd =~ $redirect_re ]]; then
    token=${BASH_REMATCH[0]}
    redirect=1
  elif (( redirect )) && [[ $cmd =~ $fd_re ]]; then
    token=${BASH_REMATCH[0]}
    redirect=0
  elif [[ $cmd =~ $word_re ]]; then
    token=${BASH_REMATCH[0]}
    arg=${token//\"/}
    arg=${arg//\'/}
    arg=${arg//\\/}
    if (( redirect )); then
      check_path redirect "$arg"
      redirect=0
    elif [[ -z $first ]]; then
      first=$arg
      case "$first" in ssh|scp|dokku) scope_ask "$first" ;; esac
    elif [[ $first == docker ]]; then
      case "$arg" in -H*|--host|--host=*) scope_ask docker ;; esac
    elif [[ $first == dd ]]; then
      [[ $arg != of=* ]] || check_path dd "${arg#of=}"
    elif [[ $first =~ ^(rm|mv|chmod|chown)$ ]]; then
      if (( options )) && [[ $arg == -* ]]; then
        case "$arg" in
          --) options=0 ;;
          --target-directory=*) check_path "$first" "${arg#*=}" ;;
          -t?*) check_path "$first" "${arg#-t}" ;;
        esac
      else
        check_path "$first" "$arg"
      fi
    fi
  elif [[ $cmd == '<'* ]]; then
    token='<'
  else
    # Не интерпретируем вторую команду и сложные конструкции.
    break
  fi
  cmd=${cmd:${#token}}
done
if (( redirect )); then scope_ask redirect; fi
