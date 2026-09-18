#!/usr/bin/env bash
# Refresh upstream/ from the revisions in upstream/pinned.env, then regenerate
# src/applesmc.c. Review the result with git diff before committing.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
source "$REPO/upstream/pinned.env"

require_cmd curl git sha256sum

t2_commit=${1:-$T2_COMMIT}

step 1/3 "fetching $LINUX_PATH at $LINUX_TAG"
curl -fsS -o "$REPO/upstream/linux/applesmc.c" "$LINUX_URL/$LINUX_PATH?h=$LINUX_TAG"
case "$(head -1 "$REPO/upstream/linux/applesmc.c")" in
    *SPDX*) ;;
    *) die "fetched file is not the driver source" ;;
esac

step 2/3 "fetching t2linux series at $t2_commit"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
git clone -q "$T2_REPO" "$work/t2"
git -C "$work/t2" checkout -q "$t2_commit"
got=$(git -C "$work/t2" rev-parse HEAD)
rm -f "$REPO"/upstream/patches/*.patch
cp "$work"/t2/"$T2_SERIES"[0-9]-*.patch "$REPO/upstream/patches/"
info "series: $(ls "$REPO"/upstream/patches | wc -l) patches"

kver=$(sed -n 's/^KVER=//p' "$work/t2/version")
[ "v$kver" = "$LINUX_TAG" ] || warn "t2linux targets $kver but pinned.env says $LINUX_TAG; update LINUX_TAG and re-run"

sed -i "s/^T2_COMMIT=.*/T2_COMMIT=$got/" "$REPO/upstream/pinned.env"
(cd "$REPO/upstream" && sha256sum linux/applesmc.c patches/*.patch > SHA256SUMS)

step 3/3 "regenerating src/applesmc.c"
"$REPO/scripts/generate-source.sh"

success "upstream refreshed to $got"
info "review with: git diff; then run scripts/test-build.sh"
