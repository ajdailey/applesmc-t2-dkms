# Shared helpers. Source this; do not execute it.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
PKG_NAME=$(sed -n 's/^PACKAGE_NAME="\(.*\)"$/\1/p' "$REPO/dkms.conf")
PKG_VERSION=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"$/\1/p' "$REPO/dkms.conf")
MODULE_NAME=$(sed -n 's/^DEST_MODULE_NAME\[0\]="\(.*\)"$/\1/p' "$REPO/dkms.conf")

# The stock module this one supersedes. Both register the hwmon name applesmc.
STOCK_MODULE="applesmc"
HWMON_NAME="applesmc"
MODPROBE_CONF="/etc/modprobe.d/applesmc-t2.conf"

info()    { echo "[INFO] $*"; }
warn()    { echo "[WARN] $*" >&2; }
error()   { echo "[ERROR] $*" >&2; }
success() { echo "[SUCCESS] $*"; }
pass()    { echo "[PASS] $*"; }
fail()    { echo "[FAIL] $*" >&2; }
step()    { echo; echo "[STEP $1] $2"; }
die()     { error "$*"; exit 1; }

require_root() {
    [ "$(id -u)" -eq 0 ] || die "run as root"
}

require_cmd() {
    for c in "$@"; do
        command -v "$c" >/dev/null || die "$c not found"
    done
}

# Versions of this package DKMS has registered, one per line. dkms status
# prints "name/version, kernel, arch: state" or "name/version: added".
registered_versions() {
    local out
    out=$(dkms status -m "$PKG_NAME" 2>/dev/null || true)
    [ -n "$out" ] || return 0
    sed -n "s|^$PKG_NAME/\([^,:]*\)[,:].*|\1|p" <<<"$out" | sort -u
}

# Headers matching the given kernel release, or fail with the package to install.
require_headers() {
    local kver="$1" build="/lib/modules/$1/build"
    [ -d "$build" ] || die "no kernel headers at $build; install the matching headers package (proxmox-headers-$kver on Proxmox)"
    [ -f "$build/Makefile" ] || die "$build has no Makefile; the headers package is incomplete"
}

# Development-host helpers. These need network and are not used on the target.

PVE_MIRROR=${PVE_MIRROR:-http://download.proxmox.com/debian/pve}
PVE_SUITE=${PVE_SUITE:-trixie}
CACHE=${CACHE:-$REPO/.build-cache}

# Download a package from pve-no-subscription into the cache; echo the .deb path.
fetch_pve_deb() {
    local pkg="$1" idx path
    mkdir -p "$CACHE"
    if ! ls "$CACHE/${pkg}"_*.deb >/dev/null 2>&1; then
        idx="$CACHE/Packages-$PVE_SUITE.gz"
        path=$(pve_deb_path "$idx" "$pkg")
        # A cached index predates newer kernels: refetch once before failing.
        if [ -z "$path" ]; then
            curl -fsS -o "$idx" \
                "$PVE_MIRROR/dists/$PVE_SUITE/pve-no-subscription/binary-amd64/Packages.gz" \
                || die "failed to fetch the $PVE_SUITE package index"
            path=$(pve_deb_path "$idx" "$pkg")
        fi
        [ -n "$path" ] || die "$pkg not in $PVE_SUITE/pve-no-subscription"
        curl -fsS -o "$CACHE/$(basename "$path")" "$PVE_MIRROR/$path" \
            || die "failed to fetch $path"
    fi
    ls "$CACHE/${pkg}"_*.deb | head -1
}

fetch_pve_headers() { fetch_pve_deb "proxmox-headers-$1"; }
fetch_pve_kernel() { fetch_pve_deb "proxmox-kernel-$1"; }

# Print the pool path of a package from a cached index, or nothing.
pve_deb_path() {
    local idx="$1" pkg="$2"
    [ -f "$idx" ] || return 0
    # Exact name match: a dot in the version must not act as a wildcard.
    zcat "$idx" | awk -v RS='' -v want="$pkg" '
        { name=""; fn=""; n=split($0, L, "\n")
          for (i = 1; i <= n; i++) {
              if (L[i] ~ /^Package: /)       name = substr(L[i], 10)
              else if (L[i] ~ /^Filename: /) fn   = substr(L[i], 11)
          }
          if (name == want) print fn }'
}
