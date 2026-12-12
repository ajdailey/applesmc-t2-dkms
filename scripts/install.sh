#!/usr/bin/env bash
# Install the module through DKMS and blacklist the stock one. Loads nothing.
# Usage: install.sh [kernel-release]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_root
require_cmd dkms depmod make

kver=${1:-$(uname -r)}
exclusive=$(sed -n 's/^BUILD_EXCLUSIVE_KERNEL="\(.*\)"$/\1/p' "$REPO/dkms.conf")
[[ $kver =~ $exclusive ]] || die "$kver is outside BUILD_EXCLUSIVE_KERNEL ($exclusive) in dkms.conf"
require_headers "$kver"

src="/usr/src/$PKG_NAME-$PKG_VERSION"

step 1/6 "staging $src"
# Read into a variable: "| grep -q" exits early, and under pipefail the
# SIGPIPE makes the guard read false.
if [ -n "$(dkms status -m "$PKG_NAME" -v "$PKG_VERSION" 2>/dev/null)" ]; then
    die "$PKG_NAME/$PKG_VERSION is already registered; run scripts/uninstall.sh first"
fi
rm -rf "$src"
mkdir -p "$src"
cp "$REPO/dkms.conf" "$REPO/Makefile" "$src/"
cp -r "$REPO/src" "$src/"
info "staged $(find "$src" -type f | wc -l) files"

step 2/6 "dkms add"
dkms add -m "$PKG_NAME" -v "$PKG_VERSION"

step 3/6 "dkms build for $kver"
dkms build -m "$PKG_NAME" -v "$PKG_VERSION" -k "$kver"

step 4/6 "dkms install for $kver"
dkms install -m "$PKG_NAME" -v "$PKG_VERSION" -k "$kver"

step 5/6 "blacklisting $STOCK_MODULE"
install -m 0644 "$REPO/conf/modprobe.d/applesmc-t2.conf" "$MODPROBE_CONF"
depmod -a "$kver"
info "wrote $MODPROBE_CONF"

step 6/6 "verify"
"$REPO/scripts/verify.sh" "$kver" || die "verification failed; run scripts/uninstall.sh to roll back"

success "$PKG_NAME/$PKG_VERSION installed for $kver"
info "nothing is loaded yet. To load now: modprobe -r $STOCK_MODULE 2>/dev/null; modprobe $MODULE_NAME"
