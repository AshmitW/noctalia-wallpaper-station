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
run() { sh "$save" "$@"; }

SRC="$aux/src.png"
head -c 300000 /dev/urandom > "$SRC"
links=1
ln -s x "$D/.probe" 2>/dev/null && rm -f "$D/.probe" || links=0
cd "$D" || exit 1

out=$(run new "$SRC" "$D" pic png 1)
ok "free name" '[ "$out" = 1 ] && cmp -s "$SRC" pic.png'
out=$(run new "$SRC" "$D" pic png 1)
ok "taken name goes to -2, the file there is unchanged" '[ "$out" = 2 ] && cmp -s "$SRC" pic-2.png'
echo mine > own.png
out=$(run new "$SRC" "$D" own png 1)
ok "a user's file is never replaced" '[ "$(cat own.png)" = mine ] && [ "$out" = 2 ]'
echo part > own.png.part
ok "a user's .part file is untouched" '[ "$(cat own.png.part)" = part ]'
mkdir folder.png
out=$(run new "$SRC" "$D" folder png 1)
ok "a folder with the name is skipped" '[ -d folder.png ] && [ "$out" = 2 ]'
if [ "$links" = 1 ]; then
  ln -s "$D/target.txt" link.png
  out=$(run new "$SRC" "$D" link png 1)
  ok "a dangling symlink is kept and nothing is written through it" '[ -L link.png ] && [ ! -e target.txt ] && [ "$out" = 2 ]'
  # Links and files already sitting at staging-like names are never used or changed.
  ln -s /dev/null .wallpaper-station-null.tmp
  ln -s "$D/victim.txt" .wallpaper-station-dangling.tmp
  echo keep > .wallpaper-station-file.tmp
  out=$(run new "$SRC" "$D" sx png 1)
  ok "staging-like names that exist are left alone and the save lands" '[ "$out" = 1 ] && cmp -s "$SRC" sx.png && [ ! -L sx.png ] && [ "$(readlink .wallpaper-station-null.tmp)" = /dev/null ] && [ ! -e victim.txt ] && [ "$(cat .wallpaper-station-file.tmp)" = keep ]'
  rm -f .wallpaper-station-null.tmp .wallpaper-station-dangling.tmp .wallpaper-station-file.tmp
fi
out=$(umask 022; run new "$SRC" "$D" mode022 png 1)
ok "saved files get the usual mode (0644 with umask 022)" '[ "$(stat -c %a mode022.png)" = 644 ] || [ "$links" = 0 ]'
out=$(umask 077; run new "$SRC" "$D" mode077 png 1)
ok "and follow a stricter umask (0600 with 077)" '[ "$(stat -c %a mode077.png)" = 600 ] || [ "$links" = 0 ]'
out=$(run replace "$SRC" "$D" mode022 png 1)
ok "replace keeps the usual mode" '[ "$(stat -c %a mode022.png)" = 644 ] || [ "$links" = 0 ]'
echo old > rep.png
out=$(run replace "$SRC" "$D" rep png 1)
ok "replace" '[ "$out" = 1 ] && cmp -s "$SRC" rep.png'
mkdir repdir.png
run replace "$SRC" "$D" repdir png 1 2>/dev/null
rc=$?
ok "replace never replaces a folder" '[ "$rc" = 1 ] && [ -d repdir.png ]'
out=$(run new "$SRC" "$D" crop png 2)
ok "starts at the given counter" '[ "$out" = 2 ] && [ -e crop-2.png ] && [ ! -e crop.png ]'
out=$(run new "$SRC" "$D" noext "" 1)
ok "a name without extension" '[ "$out" = 1 ] && [ -e noext ]'
out=$(run new "$SRC" "$D" "-dash name" png 1)
ok "a name with a leading dash and a space" '[ "$out" = 1 ] && [ -e "-dash name.png" ]'
run new "$aux/missing" "$D" gone png 1 2>/dev/null
rc=$?
ok "a missing source fails and publishes nothing" '[ "$rc" = 1 ] && [ ! -e gone.png ]'

# The review's case: the name appears while the copy runs.
F="$aux/fifo"
mkfifo "$F"
sh "$save" new "$F" "$D" race png 1 > "$aux/race.out" &
pid=$!
sleep 0.3
echo theirs > race.png
cat "$SRC" > "$F"
wait "$pid"
ok "a file made during the copy is kept, the save goes to -2" '[ "$(cat race.png)" = theirs ] && [ "$(cat "$aux/race.out")" = 2 ] && cmp -s "$SRC" race-2.png'

# Stopped mid-copy the way Noctalia stops a command: TERM to its process group.
rm -f "$F"
mkfifo "$F"
setsid sh "$save" new "$F" "$D" killed png 1 &
pid=$!
sleep 0.3
kill -TERM -"$pid" 2>/dev/null
timeout 1 sh -c "exec 3>'$F'" 2>/dev/null
sleep 0.3
left=$(find . -maxdepth 1 -name '.wallpaper-station-*' | wc -l)
ok "stopped mid-copy: nothing saved, staging removed" '[ ! -e killed.png ] && [ "$left" -eq 0 ]'

left=$(find . -maxdepth 1 -name '.wallpaper-station-*' | wc -l)
ok "no staging file left behind" '[ "$left" -eq 0 ]'

printf '%s: %d passed, %d failed (symlinks: %d)\n' "$D" "$pass" "$fail" "$links"
[ "$fail" -eq 0 ]
