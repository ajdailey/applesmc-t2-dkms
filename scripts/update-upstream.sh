#!/usr/bin/env bash
# Refresh upstream/ from the revisions in upstream/pinned.env, then regenerate
# src/ and src-macsmc/. Review the result with git diff before committing.
# Usage: update-upstream.sh [t2linux-commit]
#   The commit moves the macsmc set. The applesmc set stays at T2_COMMIT, the
#   last t2linux commit that carries its series.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$REPO/upstream/pinned.env"

require_cmd curl git sha256sum

macsmc_commit=${1:-$MACSMC_T2_COMMIT}
up="$REPO/upstream"

# Fetch a Linux source file at a tag to a destination path.
fetch_linux() {
    local tag="$1" path="$2" dest="$3"
    mkdir -p "$(dirname "$dest")"
    curl -fsS -o "$dest" "$LINUX_URL/$path?h=$tag"
    case "$(head -1 "$dest")" in
        *SPDX*) ;;
        *) die "fetched $path at $tag is not kernel source" ;;
    esac
}

# Check out t2linux at a commit into $work/t2; echo the resolved hash.
checkout_t2() {
    git -C "$work/t2" checkout -q "$1"
    git -C "$work/t2" rev-parse HEAD
}

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
git clone -q "$T2_REPO" "$work/t2"

step 1/4 "applesmc: $LINUX_PATH at $LINUX_TAG, series at $T2_COMMIT"
fetch_linux "$LINUX_TAG" "$LINUX_PATH" "$up/linux/applesmc.c"
checkout_t2 "$T2_COMMIT" >/dev/null
rm -f "$up"/patches/*.patch
cp "$work"/t2/"$T2_SERIES"[0-9]-*.patch "$up/patches/"
info "series: $(ls "$up"/patches | wc -l) patches"

step 2/4 "macsmc: base files at $MACSMC_LINUX_TAG, series at $macsmc_commit"
for p in $MACSMC_LINUX_PATHS; do
    fetch_linux "$MACSMC_LINUX_TAG" "$p" "$up/macsmc/linux/$p"
done
got=$(checkout_t2 "$macsmc_commit")
rm -f "$up"/macsmc/patches/*.patch
# Keep only the patches that touch a file this package builds.
for p in "$work"/t2/[0-9][0-9][0-9][0-9]-*.patch; do
    for f in $MACSMC_FILES; do
        if grep -qF "diff --git a/$f " "$p"; then
            cp "$p" "$up/macsmc/patches/"
            break
        fi
    done
done
info "series: $(ls "$up"/macsmc/patches | wc -l) patches"

kver=$(sed -n 's/^KVER=//p' "$work/t2/version")
[ "v$kver" = "$MACSMC_LINUX_TAG" ] || warn "t2linux targets $kver but pinned.env says $MACSMC_LINUX_TAG; update MACSMC_LINUX_TAG and re-run"

step 3/4 "recording pins and checksums"
sed -i "s/^MACSMC_T2_COMMIT=.*/MACSMC_T2_COMMIT=$got/" "$up/pinned.env"
bases=()
for p in $MACSMC_LINUX_PATHS; do bases+=("macsmc/linux/$p"); done
(cd "$up" && sha256sum linux/applesmc.c patches/*.patch "${bases[@]}" \
    macsmc/patches/*.patch > SHA256SUMS)

step 4/4 "regenerating src/ and src-macsmc/"
"$REPO/scripts/generate-source.sh"

success "upstream refreshed; macsmc series at $got"
info "review with: git diff; then run scripts/container-build.sh for each kernel line"
