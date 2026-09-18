#!/usr/bin/env bash
# Build against a Proxmox kernel's headers in a Debian container, for a
# development host that does not run Proxmox. Needs docker and network.
# Usage: container-build.sh [kernel-release]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kver=${1:-7.0.14-17-pve}
require_cmd docker curl

step 1/3 "fetching headers for $kver"
deb=$(fetch_pve_headers "$kver")
info "using $(basename "$deb")"

step 2/3 "building in debian:$PVE_SUITE"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cp "$REPO/Makefile" "$work/"
cp -r "$REPO/src" "$work/"
cp "$deb" "$work/headers.deb"

docker run --rm -v "$work":/build -w /build "debian:$PVE_SUITE" bash -c "
set -e
apt-get -qq update
apt-get -qq install -y build-essential bc kmod libelf-dev >/dev/null
dpkg -i ./headers.deb >/dev/null 2>&1 || apt-get -qq -f install -y >/dev/null
make KVER='$kver' KDIR=/usr/src/linux-headers-$kver
modinfo src/$MODULE_NAME.ko | grep -E '^(vermagic|depends|license|name):'
"

step 3/3 "done"
pass "built against $kver headers"
