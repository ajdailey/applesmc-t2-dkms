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
cp -r "$REPO/src" "$REPO/src-macsmc" "$work/"
cp "$deb" "$work/headers.deb"

if is_macsmc_kernel "$kver"; then srcdir=src-macsmc; else srcdir=src; fi

# The body runs inside the container; keep it in a file so no quoting is lost.
# libdw1t64 supplies libdw.so.1 for gendwarfksyms, which 7.3 headers run.
cat > "$work/run.sh" <<'INNER'
#!/usr/bin/env bash
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update
apt-get -qq install -y build-essential bc kmod libelf-dev libdw1t64 >/dev/null
dpkg -i ./headers.deb >/dev/null 2>&1 || apt-get -qq -f install -y >/dev/null
make KVER="$KVER" KDIR="/usr/src/linux-headers-$KVER" SRC="$SRCDIR"
for ko in "$SRCDIR"/*.ko; do
    modinfo "$ko" | grep -E '^(vermagic|depends|license|name):'
done
INNER

docker run --rm -v "$work":/build -w /build -e KVER="$kver" -e SRCDIR="$srcdir" \
    "debian:$PVE_SUITE" bash /build/run.sh

step 3/3 "done"
pass "built against $kver headers"
