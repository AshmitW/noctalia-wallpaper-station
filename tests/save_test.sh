#!/usr/bin/env bash
# Runs scripts/save.sh on a real filesystem: no save ever replaces a file, a symlink or a
# folder that has the name, also one that appears while the copy runs.
# Usage: tests/save_test.sh [folder]   (default: a new temporary folder, removed after)
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
save="$root/wallpaper-station/scripts/save.sh"
own=0
if [ $# -ge 1 ]; then
  D="$1"
else
  D="$(mktemp -d)"
  own=1
fi
aux="$(mktemp -d)"
cleanup() {
  rm -rf "$aux"
  [ "$own" = 1 ] && rm -rf "$D"
}
trap cleanup EXIT
pass=0
fail=0
ok() {
  if eval "$2"; then pass=$((pass + 1)); else fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; fi
}
st() { echo "$D/.wallpaper-station-$RANDOM$RANDOM.tmp"; }
run() { sh "$save" "$@"; }

SRC="$aux/src.png"
head -c 300000 /dev/urandom > "$SRC"
links=1
ln -s x "$D/.probe" 2>/dev/null && rm -f "$D/.probe" || links=0
cd "$D" || exit 1

out=$(run new "$SRC" "$D" pic png "$(st)" 1)
ok "free name" '[ "$out" = 1 ] && cmp -s "$SRC" pic.png'
out=$(run new "$SRC" "$D" pic png "$(st)" 1)
ok "taken name goes to -2, the file there is unchanged" '[ "$out" = 2 ] && cmp -s "$SRC" pic-2.png'
echo mine > own.png
out=$(run new "$SRC" "$D" own png "$(st)" 1)
ok "a user's file is never replaced" '[ "$(cat own.png)" = mine ] && [ "$out" = 2 ]'
echo part > own.png.part
ok "a user's .part file is untouched" '[ "$(cat own.png.part)" = part ]'
mkdir folder.png
out=$(run new "$SRC" "$D" folder png "$(st)" 1)
ok "a folder with the name is skipped" '[ -d folder.png ] && [ "$out" = 2 ]'
if [ "$links" = 1 ]; then
  ln -s "$D/target.txt" link.png
  out=$(run new "$SRC" "$D" link png "$(st)" 1)
  ok "a dangling symlink is kept and nothing is written through it" '[ -L link.png ] && [ ! -e target.txt ] && [ "$out" = 2 ]'
  s1=$(st)
  ln -s "$D/victim.txt" "$s1"
  run new "$SRC" "$D" sx png "$s1" 1
  rc=$?
  ok "a symlink at the staging name: refused, nothing written" '[ "$rc" = 3 ] && [ ! -e victim.txt ] && [ -L "$s1" ]'
  rm -f -- "$s1"
fi
s2=$(st)
echo keep > "$s2"
run new "$SRC" "$D" st png "$s2" 1
rc=$?
ok "a file at the staging name: refused, kept" '[ "$rc" = 3 ] && [ "$(cat "$s2")" = keep ]'
rm -f -- "$s2"
echo old > rep.png
out=$(run replace "$SRC" "$D" rep png "$(st)" 1)
ok "replace" '[ "$out" = 1 ] && cmp -s "$SRC" rep.png'
mkdir repdir.png
run replace "$SRC" "$D" repdir png "$(st)" 1 2>/dev/null
rc=$?
ok "replace never replaces a folder" '[ "$rc" = 1 ] && [ -d repdir.png ]'
out=$(run new "$SRC" "$D" crop png "$(st)" 2)
ok "starts at the given counter" '[ "$out" = 2 ] && [ -e crop-2.png ] && [ ! -e crop.png ]'
out=$(run new "$SRC" "$D" noext "" "$(st)" 1)
ok "a name without extension" '[ "$out" = 1 ] && [ -e noext ]'
out=$(run new "$SRC" "$D" "-dash name" png "$(st)" 1)
ok "a name with a leading dash and a space" '[ "$out" = 1 ] && [ -e "-dash name.png" ]'
run new "$aux/missing" "$D" gone png "$(st)" 1 2>/dev/null
rc=$?
ok "a missing source fails and publishes nothing" '[ "$rc" = 1 ] && [ ! -e gone.png ]'

# The review's case: the name appears while the copy runs.
F="$aux/fifo"
mkfifo "$F"
sh "$save" new "$F" "$D" race png "$(st)" 1 > "$aux/race.out" &
pid=$!
sleep 0.3
echo theirs > race.png
cat "$SRC" > "$F"
wait "$pid"
ok "a file made during the copy is kept, the save goes to -2" '[ "$(cat race.png)" = theirs ] && [ "$(cat "$aux/race.out")" = 2 ] && cmp -s "$SRC" race-2.png'

# Stopped mid-copy the way Noctalia stops a command: TERM to its process group.
rm -f "$F"
mkfifo "$F"
setsid sh "$save" new "$F" "$D" killed png "$D/.wallpaper-station-kill.tmp" 1 &
pid=$!
sleep 0.3
kill -TERM -"$pid" 2>/dev/null
timeout 1 sh -c "exec 3>'$F'" 2>/dev/null
sleep 0.3
ok "stopped mid-copy: nothing saved, staging removed" '[ ! -e killed.png ] && [ ! -e .wallpaper-station-kill.tmp ]'

left=$(find . -maxdepth 1 -name '.wallpaper-station-*' | wc -l)
ok "no staging file left behind" '[ "$left" -eq 0 ]'

printf '%s: %d passed, %d failed (symlinks: %d)\n' "$D" "$pass" "$fail" "$links"
[ "$fail" -eq 0 ]
