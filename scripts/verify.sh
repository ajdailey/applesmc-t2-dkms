#!/usr/bin/env bash
# Report the installed state for a kernel: the DKMS module, the blacklist, and
# that the Proxmox-owned stock module is untouched.
# Usage: verify.sh [kernel-release]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kver=${1:-$(uname -r)}
running=$(uname -r)
rc=0

info "checking $kver"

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

resolved=$(modinfo -k "$kver" -n "$MODULE_NAME" 2>/dev/null || true)
if [ -z "$resolved" ]; then
    fail "$MODULE_NAME not found for $kver"
    exit 1
fi
case "$resolved" in
    */updates/*) pass "$MODULE_NAME at $resolved" ;;
    *)           fail "$MODULE_NAME at $resolved, expected updates/"; rc=1 ;;
esac

vermagic=$(modinfo -k "$kver" -F vermagic "$MODULE_NAME" 2>/dev/null | awk '{print $1}')
if [ "$vermagic" = "$kver" ]; then
    pass "vermagic $vermagic"
else
    fail "vermagic $vermagic does not match $kver"
    rc=1
fi

# DKMS moves an in-tree module of the same name into original_module and
# restores it on removal. The module rename prevents that, so a populated
# archive is a defect.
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

info "modprobe: $(modprobe -S "$kver" --show-depends "$MODULE_NAME" 2>&1 | tail -1)"

if [ "$kver" != "$running" ]; then
    info "$kver is not running; skipping load and hwmon checks"
    exit "$rc"
fi

if grep -q "^${MODULE_NAME} " /proc/modules; then
    info "$MODULE_NAME is loaded"
    found=0
    for h in /sys/class/hwmon/hwmon*; do
        # The driver attaches its nodes to the ACPI device, so the name file is
        # device/name and hwmon*/name does not exist.
        n=$(cat "$h/name" 2>/dev/null || true)
        [ -n "$n" ] || n=$(cat "$h/device/name" 2>/dev/null || true)
        if [ "$n" = "$HWMON_NAME" ]; then
            dev=$(readlink -f "$h/device")
            pass "hwmon $HWMON_NAME at $dev"
            found=1
        fi
    done
    [ "$found" -eq 1 ] || warn "no hwmon device named $HWMON_NAME"

    # Manual mode persists in the SMC until something clears it.
    for m in "${dev:-/nonexistent}"/fan*_manual; do
        [ -r "$m" ] || continue
        fan=$(basename "$m" _manual)
        if [ "$(cat "$m")" = "0" ]; then
            info "$fan under firmware control"
        else
            warn "$fan is in manual mode; write 0 to $m to restore firmware control"
        fi
    done
else
    info "$MODULE_NAME is not loaded"
fi
if grep -q "^${STOCK_MODULE} " /proc/modules; then
    warn "$STOCK_MODULE is also loaded; unload it with modprobe -r $STOCK_MODULE"
fi

exit "$rc"
