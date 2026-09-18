#!/usr/bin/env bash
# Remove the DKMS module and the blacklist, restoring stock behavior.
# Usage: uninstall.sh [kernel-release]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_root
require_cmd dkms depmod

kver=${1:-$(uname -r)}
src="/usr/src/$PKG_NAME-$PKG_VERSION"

step 1/4 "dkms remove"
if [ -n "$(dkms status -m "$PKG_NAME" -v "$PKG_VERSION" 2>/dev/null)" ]; then
    dkms remove -m "$PKG_NAME" -v "$PKG_VERSION" --all
else
    info "$PKG_NAME/$PKG_VERSION is not registered"
fi

step 2/4 "remove $src and $MODPROBE_CONF"
rm -rf "$src"
rm -f "$MODPROBE_CONF"
depmod -a "$kver"

step 3/4 "confirm the stock module is intact"
resolved=$(modinfo -k "$kver" -n "$STOCK_MODULE" 2>/dev/null || true)
case "$resolved" in
    */kernel/drivers/hwmon/*) pass "stock module at $resolved" ;;
    "")                       fail "no $STOCK_MODULE for $kver"; exit 1 ;;
    *)                        warn "$STOCK_MODULE resolves to $resolved" ;;
esac

step 4/4 "confirm ours is gone"
if modinfo -k "$kver" -n "$MODULE_NAME" >/dev/null 2>&1; then
    fail "$MODULE_NAME is still installed"
    exit 1
fi
pass "$MODULE_NAME removed"

success "removed"
if grep -q "^${MODULE_NAME} " /proc/modules; then
    warn "$MODULE_NAME is still loaded. Run: modprobe -r $MODULE_NAME"
fi
