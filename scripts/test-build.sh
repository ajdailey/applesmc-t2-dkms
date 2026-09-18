#!/usr/bin/env bash
# Build in the working tree against installed headers. Installs nothing.
# Fails on any compiler diagnostic from the driver itself.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kver=${1:-$(uname -r)}
require_cmd make gcc
require_headers "$kver"

info "building against /lib/modules/$kver/build"
log=$(mktemp); trap 'rm -f "$log"' EXIT

make -C "$REPO" KVER="$kver" clean >/dev/null 2>&1 || true
if ! make -C "$REPO" KVER="$kver" 2>&1 | tee "$log"; then
    fail "build failed"
    exit 1
fi

# The kbuild notes about compiler and pahole versions are not driver warnings.
if grep -E '^(.*/)?applesmc\.c:.*(warning|error):' "$log"; then
    fail "driver diagnostics above"
    exit 1
fi

ko="$REPO/src/$MODULE_NAME.ko"
[ -f "$ko" ] || { fail "no $ko"; exit 1; }

info "modinfo:"
modinfo "$ko" | grep -E '^(vermagic|depends|license|description|name):'

pass "built clean for $kver"
make -C "$REPO" KVER="$kver" clean >/dev/null 2>&1
