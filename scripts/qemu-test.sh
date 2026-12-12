#!/usr/bin/env bash
# Boot a Proxmox kernel in QEMU and load, inspect and unload out-of-tree
# modules against QEMU's emulated SMC. Runs in a container; needs docker and
# network, and uses /dev/kvm when present.
# Usage: qemu-test.sh [kernel-release] [kbuild-dir]
#   kbuild-dir defaults to src/ before 7.3 and src-macsmc/ from 7.3; its
#   modules load in dependency order.
#   QEMU_TIMEOUT (seconds, default 300) and QEMU_APPEND (extra kernel command
#   line, default loglevel=3) adjust the boot. The console log is kept in the
#   build cache.
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

kver=${1:-7.0.14-17-pve}
if is_macsmc_kernel "$kver"; then srcdir=src-macsmc; else srcdir=src; fi
moddir=$(cd "${2:-$REPO/$srcdir}" && pwd)
require_cmd docker curl

step 1/3 "fetching kernel and headers for $kver"
deb_kernel=$(fetch_pve_kernel "$kver")
deb_headers=$(fetch_pve_headers "$kver")
info "$(basename "$deb_kernel"), $(basename "$deb_headers")"

work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cp -r "$moddir" "$work/mod"
cp "$deb_kernel" "$work/kernel.deb"
cp "$deb_headers" "$work/headers.deb"

# Runs as /init in the guest. Prints [PASS]/[FAIL] lines and an end marker.
cat > "$work/init" <<'GUEST'
#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs dev /dev
pass() { echo "[PASS] $*"; }
fail() { echo "[FAIL] $*"; }
smc=/sys/bus/acpi/devices/APP0001:00

echo "### guest $(uname -r) ###"
[ -e "$smc" ] && pass "ACPI device APP0001:00 present" || fail "no APP0001:00"
grep -q Apple /sys/class/dmi/id/sys_vendor && pass "DMI $(cat /sys/class/dmi/id/sys_vendor) $(cat /sys/class/dmi/id/product_name)"

