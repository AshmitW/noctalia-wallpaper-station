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

# Header sizes (scripts/sizes.py) against ffprobe, plus a JPEG turned a quarter turn by EXIF.
sizes_dir="$work/sizes"
mkdir -p "$sizes_dir"
: > "$sizes_dir/list"
for spec in png:1080x1920 jpg:2560x1440 webp:640x360 gif:320x240 bmp:300x500; do
  ext=${spec%%:*}
  dim=${spec#*:}
  f="$sizes_dir/s.$ext"
  ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=$dim" -frames:v 1 "$f" && printf '%s\n' "$f" >> "$sizes_dir/list"
done
ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=1600x900" -frames:v 1 "$sizes_dir/rot.jpg"
# An APP1 Exif block with Orientation 6 (rotate 90), right after the JPEG's SOI marker.
python3 -I - "$sizes_dir/rot.jpg" <<'PY'
import struct, sys
path = sys.argv[1]
data = open(path, "rb").read()
tiff = b"II*\x00" + struct.pack("<I", 8) + struct.pack("<H", 1) + struct.pack("<HHIHH", 0x0112, 3, 1, 6, 0) + struct.pack("<I", 0)
body = b"Exif\x00\x00" + tiff
open(path, "wb").write(data[:2] + b"\xff\xe1" + struct.pack(">H", len(body) + 2) + body + data[2:])
PY
printf '%s\n' "$sizes_dir/rot.jpg" >> "$sizes_dir/list"
printf '%s\n' "$sizes_dir/missing.png" >> "$sizes_dir/list"
python3 -I "$root/wallpaper-station/scripts/sizes.py" "$sizes_dir/list" > "$sizes_dir/out"
while IFS=$'\t' read -r w h f; do
  case "$f" in
    *missing.png) [ "$w" = "-" ] && ok "sizes: missing file is -" || bad "sizes: missing file got $w" ;;
    *rot.jpg) [ "${w}x${h}" = "900x1600" ] && ok "sizes: EXIF quarter turn" || bad "sizes: EXIF rotation got ${w}x${h}" ;;
    *)
      want=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0:s=x "$f")
      [ "${w}x${h}" = "$want" ] && ok "sizes ${f##*.} $want" || bad "sizes ${f##*.} got ${w}x${h} want $want"
      ;;
  esac
done < "$sizes_dir/out"

# Average colors (scripts/colors.sh): solid pictures come back as their own color, a JPEG
# read at an eighth of its size included.
colors_dir="$work/colors"
mkdir -p "$colors_dir"
: > "$colors_dir/list"
for spec in jpg:0xc03020 png:0x2080e0 webp:0x40a060; do
  ext=${spec%%:*}
  col=${spec#*:}
  ffmpeg -loglevel error -y -f lavfi -i "color=c=$col:s=1920x1080" -frames:v 1 "$colors_dir/c.$ext" && printf '%s\n' "$colors_dir/c.$ext" >> "$colors_dir/list"
done
printf '%s\n' "$colors_dir/missing.jpg" >> "$colors_dir/list"
sh "$root/wallpaper-station/scripts/colors.sh" "$colors_dir/list" > "$colors_dir/out"
near() {
  python3 -I -c 'import sys
a, b = sys.argv[1].lstrip("#"), sys.argv[2].lstrip("#").replace("0x", "")
sys.exit(0 if all(abs(int(a[i:i+2], 16) - int(b[i:i+2], 16)) <= 12 for i in (0, 2, 4)) else 1)' "$1" "$2"
}
while IFS=$'\t' read -r c f; do
  case "$f" in
    *missing.jpg) [ "$c" = "-" ] && ok "colors: missing file is -" || bad "colors: missing file got $c" ;;
    *.jpg) near "$c" 0xc03020 && ok "colors jpg $c" || bad "colors jpg got $c want #c03020" ;;
    *.png) near "$c" 0x2080e0 && ok "colors png $c" || bad "colors png got $c want #2080e0" ;;
    *.webp) near "$c" 0x40a060 && ok "colors webp $c" || bad "colors webp got $c want #40a060" ;;
  esac
done < "$colors_dir/out"
[ "$(wc -l < "$colors_dir/out")" -eq 4 ] && ok "colors: one line per file" || bad "colors: $(wc -l < "$colors_dir/out") lines for 4 files"

if [ -f "$root/wallpaper-station/lib/convert.luau" ]; then
  # shellcheck source=/dev/null
  source "$root/tests/media_convert.sh"
fi

printf '%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
