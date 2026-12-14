#!/usr/bin/env bash
# Exercise the DKMS lifecycle in a container against real Proxmox headers:
# missing libdw, stale release, install, kernel upgrade, crossing to the 7.3
# module set through the real kernel package, a build failure inside that
# package's postinst and its recovery, rollback. Needs docker and network. Nothing here
# touches the host.
# Usage: container-test.sh [old-kver] [new-kver] [7.3-kver]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

old=${1:-7.0.14-16-pve}
new=${2:-7.0.14-17-pve}
x73=${3:-7.3.8-1-pve}
require_cmd docker curl

step 1/2 "fetching headers"
deb_old=$(fetch_pve_headers "$old")
deb_new=$(fetch_pve_headers "$new")
deb_x73=$(fetch_pve_headers "$x73")
deb_k73=$(fetch_pve_kernel "$x73")
info "$(basename "$deb_old"), $(basename "$deb_new"), $(basename "$deb_x73"), $(basename "$deb_k73")"

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/repo"
cp -r "$REPO"/{dkms.conf,Makefile,src,src-macsmc,scripts,conf} "$work/repo/"
cp "$deb_old" "$work/old.deb"
cp "$deb_new" "$work/new.deb"
cp "$deb_x73" "$work/x73.deb"
cp "$deb_k73" "$work/k73.deb"

# The body runs inside the container. Keep it in a file: an unescaped quote
# inside docker run -c ends the string and the rest is silently dropped.
cat > "$work/run.sh" <<'INNER'
#!/usr/bin/env bash
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update >/dev/null
apt-get -qq install -y build-essential bc kmod libelf-dev dkms openssl initramfs-tools >/dev/null
cp -r /in/repo /work && cd /work
dpkg -i /in/old.deb >/dev/null 2>&1 || apt-get -qq -f install -y >/dev/null

# Stand in for the kernel package's tree: an unversioned in-tree module of the
# stock name, plus modules.dep. DKMS skips depmod when modules.dep is absent,
# so its presence is part of the fixture.
make KVER="$OLD" KDIR="/usr/src/linux-headers-$OLD" >/dev/null 2>&1
cp src/applesmc_t2.ko /tmp/stock.ko
make clean KVER="$OLD" KDIR="/usr/src/linux-headers-$OLD" >/dev/null 2>&1

mk_tree() {
    mkdir -p "/lib/modules/$1/kernel/drivers/hwmon"
    touch "/lib/modules/$1/modules.builtin" "/lib/modules/$1/modules.order" \
          "/lib/modules/$1/modules.builtin.modinfo"
    cp /tmp/stock.ko "/lib/modules/$1/kernel/drivers/hwmon/$STOCK.ko"
    depmod -a "$1" 2>/dev/null
}
stock_sha() { sha256sum "/lib/modules/$1/kernel/drivers/hwmon/$STOCK.ko" | cut -d' ' -f1; }
pkg_state() { dpkg-query -W -f='${db:Status-Abbrev}' "proxmox-kernel-$X73" | tr -d ' '; }

mk_tree "$OLD"
before=$(stock_sha "$OLD")

echo; echo "### libdw missing ###"
if out=$(./scripts/install.sh "$OLD" 2>&1); then
    echo "[FAIL] install.sh ran without libdw"; exit 1
fi
grep -q 'libdw.so.1 not found' <<<"$out" \
    && echo "[PASS] install.sh refuses without libdw" \
    || { echo "$out"; echo "[FAIL] install.sh failed for another reason"; exit 1; }
apt-get -qq install -y libdw1t64 >/dev/null

echo; echo "### an older release still registered ###"
mkdir -p /usr/src/$PKG-0.0.1
cp -r dkms.conf Makefile src /usr/src/$PKG-0.0.1/
sed -i 's/^PACKAGE_VERSION=.*/PACKAGE_VERSION="0.0.1"/' /usr/src/$PKG-0.0.1/dkms.conf
dkms install -m $PKG -v 0.0.1 -k "$OLD" >/dev/null 2>&1
if out=$(./scripts/install.sh "$OLD" 2>&1); then
    echo "[FAIL] install.sh ran over 0.0.1"; exit 1
fi
grep -q 'already registered' <<<"$out" \
    && echo "[PASS] install.sh refuses while 0.0.1 is registered" \
    || { echo "$out"; echo "[FAIL] install.sh failed for another reason"; exit 1; }
./scripts/uninstall.sh "$OLD" >/dev/null
[ -z "$(dkms status -m $PKG)" ] && [ ! -e /usr/src/$PKG-0.0.1 ] \
    && echo "[PASS] uninstall.sh removed 0.0.1" \
    || { dkms status; echo "[FAIL] 0.0.1 left behind"; exit 1; }

echo; echo "### install on $OLD ###"
./scripts/install.sh "$OLD" | grep -E '^\[(PASS|FAIL|SUCCESS|ERROR)\]'
[ "$before" = "$(stock_sha "$OLD")" ] \
    && echo "[PASS] stock module byte-identical after install" \
    || { echo "[FAIL] stock module changed"; exit 1; }

echo; echo "### kernel upgrade to $NEW ###"
dpkg -i /in/new.deb >/dev/null 2>&1 || apt-get -qq -f install -y >/dev/null
mk_tree "$NEW"
dkms autoinstall -k "$NEW" 2>&1 | grep -E 'Autoinstall|Installing'
./scripts/verify.sh "$NEW" | grep -E '^\[(PASS|FAIL)\]'
echo "[PASS] $(./scripts/verify.sh "$OLD" | grep -cE '^\[PASS\]') checks still pass on $OLD"

