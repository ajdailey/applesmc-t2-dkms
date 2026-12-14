#!/usr/bin/env bash
# Report the installed state for a kernel: the DKMS modules, the blacklist, and
# that the Proxmox-owned stock module is untouched.
# Usage: verify.sh [kernel-release]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kver=${1:-$(uname -r)}
running=$(uname -r)
modules=$(modules_for "$kver")
hwmon_name=$(hwmon_name_for "$kver")
rc=0

info "checking $kver: $modules"

if command -v dkms >/dev/null; then
    status=$(dkms status -m "$PKG_NAME" -k "$kver" 2>/dev/null || true)
    if [ -n "$status" ]; then
        info "dkms: $status"
    else
        fail "dkms reports no $PKG_NAME for $kver"
        rc=1
    fi
else
    fail "dkms not installed"
    rc=1
fi

for m in $modules; do
    resolved=$(modinfo -k "$kver" -n "$m" 2>/dev/null || true)
    if [ -z "$resolved" ]; then
        fail "$m not found for $kver"
        exit 1
    fi
    case "$resolved" in
        */updates/*) pass "$m at $resolved" ;;
        *)           fail "$m at $resolved, expected updates/"; rc=1 ;;
    esac

    vermagic=$(modinfo -k "$kver" -F vermagic "$m" 2>/dev/null | awk '{print $1}')
    if [ "$vermagic" = "$kver" ]; then
        pass "$m vermagic $vermagic"
    else
        fail "$m vermagic $vermagic does not match $kver"
        rc=1
    fi

    version=$(modinfo -k "$kver" -F version "$m" 2>/dev/null || true)
    if [ "$version" = "$PKG_VERSION" ]; then
        pass "$m version $version"
    else
        fail "$m version '$version', expected $PKG_VERSION from this checkout"
        rc=1
    fi
done

# DKMS moves an in-tree module of the same name into original_module and
# restores it on removal. No module name in either set matches an in-tree x86
# module, so a populated archive is a defect.
archive="/var/lib/dkms/$PKG_NAME/original_module"
if [ -e "$archive" ]; then
    fail "DKMS archived a kernel-package module under $archive"
    rc=1
fi

stock=$(modinfo -k "$kver" -n "$STOCK_MODULE" 2>/dev/null || true)
case "$stock" in
    */kernel/*) pass "stock $STOCK_MODULE intact at $stock" ;;
    "")         warn "this kernel ships no $STOCK_MODULE module" ;;
    *)          fail "stock $STOCK_MODULE resolves to $stock"; rc=1 ;;
esac

if grep -qs "^blacklist ${STOCK_MODULE}\$" "$MODPROBE_CONF"; then
    pass "$STOCK_MODULE blacklisted in $MODPROBE_CONF"
else
    fail "no blacklist for $STOCK_MODULE in $MODPROBE_CONF"
    rc=1
fi

for m in $modules; do
    info "modprobe $m: $(modprobe -S "$kver" --show-depends "$m" 2>&1 | tail -1)"
done

if [ "$kver" != "$running" ]; then
    info "$kver is not running; skipping load and hwmon checks"
    exit "$rc"
fi

loaded=0
for m in $modules; do
    if grep -q "^${m} " /proc/modules; then
        info "$m is loaded"
        loaded=1
    else
        info "$m is not loaded"
    fi
done
if [ "$loaded" -eq 0 ]; then
    grep -q "^${STOCK_MODULE} " /proc/modules \
        && warn "$STOCK_MODULE is loaded; unload it with modprobe -r $STOCK_MODULE"
    exit "$rc"
fi

# Before 7.3 applesmc_t2 attaches its nodes to the ACPI device, so the name
# file is hwmon*/device/name and hwmon*/name does not exist. From 7.3
# macsmc_hwmon registers a regular hwmon device with hwmon*/name.
dev=""
for h in /sys/class/hwmon/hwmon*; do
    n=$(cat "$h/name" 2>/dev/null || true)
    if [ "$n" = "$hwmon_name" ]; then
        dev=$h
    elif [ "$(cat "$h/device/name" 2>/dev/null || true)" = "$hwmon_name" ]; then
        dev=$(readlink -f "$h/device")
    else
        continue
    fi
    pass "hwmon $hwmon_name at $dev"
done
[ -n "$dev" ] || warn "no hwmon device named $hwmon_name"

# Manual mode persists in the SMC until something clears it. macsmc_hwmon
# exposes no manual-mode attribute, so only applesmc_t2 is checked.
for m in "${dev:-/nonexistent}"/fan*_manual; do
    [ -r "$m" ] || continue
    fan=$(basename "$m" _manual)
    if [ "$(cat "$m")" = "0" ]; then
        info "$fan under firmware control"
    else
        warn "$fan is in manual mode; write 0 to $m to restore firmware control"
    fi
done

if grep -q "^${STOCK_MODULE} " /proc/modules; then
    warn "$STOCK_MODULE is also loaded; unload it with modprobe -r $STOCK_MODULE"
fi

exit "$rc"
