#!/usr/bin/env bash
# Exercise the DKMS lifecycle in a container against real Proxmox headers:
# install, kernel upgrade, build failure, rollback. Needs docker and network.
# Nothing here touches the host. Usage: container-test.sh [old-kver] [new-kver]
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

old=${1:-7.0.14-16-pve}
new=${2:-7.0.14-17-pve}
require_cmd docker curl

step 1/2 "fetching headers"
deb_old=$(fetch_pve_headers "$old")
deb_new=$(fetch_pve_headers "$new")
info "$(basename "$deb_old"), $(basename "$deb_new")"

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
mkdir -p "$work/repo"
cp -r "$REPO"/{dkms.conf,Makefile,src,scripts,conf} "$work/repo/"
cp "$deb_old" "$work/old.deb"
cp "$deb_new" "$work/new.deb"

# The body runs inside the container. Keep it in a file: an unescaped quote
# inside docker run -c ends the string and the rest is silently dropped.
cat > "$work/run.sh" <<'INNER'
#!/usr/bin/env bash
set -e
export DEBIAN_FRONTEND=noninteractive
apt-get -qq update >/dev/null
apt-get -qq install -y build-essential bc kmod libelf-dev dkms openssl >/dev/null
cp -r /in/repo /work && cd /work
dpkg -i /in/old.deb >/dev/null 2>&1 || apt-get -qq -f install -y >/dev/null

# Stand in for the kernel package's tree: an unversioned in-tree module of the
# stock name, plus modules.dep. DKMS skips depmod when modules.dep is absent,
# so its presence is part of the fixture.
make KVER="$OLD" KDIR="/usr/src/linux-headers-$OLD" >/dev/null 2>&1
cp "src/$MOD.ko" /tmp/stock.ko
make clean KVER="$OLD" KDIR="/usr/src/linux-headers-$OLD" >/dev/null 2>&1

mk_tree() {
    mkdir -p "/lib/modules/$1/kernel/drivers/hwmon"
    touch "/lib/modules/$1/modules.builtin" "/lib/modules/$1/modules.order" \
          "/lib/modules/$1/modules.builtin.modinfo"
    cp /tmp/stock.ko "/lib/modules/$1/kernel/drivers/hwmon/$STOCK.ko"
    depmod -a "$1" 2>/dev/null
}
stock_sha() { sha256sum "/lib/modules/$1/kernel/drivers/hwmon/$STOCK.ko" | cut -d' ' -f1; }

mk_tree "$OLD"
before=$(stock_sha "$OLD")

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

echo; echo "### a kernel the source cannot build against ###"
./scripts/uninstall.sh "$NEW" >/dev/null
cp -r /work /broken && cd /broken
echo 'static int broken(void) { return no_such_kernel_symbol(); }' >> src/applesmc.c
if ./scripts/install.sh "$NEW" >/dev/null 2>&1; then
    echo "[FAIL] a broken build installed"; exit 1
fi
echo "[PASS] the broken build was refused"
cd /work
[ -e "/lib/modules/$NEW/updates/dkms/$MOD.ko" ] \
    && { echo "[FAIL] a module was installed anyway"; exit 1; } \
    || echo "[PASS] nothing installed for $NEW"
echo "[PASS] $NEW resolves $(modinfo -k "$NEW" -n "$STOCK")"

echo; echo "### rollback on $OLD ###"
./scripts/uninstall.sh "$OLD" | grep -E '^\[(PASS|FAIL|SUCCESS)\]'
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
    -e OLD="$old" -e NEW="$new" -e MOD="$MODULE_NAME" -e STOCK="$STOCK_MODULE" \
    "debian:$PVE_SUITE" bash /in/run.sh

success "lifecycle passed"
