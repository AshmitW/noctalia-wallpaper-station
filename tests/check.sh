#!/usr/bin/env bash
# Static checks run before every commit. Optional tools are skipped when absent.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
plugin="$root/wallpaper-station"
status=0

step() { printf '== %s\n' "$1"; }
fail() { printf 'FAILED: %s\n' "$1"; status=1; }

step "syntax (luac -p, Luau/Lua common subset)"
while IFS= read -r -d '' f; do
  luac -p "$f" 2>&1 || fail "$f"
done < <(find "$plugin" "$root/tests" -name '*.luau' -print0)

step "versions (plugin.toml and catalog.toml)"
pv=$(grep -m1 '^version' "$plugin/plugin.toml" | sed -E 's/.*"(.*)".*/\1/')
cv=$(grep -m1 '^version' "$root/catalog.toml" | sed -E 's/.*"(.*)".*/\1/')
[ "$pv" = "$cv" ] || fail "version: plugin.toml $pv, catalog.toml $cv"

step "luau-analyze"
if [ -x "$root/tools/luau-lsp" ]; then
  # Nonstrict inference noise is filtered: fields attached after a table literal,
  # tonumber() on digit-only captures, and literal-typed state reassigned later.
  # A missing key on a host table (noctalia, ui, ...) still fails.
  out=$("$root/tools/luau-lsp" analyze --definitions="$root/noctalia.d.luau" $(find "$plugin" -name '*.luau') 2>&1 \
    | grep -v '^\[INFO\]' \
    | grep -v -E "Key '[^']+' not found in table '(core|\{)" \
    | grep -v "Expected this to be 'number', but got 'number?'" \
    | grep -v -E 'Type "[a-z_]+" cannot be compared with "[a-z_]+"')
  if [ -n "$out" ]; then
    echo "$out"
    fail "luau-analyze"
  fi
elif [ -x "$root/tools/luau-analyze" ]; then
  # Plain luau-analyze cannot load noctalia.d.luau, so host globals and the narrowing
  # false positive after type(x) == "string" checks are filtered out.
  out=$("$root/tools/luau-analyze" --formatter=plain $(find "$plugin" -name '*.luau') 2>&1 \
    | grep -v -E "Unknown global '(noctalia|ui|layer|panel|barWidget|shortcut|desktopWidget)'" \
    | grep -v "is being given a T & string" \
    | grep -v "Type inference failed to complete")
  if [ -n "$out" ]; then
    echo "$out"
    fail "luau-analyze"
  fi
else
  echo "skipped: tools/luau-analyze not present"
fi

step "python"
for f in "$plugin"/scripts/*.py; do
  [ -e "$f" ] || continue
  python3 -m py_compile "$f" || fail "$f"
done
python3 -I "$root/tests/crop_socket_test.py" "$plugin/scripts/crop_stream.py" >/dev/null || fail "crop socket"
out=$(bash "$root/tests/save_test.sh" 2>&1) || { printf '%s\n' "$out"; fail "save into user folders"; }
find "$plugin" -name '__pycache__' -type d -prune -exec rm -rf {} +

step "shell"
for f in "$plugin"/scripts/*.sh "$root"/scripts/*.sh "$root"/tests/*.sh; do
  [ -e "$f" ] || continue
  bash -n "$f" || fail "$f"
  if command -v shellcheck >/dev/null 2>&1; then shellcheck "$f" || fail "shellcheck $f"; fi
done

step "noctalia plugins lint"
noctalia plugins lint "$plugin" || fail "lint"

step "unit tests"
lua "$root/tests/run.luau" || fail "tests"

if [ "${1:-}" = "--validator" ]; then
  step "store policy validator (community)"
  validator="$root/tools/official-plugins/.github/actions/validate-plugins/validate-plugins.py"
  py="$root/tools/validator-venv/bin/python"
  if [ -f "$validator" ] && [ -x "$py" ]; then
    # The validator walks every plugin.toml under the root, so give it only tracked files.
    export_dir="$(mktemp -d)"
    git -C "$root" ls-files -z --cached --others --exclude-standard | (cd "$root" && xargs -0 cp --parents -t "$export_dir")
    "$py" "$validator" --profile community --root "$export_dir" || fail "validator"
    rm -rf "$export_dir"
  else
    echo "skipped: validator not set up under tools/"
  fi
fi

exit $status
