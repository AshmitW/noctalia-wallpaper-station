#!/usr/bin/env bash
# Builds a branch on your fork of noctalia-dev/community-plugins that adds or updates
# wallpaper-station/ exactly as it is at a release tag. It never opens a pull request.
#
# Usage: scripts/store-branch.sh <tag> [--onto <branch>] [--push]
#   <tag>             a release tag in this repo, for example v0.26.1
#   --onto <branch>   update a branch that already has an open pull request: the new
#                     version goes on top of it as one commit, so the push is a normal one
#   --push            push the branch to your fork (without it the branch stays local)
#
# The fork clone lives in tools/store-fork (gitignored); set STORE_CLONE to use another path.
set -euo pipefail

UPSTREAM="noctalia-dev/community-plugins"
PLUGIN="wallpaper-station"

tag="${1:-}"
push=0
onto=""
shift || true
while [ $# -gt 0 ]; do
  case "$1" in
    --push) push=1 ;;
    --onto)
      if [ $# -lt 2 ] || [ "${2#--}" != "$2" ]; then
        echo "--onto needs a branch name" >&2
        exit 2
      fi
      onto="$2"
      shift
      ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
if [ -z "$tag" ] || [ "${tag#--}" != "$tag" ]; then
  echo "usage: $0 <tag> [--onto <branch>] [--push]" >&2
  exit 2
fi

root="$(cd "$(dirname "$0")/.." && pwd)"
clone="${STORE_CLONE:-$root/tools/store-fork}"

git -C "$root" rev-parse -q --verify "refs/tags/$tag" >/dev/null || {
  echo "no tag $tag in $root" >&2
  exit 1
}
# No pipes into grep -q, grep -m1 or sed q: they end the writer early, and with pipefail
# that reads as a failure (the script stopped silently here before).
manifest=$(git -C "$root" show "$tag:$PLUGIN/plugin.toml")
version=$(sed -n -E '/^version *=/{s/^version *= *"(.*)".*/\1/p;q;}' <<<"$manifest")
if [ "v$version" != "$tag" ]; then
  echo "tag $tag does not match plugin.toml version $version" >&2
  exit 1
fi

user=$(gh api user --jq .login)
fork="$user/community-plugins"
if ! gh repo view "$fork" >/dev/null 2>&1; then
  gh repo fork "$UPSTREAM" --clone=false --default-branch-only
fi
if [ ! -d "$clone/.git" ]; then
  gh repo clone "$fork" "$clone" -- --filter=blob:none
fi
git -C "$clone" remote get-url upstream >/dev/null 2>&1 \
  || git -C "$clone" remote add upstream "https://github.com/$UPSTREAM.git"
git -C "$clone" fetch -q upstream main

upstream_dirs=$(git -C "$clone" ls-tree -d --name-only upstream/main)
if grep -qx "$PLUGIN" <<<"$upstream_dirs"; then
  kind="update"
  message="feat($PLUGIN): update to $version"
else
  kind="new"
  message="feat($PLUGIN): add Wallpaper Station $version"
fi

if [ -n "$onto" ]; then
  # An open pull request: add this version on top of its branch.
  branch="$onto"
  git -C "$clone" fetch -q origin "$branch"
  git -C "$clone" checkout -q -B "$branch" "origin/$branch"
  kind="update of the open pull request"
  message="feat($PLUGIN): update to $version"
else
  branch="$PLUGIN-$version"
  git -C "$clone" checkout -q -B "$branch" upstream/main
fi
rm -rf "${clone:?}/$PLUGIN"
git -C "$root" archive "$tag" "$PLUGIN" | tar -x -C "$clone"
git -C "$clone" add -A "$PLUGIN"

# The pull request must touch only the plugin folder, and never catalog.toml.
changed=$(git -C "$clone" diff --cached --name-only)
if [ -z "$changed" ]; then
  echo "nothing changed: upstream already has $PLUGIN $version" >&2
  exit 1
fi
outside=$(grep -v "^$PLUGIN/" <<<"$changed" || true)
if [ -n "$outside" ]; then
  echo "refusing: files outside $PLUGIN/ would change:" >&2
  echo "$outside" >&2
  exit 1
fi

git -C "$clone" commit -q -m "$message"
echo "branch $branch ($kind plugin) in $clone:"
git -C "$clone" show --stat --oneline HEAD | tail -n 3

validator="$root/tools/official-plugins/.github/actions/validate-plugins/validate-plugins.py"
venv_python="$root/tools/validator-venv/bin/python"
if [ -f "$validator" ] && [ -x "$venv_python" ]; then
  # The validator walks every plugin under its root, so check this plugin on its own.
  check_dir=$(mktemp -d)
  cp -r "$clone/$PLUGIN" "$check_dir/"
  "$venv_python" "$validator" --profile community --root "$check_dir" || {
    rm -rf "$check_dir"
    echo "validator failed; branch not pushed" >&2
    exit 1
  }
  rm -rf "$check_dir"
fi

if [ "$push" = 1 ]; then
  git -C "$clone" push -q -u origin "$branch"
  echo "pushed $branch to $fork"
else
  echo "not pushed; run again with --push"
fi
