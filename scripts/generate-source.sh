#!/usr/bin/env bash
# Regenerate src/applesmc.c from the pinned base plus the t2linux series.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
base="$repo/upstream/linux/applesmc.c"
patches="$repo/upstream/patches"
out="$repo/src/applesmc.c"

# shellcheck source=../upstream/pinned.env
source "$repo/upstream/pinned.env"

(cd "$repo/upstream" && sha256sum --quiet --check SHA256SUMS) || {
    echo "upstream/ does not match SHA256SUMS; refusing to generate" >&2
    exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$base" "$work/applesmc.c"

shopt -s nullglob
series=("$patches/${T2_SERIES}"[0-9]-*.patch)
[ ${#series[@]} -gt 0 ] || { echo "no patches in $patches" >&2; exit 1; }

for p in "${series[@]}"; do
    # Patches are against a kernel tree; strip drivers/hwmon/ to land on the
    # single file. Zero fuzz: a shifted hunk means the base moved.
    if ! patch -p1 --strip=3 --directory="$work" --forward --fuzz=0 --silent \
         --no-backup-if-mismatch < "$p"; then
        echo "failed to apply $(basename "$p") to $LINUX_TAG" >&2
        exit 1
    fi
    echo "applied $(basename "$p")"
done

# Local patches, applied after the t2linux series. docs/UPSTREAM.md records why
# each one exists.
for p in "$repo"/patches/*.patch; do
    if ! patch -p1 --strip=3 --directory="$work" --forward --fuzz=0 --silent \
         --no-backup-if-mismatch < "$p"; then
        echo "failed to apply local patch $(basename "$p")" >&2
        exit 1
    fi
    echo "applied local $(basename "$p")"
done

mkdir -p "$repo/src"
if [ -f "$out" ] && cmp -s "$work/applesmc.c" "$out"; then
    echo "src/applesmc.c unchanged"
else
    cp "$work/applesmc.c" "$out"
    echo "wrote src/applesmc.c"
fi
