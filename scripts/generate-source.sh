#!/usr/bin/env bash
# Regenerate both generated source sets from the pinned inputs:
#   src/applesmc.c  - Linux applesmc.c plus the t2linux applesmc series
#   src-macsmc/     - Linux 7.3 macsmc files plus the t2linux macsmc series
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# shellcheck source=../upstream/pinned.env
source "$repo/upstream/pinned.env"

(cd "$repo/upstream" && sha256sum --quiet --check SHA256SUMS) || {
    echo "upstream/ does not match SHA256SUMS; refusing to generate" >&2
    exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
shopt -s nullglob

# Copy $1 to $2 unless the two are identical; report which.
install_generated() {
    local from="$1" to="$2"
    mkdir -p "$(dirname "$to")"
    if [ -f "$to" ] && cmp -s "$from" "$to"; then
        echo "${to#"$repo"/} unchanged"
    else
        cp "$from" "$to"
        echo "wrote ${to#"$repo"/}"
    fi
}

# --- applesmc, kernels before 7.3 ---------------------------------------------

cp "$repo/upstream/linux/applesmc.c" "$work/applesmc.c"

series=("$repo/upstream/patches/${T2_SERIES}"[0-9]-*.patch)
[ ${#series[@]} -gt 0 ] || { echo "no patches in upstream/patches" >&2; exit 1; }

# Patches are against a kernel tree; strip drivers/hwmon/ to land on the single
# file. Zero fuzz: a shifted hunk means the base moved. Local patches from
# patches/ follow the series; docs/UPSTREAM.md records why each one exists.
for p in "${series[@]}" "$repo"/patches/*.patch; do
    if ! patch -p1 --strip=3 --directory="$work" --forward --fuzz=0 --silent \
         --no-backup-if-mismatch < "$p"; then
        echo "failed to apply ${p#"$repo"/} to $LINUX_TAG" >&2
        exit 1
    fi
    echo "applied ${p#"$repo"/}"
done

install_generated "$work/applesmc.c" "$repo/src/applesmc.c"

# --- macsmc, Linux 7.3 and later ----------------------------------------------

tree="$work/macsmc"
mkdir -p "$tree"
cp -r "$repo/upstream/macsmc/linux/." "$tree/"

include=()
for f in $MACSMC_FILES; do include+=(--include="$f"); done

series=("$repo"/upstream/macsmc/patches/[0-9][0-9][0-9][0-9]-*.patch)
[ ${#series[@]} -gt 0 ] || { echo "no patches in upstream/macsmc/patches" >&2; exit 1; }

# git apply takes no fuzz and applies only the hunks for MACSMC_FILES. $work is
# outside any repository, so paths resolve against the tree.
for p in "${series[@]}" "$repo"/patches-macsmc/*.patch; do
    if ! (cd "$tree" && git apply "${include[@]}" "$p"); then
        echo "failed to apply ${p#"$repo"/} to $MACSMC_LINUX_TAG" >&2
        exit 1
    fi
    echo "applied ${p#"$repo"/}"
done

out="$repo/src-macsmc"
for f in $MACSMC_FILES; do
    case "$f" in
        include/*) dest="$out/$f" ;;
        *)         dest="$out/$(basename "$f")" ;;
    esac
    [ -f "$tree/$f" ] || { echo "$f missing after patching" >&2; exit 1; }
    install_generated "$tree/$f" "$dest"
done
