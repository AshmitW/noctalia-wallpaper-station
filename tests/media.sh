#!/usr/bin/env bash
# Media tests: generates clips with ffmpeg in a temp dir and runs the exact argv the plugin
# builds (via tests/argv.luau), then checks dimensions, frame counts, sizes and estimates.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
pass=0
fail=0

ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; }

argv() { mapfile -t ARGV < <(lua "$root/tests/argv.luau" "$@"); }
dims() { ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$1"; }
frames() { ffprobe -v error -count_frames -select_streams v:0 -show_entries stream=nb_read_frames -of csv=p=0 "$1"; }

ffmpeg -v error -f lavfi -i testsrc2=s=3840x2160 -frames:v 1 "$work/still.png"
ffmpeg -v error -f lavfi -i testsrc2=s=1080x1920 -frames:v 1 "$work/portrait -name.jpg"
ffmpeg -v error -f lavfi -i "testsrc2=s=640x360:r=10" -t 1 "$work/anim.gif"
ffmpeg -v error -f lavfi -i "testsrc2=s=1280x720:r=30" -t 8 -pix_fmt yuv420p "$work/clip.mp4"
# Busy footage (moving noise) compresses far worse than the test pattern.
ffmpeg -v error -f lavfi -i "testsrc2=s=1280x720:r=30" -vf "noise=alls=30:allf=t" -t 4 -pix_fmt yuv420p "$work/busy.mp4"

# Thumbnails, dimensions and dominant color in one pass.
for src in "still.png" "portrait -name.jpg" "anim.gif"; do
  argv thumb "$work/$src" "$work/$src.webp.part" 400
  if "${ARGV[@]}" 2> "$work/err.txt"; then
    d="$(dims "$work/$src.webp.part")"
    info="$(lua -e '
      local stderr = io.read("a")
      local w, h = string.match(stderr, "Stream #0:%d+[^\n]-: Video: [^\n]-, (%d+)x(%d+)")
      local g = string.match(stderr, "mean:%[(%d+) (%d+) (%d+)%]")
      print((w or "?") .. "x" .. (h or "?") .. " " .. (g and "color" or "nocolor"))' < "$work/err.txt")"
    case "$src" in
      still.png) want_thumb="400,225"; want_info="3840x2160 color" ;;
      "portrait -name.jpg") want_thumb="225,400"; want_info="1080x1920 color" ;;
      anim.gif) want_thumb="400,225"; want_info="640x360 color" ;;
    esac
    [ "$d" = "$want_thumb" ] && ok "thumb $src $d" || bad "thumb $src got $d want $want_thumb"
    [ "$info" = "$want_info" ] && ok "info $src $info" || bad "info $src got $info want $want_info"
  else
    bad "thumb $src: $(tail -3 "$work/err.txt")"
  fi
done

if [ -f "$root/wallpaper-station/lib/convert.luau" ]; then
  # shellcheck source=/dev/null
  source "$root/tests/media_convert.sh"
fi

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
