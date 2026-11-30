#!/usr/bin/env bash
# Sourced by tests/media.sh: converter, per-monitor GIF scaling and crop pipelines.
# shellcheck disable=SC2154

estimate() { python3 -c "print(int($1 * $2 * $3 * 0.09))"; }
within30() { python3 -c "import sys; a, e = $1, $2; sys.exit(0 if abs(a - e) <= 0.3 * e else 1)"; }

# Video -> GIF at two sizes, with and without loop smoothing.
for spec in "1280:720:15:4:0" "640:360:10:3:1"; do
  IFS=: read -r w h fps len smooth <<< "$spec"
  out="$work/conv-${w}x${h}.gif"
  argv convert "$work/clip.mp4" "$out" 1 "$len" "$fps" "$w" "$h" "$work/conv.progress" sierra2_4a "$smooth"
  if "${ARGV[@]}" 2> "$work/err.txt"; then
    d="$(dims "$out")"
    n="$(frames "$out")"
    size="$(stat -c %s "$out")"
    want_frames=$((fps * len))
    [ "$d" = "$w,$h" ] && ok "convert $w x $h dims" || bad "convert dims $d"
    [ "$n" -ge $((want_frames - 1)) ] && [ "$n" -le $((want_frames + 1)) ] && ok "convert frames $n" || bad "convert frames $n want $want_frames"
    est="$(estimate "$w" "$h" "$n")"
    within30 "$size" "$est" && ok "size $size within 30% of estimate $est" || bad "size $size vs estimate $est"
    grep -q "progress=end" "$work/conv.progress" && ok "progress file ends" || bad "progress file"
  else
    bad "convert $spec: $(tail -3 "$work/err.txt")"
  fi
done

# Per-monitor copy of a GIF keeps frame count and timing, at exact pixel size.
src_frames="$(frames "$work/anim.gif")"
src_dur="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$work/anim.gif")"
argv gifscale "$work/anim.gif" "$work/scaled.gif" 2560 1440
if "${ARGV[@]}" 2> "$work/err.txt"; then
  [ "$(dims "$work/scaled.gif")" = "2560,1440" ] && ok "gif scale dims" || bad "gif scale dims $(dims "$work/scaled.gif")"
  [ "$(frames "$work/scaled.gif")" = "$src_frames" ] && ok "gif scale frames $src_frames" || bad "gif scale frames"
  dur="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$work/scaled.gif")"
  python3 -c "import sys; sys.exit(0 if abs($dur - $src_dur) < 0.15 else 1)" && ok "gif timing kept ($dur s)" || bad "gif timing $dur vs $src_dur"
else
  bad "gif scale: $(tail -3 "$work/err.txt")"
fi

# Crop to a monitor from a portrait source.
argv crop "$work/portrait -name.jpg" "$work/crop.png" 0 420 1080 608 2560 1440
if "${ARGV[@]}" 2> "$work/err.txt"; then
  [ "$(dims "$work/crop.png")" = "2560,1440" ] && ok "crop dims" || bad "crop dims $(dims "$work/crop.png")"
else
  bad "crop: $(tail -3 "$work/err.txt")"
fi

# Probe output parses.
argv probe "$work/clip.mp4"
probe="$("${ARGV[@]}")"
echo "$probe" | grep -q '"r_frame_rate": "30/1"' && ok "probe frame rate" || bad "probe: $probe"

# The pid wrapper records the child's pid and passes arguments untouched.
sh -c 'echo "$$" > "$1"; shift; exec "$@"' sh "$work/x.pid" printf '%s|' "a b" '$HOME' "-x" > "$work/pidout.txt"
[ "$(cat "$work/pidout.txt")" = 'a b|$HOME|-x|' ] && [ -s "$work/x.pid" ] && ok "pid wrapper" || bad "pid wrapper $(cat "$work/pidout.txt")"

# crop_stream.py speaks the pixel-stream protocol and follows state updates.
mkdir -p "$work/crop"
chmod 700 "$work/crop"
if python3 -I "$root/tests/crop_stream_test.py" "$root/wallpaper-station/scripts/crop_stream.py" "$work/still.png" "$work/crop" > "$work/crop.out" 2>&1; then
  ok "crop_stream protocol and redraw"
else
  bad "crop_stream: $(tail -5 "$work/crop.out")"
fi
