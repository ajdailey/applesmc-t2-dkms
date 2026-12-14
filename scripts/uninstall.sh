#!/usr/bin/env bash
# Unload and remove the DKMS module and the blacklist, restoring stock behavior.
# Usage: uninstall.sh [kernel-release]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

require_root
require_cmd dkms depmod

kver=${1:-$(uname -r)}

# Unloading runs each driver's remove callback, which returns the fans to
# firmware control. Dependents first; both sets, whichever kernel is running.
step 1/5 "unload"
for m in macsmc_hwmon macsmc_acpi macsmc_core applesmc_t2; do
    grep -q "^${m} " /proc/modules || continue
    if modprobe -r "$m"; then
        pass "$m unloaded"
    else
        warn "$m is busy and stays loaded until reboot"
    fi
done

# Every registered version, not only the one in this checkout's dkms.conf: an
# upgrade from an older release otherwise leaves that release installed.
step 2/5 "dkms remove"
versions=$(registered_versions)
if [ -n "$versions" ]; then
    for v in $versions; do
        dkms remove -m "$PKG_NAME" -v "$v" --all
    done
else
    info "$PKG_NAME is not registered"
fi

step 3/5 "remove /usr/src/$PKG_NAME-* and $MODPROBE_CONF"
rm -rf /usr/src/"$PKG_NAME"-*
rm -f "$MODPROBE_CONF"
depmod -a "$kver"

step 4/5 "confirm the stock module is intact"
resolved=$(modinfo -k "$kver" -n "$STOCK_MODULE" 2>/dev/null || true)
case "$resolved" in
    */kernel/drivers/hwmon/*) pass "stock module at $resolved" ;;
    "")                       fail "no $STOCK_MODULE for $kver"; exit 1 ;;
    *)                        warn "$STOCK_MODULE resolves to $resolved" ;;
esac

step 5/5 "confirm ours is gone"
# Both sets: a module from either line left in updates/ is a leftover.
for m in applesmc_t2 macsmc_core macsmc_acpi macsmc_hwmon; do
    resolved=$(modinfo -k "$kver" -n "$m" 2>/dev/null || true)
    case "$resolved" in
        */updates/*) fail "$m is still installed at $resolved"; exit 1 ;;
    esac
done
pass "$(modules_for "$kver") removed"

success "removed"