# Load in dependency order: retry until a pass loads nothing new.
pending=$(ls /mod/*.ko)
loaded=""
while [ -n "$pending" ]; do
    left=""; progress=0
    for ko in $pending; do
        if insmod "$ko" 2>/tmp/err; then loaded="$ko $loaded"; progress=1
        else left="$left $ko"; fi
    done
    pending=$left
    [ $progress -eq 1 ] || break
done
for ko in $(ls /mod/*.ko); do
    m=$(basename "$ko" .ko | tr - _)
    grep -q "^$m " /proc/modules && pass "$m loaded" || fail "$m did not load: $(cat /tmp/err)"
done

sleep 2
echo "--- binding ---"
if [ -L "$smc/driver" ]; then
    pass "APP0001:00 bound to $(basename "$(readlink "$smc/driver")")"
else
    phys=$(ls -d "$smc"/physical_node* 2>/dev/null | head -1)
    if [ -n "$phys" ] && [ -L "$phys/driver" ]; then
        pass "APP0001:00 physical node bound to $(basename "$(readlink "$phys/driver")")"
    else
        echo "[INFO] APP0001:00 not bound"
    fi
fi
for h in /sys/class/hwmon/hwmon*; do
    [ -e "$h" ] || continue
    n=$(cat "$h/name" 2>/dev/null || cat "$h/device/name" 2>/dev/null)
    echo "[INFO] $h name=$n attrs: $(cd "$h" && ls | grep -E '^(fan|temp|pwm)' | tr '\n' ' ')$(cd "$h/device" 2>/dev/null && ls | grep -E '^(fan|temp|pwm)' | tr '\n' ' ')"
done
echo "--- module log ---"
dmesg | grep -iE 'applesmc|macsmc|APP0001|smc' | grep -v 'Command line' \
    | sed 's/^\[[^]]*\] //' | uniq -c

for ko in $loaded; do
    m=$(basename "$ko" .ko | tr - _)
    rmmod "$m" && pass "$m unloaded" || fail "$m did not unload"
done

taint=$(cat /proc/sys/kernel/tainted)
# 128 = oops, 512 = warning, 16384 = soft lockup; E (8192) and O (4096) are
# expected for an unsigned out-of-tree module.
[ $((taint & (128 | 512 | 16384))) -eq 0 ] && pass "taint $taint: no oops, warning or lockup" \
    || fail "taint $taint"
dmesg | grep -qE 'BUG:|Oops|WARNING:|Call Trace' && { fail "kernel trace in log"; dmesg | grep -A20 -E 'BUG:|Oops|WARNING:'; } \
    || pass "no kernel trace in log"
echo "### QEMU-TEST-END ###"
poweroff -f
GUEST

# Runs in the container: build the modules, pack the initramfs, boot.
cat > "$work/run.sh" <<'INNER'
#!/usr/bin/env bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
dpkg -i /in/headers.deb >/dev/null 2>&1 || apt-get -qq -f install -y >/dev/null 2>&1

cp -r /in/mod /w && cd /w
make -C "/usr/src/linux-headers-$KVER" M=/w modules 2>&1 \
    | grep -E 'error|warning:|WARNING' | grep -v 'pahole version' || true
ls /w/*.ko >/dev/null 2>&1 || { echo "[FAIL] no modules built"; exit 1; }

dpkg-deb -x /in/kernel.deb /k
root=/initramfs
mkdir -p $root/{bin,proc,sys,dev,tmp,mod}
cp /bin/busybox $root/bin/
cp /w/*.ko $root/mod/
cp /in/init $root/init && chmod +x $root/init
(cd $root && find . | cpio -o -H newc --quiet | gzip) > /initrd.gz

accel=tcg; [ -e /dev/kvm ] && accel=kvm
echo "[INFO] booting $KVER with accel=$accel"
timeout "${QEMU_TIMEOUT:-300}" qemu-system-x86_64 -machine q35,accel=$accel -cpu max -m 1024 \
    -kernel "/k/boot/vmlinuz-$KVER" -initrd /initrd.gz \
    -append "console=ttyS0 panic=-1 ${QEMU_APPEND:-loglevel=3}" \
    -device isa-applesmc \
    -smbios "type=1,manufacturer=Apple Inc.,product=Macmini8,,1" \
    -smbios "type=2,manufacturer=Apple Inc.,product=Mac-7BA5B2DFE22DDD8C" \
    -nographic -no-reboot 2>&1 | tr -d '\r' | tee /out/console.log \
    | grep -E '^\[(PASS|FAIL|INFO)\]|^###|^---|applesmc|macsmc|APP0001' || true
INNER
chmod +x "$work/run.sh"
mkdir -p "$work/out"

# The toolchain image is built once and reused; installing QEMU dominates.
image=applesmc-t2-qemu:$PVE_SUITE
if [ -z "$(docker images -q "$image")" ]; then
    info "building $image"
    docker build -q -t "$image" - >/dev/null <<DOCKERFILE
FROM debian:$PVE_SUITE
RUN apt-get -qq update && DEBIAN_FRONTEND=noninteractive apt-get -qq install -y \\
    build-essential bc kmod libelf-dev libdw-dev busybox-static cpio \\
    qemu-system-x86 >/dev/null && rm -rf /var/lib/apt/lists/*
DOCKERFILE
fi

step 2/3 "booting $kver in QEMU"
kvm=(); [ -e /dev/kvm ] && kvm=(--device /dev/kvm)
docker run --rm "${kvm[@]}" -v "$work":/in:ro -v "$work/out":/out \
    -e KVER="$kver" -e QEMU_APPEND="${QEMU_APPEND:-}" -e QEMU_TIMEOUT="${QEMU_TIMEOUT:-}" "$image" bash /in/run.sh

step 3/3 "checking the guest log"
log="$CACHE/qemu-$kver.log"
cp "$work/out/console.log" "$log" 2>/dev/null || : > "$log"
info "console log: $log"
grep -q 'QEMU-TEST-END' "$log" || die "guest did not reach the end marker; see $log"
if grep -q '^\[FAIL\]' "$log"; then
    die "guest reported failures"
fi
success "QEMU test passed on $kver"
