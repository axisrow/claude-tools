#!/usr/bin/env bash
set -euo pipefail
cli="$(cd "$(dirname "$0")/.." && pwd)/bin/context-audit"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" CLAUDE_CONFIG_DIR="$tmp/config" PATH="$tmp:$PATH"
cd -P "$tmp"
cat > claude <<'MOCK'
#!/usr/bin/env bash
echo "$PWD $*" >> "$HOME/calls"
echo "${RESULT:-invalid}"
MOCK
chmod +x claude
check() {
  local expected=$1 rc=0
  shift
  "$cli" "$@" >out 2>&1 || rc=$?
  if [[ $rc != "$expected" ]]; then cat out; echo "rc=$rc expected=$expected $*"; exit 1; fi
}
has() { grep -Fq -- "$1" out || { cat out; echo "нет $1"; exit 1; }; }

export LC_ALL=C
p="$PWD/projects/my repo"
mkdir -p "$p/.git" "$PWD/projects/small"
m="$CLAUDE_CONFIG_DIR/projects/$(echo "$p" | sed 's/[^a-zA-Z0-9]/-/g')/memory"
mkdir -p "$m"
touch "$PWD/projects/small/CLAUDE.md"
check 0 audit --fleet projects
check 2 audit --fleet projects --probe
check 2 audit --probe
check 2 cleanup --project "$p" --probe
check 2 audit --project missing
printf '# Intro\n## Data\n' >"$p/CLAUDE.md"
jq -nr '"x"*30000' >>"$p/CLAUDE.md"
jq -nrj '"я"*420' >"$m/MEMORY.md"
cp "$p/CLAUDE.md" original
check 1 audit --fleet projects
has 'my repo'
has 'small'
has 'строка 3'
has 'секция 2'
has '12007'
has '200'
has '12207'
has '@file'
has 'не отвечай по памяти'
[[ ! -e calls ]]
export RESULT='{"type":"result","usage":{"input_tokens":10,"cache_creation_input_tokens":11,"cache_read_input_tokens":20}}'
check 1 audit --project "$p" --probe
has '$0.0082'
has 'baseline: 41 токенов'
grep -Fxq "$p -p hi --output-format json" calls
[[ $(wc -l <calls) == 1 ]]
export RESULT='{"type":"result","is_error":true,"usage":{"input_tokens":1}}'
check 2 audit --project "$p" --probe
export RESULT='{}'
check 2 audit --project "$p" --probe

echo '[важно](keep.md)' >>"$m/MEMORY.md"
touch "$m/fresh.md"
mv "$p/CLAUDE.md" instructions
check 0 audit --project "$p"
touch -t 200001010000 "$m/old note.md" "$m/keep.md" "$m/MEMORY.md"
ln -s "$m/old note.md" "$m/link.md"
check 1 audit --project "$p"
has 'old note.md'
check 0 cleanup --project "$p"
[[ -f "$m/old note.md" && ! -e "$m/_archive" ]]
ln -s "$tmp" "$m/_archive"
check 2 cleanup --project "$p" --apply
unlink "$m/_archive"
mkdir "$m/_archive"
echo saved >"$m/_archive/old note.md"
check 2 cleanup --project "$p" --apply
grep -qx saved "$m/_archive/old note.md"
mv "$m/_archive/old note.md" saved
check 0 cleanup --project "$p" --apply
check 0 cleanup --project "$p" --apply
[[ -f "$m/_archive/old note.md" && ! -e "$m/old note.md" && -L "$m/link.md" ]]
[[ -f "$m/keep.md" && -f "$m/MEMORY.md" && -f "$m/fresh.md" ]]
check 0 audit --project "$p"
mv instructions "$p/CLAUDE.md"
cmp original "$p/CLAUDE.md"

# Два физических каталога, различающихся только завершающим переводом строки.
other="$p"$'\n'
other_memory="${m%/memory}-/memory"
mkdir -p "$other" "$other_memory"
touch -t 200001010000 "$m/plain.md" "$other_memory/other.md"
check 0 cleanup --project "$other" --apply
[[ -f "$m/plain.md" && -f "$other_memory/_archive/other.md" ]]
export RESULT='{"type":"result","usage":{"input_tokens":1,"cache_creation_input_tokens":0,"cache_read_input_tokens":0}}'
: >calls
check 0 audit --project "$other" --probe
printf '%s -p hi --output-format json\n' "$other" >expected
cmp expected calls

# Симлинк в Git-проекте не мешает проверке памяти и соседнего проекта.
mv "$m/plain.md" plain.md
mv "$p/CLAUDE.md" "$p/AGENTS.md"
ln -s AGENTS.md "$p/CLAUDE.md"
mkdir projects/small/.git
check 0 audit --fleet projects
has "$m/MEMORY.md"
has 'small/CLAUDE.md'
[[ $(grep -c 'Итого' out) == 2 ]]
if grep -Fq "$p/CLAUDE.md" out; then exit 1; fi
check 2 audit --project "$p"
# По отдельности файлы ниже порога. Вместе превышают его без крупных строк и секций.
mkdir budget
budget_memory="$CLAUDE_CONFIG_DIR/projects/$(echo "$PWD/budget" | sed 's/[^a-zA-Z0-9]/-/g')/memory"
mkdir -p "$budget_memory"
jq -nr 'range(1;5) | "# A", (. as $i | range(4) | "x" * (600 + $i * 50))' >budget/CLAUDE.md
check 0 audit --project budget
if grep -q 'секция' out; then exit 1; fi
jq -nr 'range(1;4) | "# B", (. as $i | range(4) | "y" * (600 + $i * 100))' >"$budget_memory/MEMORY.md"
check 1 audit --project budget
has 'порог 8000'
has 'MEMORY.md: секция 11 — 3603 Б'
has 'CLAUDE.md: секция 16 — 3203 Б'
has 'MEMORY.md: секция 6 — 3203 Б'
[[ $(grep -c 'секция' out) == 3 ]]
# CRLF не входит в размеры строк и секций, но входит в оценку токенов.
mkdir crlf
printf '%0999d\r\n' 1 2 3 4 5 >crlf/CLAUDE.md
check 0 audit --project crlf
has 'Итого ≈ 2002 токенов'
printf '%01000d\r\n' 6 >>crlf/CLAUDE.md
check 1 audit --project crlf
has 'строка 6 — 1000 Б'
has 'секция 1 — 5995 Б'
echo 'context-audit OK'
