#!/usr/bin/env bash
# Build in the working tree against installed headers. Installs nothing.
# Fails on any compiler diagnostic from the driver itself.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kver=${1:-$(uname -r)}
require_cmd make gcc
require_headers "$kver"

if is_macsmc_kernel "$kver"; then srcdir=src-macsmc; else srcdir=src; fi
info "building $srcdir against /lib/modules/$kver/build"
log=$(mktemp); trap 'rm -f "$log"' EXIT

make -C "$REPO" KVER="$kver" SRC="$srcdir" clean >/dev/null 2>&1 || true
if ! make -C "$REPO" KVER="$kver" SRC="$srcdir" 2>&1 | tee "$log"; then
    fail "build failed"
    exit 1
fi

# The kbuild notes about compiler and pahole versions are not driver warnings.
if grep -E "^(.*/)?$srcdir/.*\.[ch]:.*(warning|error):" "$log"; then
    fail "driver diagnostics above"
    exit 1
fi

for m in $(modules_for "$kver"); do
    ko="$REPO/$srcdir/${m//_/-}.ko"
    [ -f "$ko" ] || ko="$REPO/$srcdir/$m.ko"
    [ -f "$ko" ] || { fail "no $m.ko in $srcdir"; exit 1; }
    info "modinfo $(basename "$ko"):"
    modinfo "$ko" | grep -E '^(version|vermagic|depends|license|description|name):'
done

pass "built clean for $kver"
make -C "$REPO" KVER="$kver" SRC="$srcdir" clean >/dev/null 2>&1