# The real kernel package: its postinst runs /etc/kernel/postinst.d/dkms, then
# initramfs-tools. The headers package runs no hook.
echo; echo "### kernel upgrade across 7.3 to $X73, real kernel package ###"
dpkg -i /in/x73.deb >/dev/null 2>&1 || apt-get -qq -f install -y >/dev/null
if ! out=$(dpkg -i /in/k73.deb 2>&1); then
    echo "$out"; echo "[FAIL] proxmox-kernel-$X73 did not configure"; exit 1
fi
grep -E 'Autoinstall|Installing' <<<"$out"
[ "$(pkg_state)" = ii ] && [ -e "/boot/initrd.img-$X73" ] \
    && echo "[PASS] proxmox-kernel-$X73 configured and its initramfs generated" \
    || { echo "[FAIL] proxmox-kernel-$X73 state $(pkg_state)"; exit 1; }
./scripts/verify.sh "$X73" | grep -E '^\[(PASS|FAIL)\]'
[ -e "/lib/modules/$X73/updates/dkms/applesmc_t2.ko" ] \
    && { echo "[FAIL] applesmc_t2 installed for $X73"; exit 1; } \
    || echo "[PASS] no applesmc_t2 for $X73"
[ -e "/lib/modules/$NEW/updates/dkms/macsmc-core.ko" ] \
    && { echo "[FAIL] macsmc set installed for $NEW"; exit 1; } \
    || echo "[PASS] no macsmc set for $NEW"
for m in macsmc_acpi macsmc_hwmon; do
    echo "[INFO] $m alias: $(modinfo -k "$X73" -F alias "$m" | head -1)"
done

echo; echo "### a module build that fails inside the kernel postinst ###"
echo 'static int broken(void) { return no_such_kernel_symbol(); }' \
    >> "/usr/src/$PKG-$VER/src-macsmc/macsmc-core.c"
dkms remove -m "$PKG" -v "$VER" -k "$X73" >/dev/null
rm "/boot/initrd.img-$X73"
if out=$(dpkg -i /in/k73.deb 2>&1); then
    echo "$out"; echo "[FAIL] dpkg succeeded with a broken build"; exit 1
fi
grep -q 'postinst.d/dkms exited with return code 1' <<<"$out" \
    && [ "$(pkg_state)" = iF ] && [ ! -e "/boot/initrd.img-$X73" ] \
    && echo "[PASS] proxmox-kernel-$X73 left half-configured, no initramfs" \
    || { echo "$out"; echo "[FAIL] state $(pkg_state)"; exit 1; }
./scripts/uninstall.sh "$X73" >/dev/null
dpkg --configure -a >/dev/null 2>&1 \
    && [ "$(pkg_state)" = ii ] && [ -e "/boot/initrd.img-$X73" ] \
    && echo "[PASS] uninstall.sh then dpkg --configure -a recovers" \
    || { echo "[FAIL] recovery left state $(pkg_state)"; exit 1; }

echo; echo "### a kernel the source cannot build against ###"
./scripts/uninstall.sh "$NEW" >/dev/null
cp -r /work /broken && cd /broken
echo 'static int broken(void) { return no_such_kernel_symbol(); }' >> src/applesmc.c
if ./scripts/install.sh "$NEW" >/dev/null 2>&1; then
    echo "[FAIL] a broken build installed"; exit 1
fi
echo "[PASS] the broken build was refused"
cd /work
[ -e "/lib/modules/$NEW/updates/dkms/applesmc_t2.ko" ] \
    && { echo "[FAIL] a module was installed anyway"; exit 1; } \
    || echo "[PASS] nothing installed for $NEW"
echo "[PASS] $NEW resolves $(modinfo -k "$NEW" -n "$STOCK")"

echo; echo "### rollback on $OLD ###"
./scripts/uninstall.sh "$OLD" | grep -E '^\[(PASS|FAIL|SUCCESS)\]'
left=$(find /lib/modules/*/updates -name '*.ko' 2>/dev/null || true)
[ -z "$left" ] && echo "[PASS] no module left in any updates/ tree" \
    || { echo "$left"; echo "[FAIL] modules left behind"; exit 1; }
[ "$before" = "$(stock_sha "$OLD")" ] \
    && echo "[PASS] stock module untouched throughout" \
    || { echo "[FAIL] stock module changed"; exit 1; }
[ -e /etc/modprobe.d/applesmc-t2.conf ] \
    && { echo "[FAIL] blacklist left behind"; exit 1; } || echo "[PASS] blacklist removed"
[ -e /var/lib/dkms/applesmc-t2 ] \
    && { echo "[FAIL] dkms state left behind"; exit 1; } || echo "[PASS] dkms state removed"
INNER
chmod +x "$work/run.sh"

step 2/2 "running the lifecycle in debian:$PVE_SUITE"
docker run --rm -v "$work":/in:ro -w /tmp \
    -e OLD="$old" -e NEW="$new" -e X73="$x73" -e STOCK="$STOCK_MODULE" -e PKG="$PKG_NAME" -e VER="$PKG_VERSION" \
    "debian:$PVE_SUITE" bash /in/run.sh

success "lifecycle passed"
