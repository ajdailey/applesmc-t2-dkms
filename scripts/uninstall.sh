#!/usr/bin/env bash
# Remove the DKMS module and the blacklist, restoring stock behavior.
# Usage: uninstall.sh [kernel-release]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_root
require_cmd dkms depmod

kver=${1:-$(uname -r)}

# Every registered version, not only the one in this checkout's dkms.conf: an
# upgrade from an older release otherwise leaves that release installed.
step 1/4 "dkms remove"
versions=$(registered_versions)
if [ -n "$versions" ]; then
    for v in $versions; do
        dkms remove -m "$PKG_NAME" -v "$v" --all
    done
else
    info "$PKG_NAME is not registered"
fi

step 2/4 "remove /usr/src/$PKG_NAME-* and $MODPROBE_CONF"
rm -rf /usr/src/"$PKG_NAME"-*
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
# Both sets: a module from either line left in updates/ is a leftover.
for m in applesmc_t2 macsmc_core macsmc_acpi macsmc_hwmon; do
    resolved=$(modinfo -k "$kver" -n "$m" 2>/dev/null || true)
    case "$resolved" in
        */updates/*) fail "$m is still installed at $resolved"; exit 1 ;;
    esac
done
pass "$(modules_for "$kver") removed"

success "removed"
for m in $(modules_for "$kver"); do
    if grep -q "^${m} " /proc/modules; then
        warn "$m is still loaded. Run: modprobe -r $m"
    fi
done
