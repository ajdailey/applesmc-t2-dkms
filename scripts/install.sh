#!/usr/bin/env bash
# Install the module through DKMS and blacklist the stock one. Loads nothing.
# Usage: install.sh [kernel-release]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_root
require_cmd dkms depmod make
require_libdw

kver=${1:-$(uname -r)}
require_headers "$kver"

src="/usr/src/$PKG_NAME-$PKG_VERSION"

step 1/6 "staging $src"
registered=$(registered_versions)
if [ -n "$registered" ]; then
    die "$PKG_NAME $(echo $registered) is already registered; run scripts/uninstall.sh first"
fi
rm -rf "$src"
mkdir -p "$src"
cp "$REPO/dkms.conf" "$REPO/Makefile" "$src/"
cp -r "$REPO/src" "$REPO/src-macsmc" "$src/"
info "staged $(find "$src" -type f | wc -l) files"

step 2/6 "dkms add"
dkms add -m "$PKG_NAME" -v "$PKG_VERSION"

step 3/6 "dkms build for $kver: $(modules_for "$kver")"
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
if is_macsmc_kernel "$kver"; then
    info "nothing is loaded yet. To load now: modprobe -a macsmc_acpi macsmc_hwmon"
else
    info "nothing is loaded yet. To load now: modprobe -r $STOCK_MODULE 2>/dev/null; modprobe applesmc_t2"
fi
