#!/usr/bin/env bash
# Copies TinyASR's source at one commit into vendor/, or checks the copy there.
#
#   native/tinyasr/vendor.sh <full commit SHA>   replace vendor/ with that commit
#   native/tinyasr/vendor.sh --check             compare vendor/ with its commit
#
# Needs the network. Fetches that one commit, without its model files.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
note="$here/vendor/README.vendored.md"
repo=https://github.com/dkaraush/tinyasr.git
paths=(src include Cargo.toml LICENSE)

recorded="$(grep -oE '[0-9a-f]{40}' "$note" | head -1)"
case "${1:-}" in
    --check) commit="$recorded" ;;
    *) commit="${1:?a full commit SHA, or --check}" ;;
esac
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || { echo "not a full commit SHA: $commit" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git init --quiet "$work/clone"
git -C "$work/clone" remote add origin "$repo"
git -C "$work/clone" fetch --quiet --depth 1 --filter=blob:none origin "$commit"
git -C "$work/clone" checkout --quiet "$commit" -- "${paths[@]}"
mkdir "$work/vendor"
(cd "$work/clone" && cp -R "${paths[@]}" "$work/vendor/")

if [ "${1:-}" = --check ]; then
    cp "$note" "$work/vendor/"
    diff -r "$work/vendor" "$here/vendor"
    echo "vendor/ matches $commit"
    exit 0
fi

sed "s/$recorded/$commit/" "$note" > "$work/vendor/README.vendored.md"
rm -rf "$here/vendor"
mv "$work/vendor" "$here/vendor"
echo "vendor/ is now $commit"
