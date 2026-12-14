# Testing

Four tests run on a development host without Apple hardware or Proxmox. The
rest run on the target machine.

## Development host

| Script | Covers | Needs |
|---|---|---|
| `scripts/test-build.sh [kver]` | Compiles the module set for the kernel in the working tree against installed headers and fails on any diagnostic from the driver | make, gcc, headers |
| `scripts/container-build.sh [kver]` | Compiles against a Proxmox kernel's headers with the compiler Proxmox used | docker, network |
| `scripts/container-test.sh [old] [new] [7.3-kver]` | The DKMS lifecycle: install, kernel upgrade, crossing to 7.3 through the real kernel package, build failure inside its postinst and recovery, rollback | docker, network |
| `scripts/qemu-test.sh [kver] [kbuild-dir]` | Boots the Proxmox kernel in QEMU and loads, binds and unloads the modules against an emulated SMC | docker, network, `/dev/kvm` for speed |

`scripts/test-build.sh` treats a compiler diagnostic naming a file in `src/` or
`src-macsmc/` as a failure. The kbuild notes about pahole and about the compiler differing from
the one that built the kernel are not driver diagnostics and are ignored.

`scripts/container-test.sh` builds a synthetic module tree per kernel holding
an unversioned in-tree `applesmc.ko` and a `modules.dep`, then runs the real
scripts against it. Both fixture elements are load bearing:

- `dkms install` collides only when an in-tree module of the stock name is
  present. Without it the naming behavior under test never triggers.
- `modules.dep` must exist before DKMS installs. `do_depmod()` skips depmod
  when it is missing, on the assumption that the kernel image is not installed,
  while still printing `Running depmod... done.`

What it asserts, and why each case exists:

| Case | Rationale |
|---|---|
| `scripts/install.sh` refuses while `libdw.so.1` is missing | The first 7.3 build runs unattended in a kernel postinst and fails without it |
| With an older version registered, `scripts/install.sh` refuses and `scripts/uninstall.sh` removes it | An upgrade from 0.1.0 otherwise leaves the old version registered and building |
| The stock `applesmc.ko` is byte-identical before and after | `dkms install --force` moves a same-named in-tree module into `/var/lib/dkms/<pkg>/original_module/`, taking a Proxmox-owned file out of the kernel tree |
| `dkms autoinstall` builds and installs for a newly added kernel | The kernel-upgrade path is an acceptance criterion, not an assumption |
| The previous kernel still verifies after the upgrade | A rebuild for a new kernel must not disturb an existing one |
| Installing `proxmox-kernel-<7.3-kver>` configures it, generates its initramfs and installs the three macsmc modules and no `applesmc_t2`, and the 7.0 kernels get no macsmc module | One package selects the module set per kernel; a wrong branch in `dkms.conf` builds the wrong source and fails the kernel postinst |
| With the macsmc source broken, installing that kernel package fails, leaves it `iF` with no initramfs, and `scripts/uninstall.sh` then `dpkg --configure -a` configures it | A failed build stops the kernel's postinst hooks; the documented recovery must hold |
| A source that cannot compile installs nothing | A failed build must leave the host booting a stock kernel |
| Rollback removes every module from every kernel, the blacklist and the DKMS state | Removal has to return the host to stock behavior without a kernel reinstall |

`scripts/qemu-test.sh` boots the kernel from `proxmox-kernel-<kver>` with an
initramfs holding busybox and the modules built against the matching headers.
QEMU's `isa-applesmc` device supplies the `APP0001` ACPI device with a
port-I/O SMC, and `-smbios` sets the Apple board and product strings the
driver's DMI whitelist matches. The guest asserts that the ACPI device exists,
that every module loads and unloads, and that the kernel logs no oops, warning
or lockup.

The emulated SMC holds six keys and has no `#KEY` count or key enumeration, so
probe always fails with `-5`. `applesmc_t2` retries `#KEY` for about 30 seconds
first. The test covers module loading on the real kernel, ACPI binding, the
probe failure path and unload. It does not cover the T2 MMIO transport, the
key set, the sysfs attributes or fan control, which need the hardware.

`kbuild-dir` defaults to `src/` before 7.3 and `src-macsmc/` from 7.3. A
directory with several modules loads its modules by retrying until no new
module loads, so a module loaded before its dependency logs `Unknown symbol`
once.

| Kernel | Modules | Result |
|---|---|---|
| 7.0.14-17-pve | `applesmc_t2` from `src/` | pass; probe fails with `-5` after the `#KEY` retries |
| 7.3.8-1-pve | `macsmc_core`, `macsmc_acpi`, `macsmc_hwmon` from `src-macsmc/` | pass; `macsmc_acpi` probe fails with `-5`, so `macsmc_hwmon` never binds and the local remove patch does not run |

## Target machine

These need a T2 Mac running Proxmox. The values recorded so far come from
`Macmini8,1` on 7.0.14, including the kernel upgrade, build failure and
rollback cases. On 7.3.8-1-pve, install, first load, telemetry and the fan
cases have run on the same machine. `On a 7.3 kernel` lists what
differs there.

### Install and module resolution

    scripts/install.sh
    scripts/verify.sh

`verify.sh` must report the module under `updates/dkms/`, a vermagic matching
the running kernel, a version matching this checkout's `dkms.conf`, the stock module still in `kernel/drivers/hwmon/` and not
archived by DKMS, and the blacklist in place. Once the module is loaded it also
reports the ACPI device. It exits non-zero otherwise.

### First load

Record the state before loading:

    uname -r
    dkms status
    modinfo applesmc_t2
    modprobe --show-depends applesmc_t2
    sensors

Then:

    modprobe -r applesmc 2>/dev/null
    modprobe applesmc_t2
    dmesg | tail -100
    dmesg | grep -iE 'apple|smc|fan'

The probe must succeed. Watch for SMC read errors, ACPI errors, timeouts and
any hang. Write no fan value during this test.

Two messages are expected and are not faults: taint flag `E` from the untrusted
DKMS signing key, and the kernel's `hwmon_device_register() is deprecated`
notice. `docs/INTERFACE.md` covers both under `Kernel log at load`.

### Read-only telemetry

    sensors
    dirname $(grep -l '^applesmc$' /sys/class/hwmon/hwmon*/device/name)

Identify each exposed device and check values for plausibility: impossible
temperatures, zero or negative RPM where inappropriate, implausibly high RPM,
repeated SMC errors. Enumerate by name, not by hwmon number, which changes
between boots. `docs/INTERFACE.md` covers the sysfs layout.

### Firmware fan control under load

With `fan1_manual` at 0, apply sustained CPU load and watch `fan1_input` and
the temperature keys. The SMC must raise the fan and lower it again when the
load ends. On `Macmini8,1` the fan moved from about 1700 RPM into the mid 3000
RPM range.

The firmware thermal path is the default operating mode, so this case covers
how the module runs unless something deliberately takes the fan over.

### Fan interface

Record Apple's own values before changing anything: fan count, current RPM,
minimum, maximum, target, and the manual-control state. Do not begin with
maximum RPM, and confirm automatic control can be restored before changing a
target.

Delay before reading back a value just written. `fan1_manual` read in the same
command list as its write returns the previous value, which reads as the write
having been discarded. Two seconds is enough.

Not every fan key accepts a write. On `Macmini8,1` the SMC rejects `fan1_min`
with `write_smc_mmio(11 F0Mn) failed: 134` while accepting `fan1_manual` and
`fan1_output`, so test each attribute rather than assuming the set is uniform.

Attribute names depend on the kernel version, as `docs/UPSTREAM.md` records.
Read the names present rather than assuming a set.

### Manual mode restored on unload

Engage manual mode, set a target well above idle, then unload and reload the
module. `fan1_manual` must read 0 afterward and the fan must fall back to its
idle speed.

This case exists because the driver as shipped by t2linux leaves the manual
flag set: the SMC keeps it until something clears it, so an unloaded driver
would leave the fan pinned at its last target. The local patch in `patches/`
clears it during remove. The fan holds the raised target for as long as the
module stays unloaded, which is correct - nothing is loaded to change it.

### Kernel upgrade

    apt update && apt full-upgrade

DKMS must build against the new headers during the kernel package's
configuration. After rebooting into the new kernel, `scripts/verify.sh` must
pass and the SMC must probe. The previous kernel must still work when booted.

### Build failure

Use an installed kernel that is not the running or default one. Append a call
to an undefined function to the staged source under `/usr/src/applesmc-t2-<ver>/`,
run `dkms remove -m applesmc-t2 -v <ver> -k <kver>`, then
`apt install --reinstall proxmox-kernel-<kver>`. Expected:

- `/etc/kernel/postinst.d/dkms exited with return code 1` and a non-zero apt
  exit.
- `dpkg -l` shows the kernel package `iF`, and the initrd mtime is unchanged.
- `scripts/uninstall.sh` then `dpkg --configure -a` returns the package to `ii`
  and regenerates the initrd.
- The host boots its default kernel. Reinstall with a clean source afterward.

### Rollback

    scripts/uninstall.sh

It must report each loaded module as unloaded. The fan attributes disappear
with the module, so to confirm the fan fell back to firmware control, reload
the module before any fan controller starts: `fan1_manual` must read 0 and
`fan1_input` sit near the firmware target. An open attribute file does not hold
the module, so it does not trigger the busy warning. Then reboot
and confirm the host matches its original state: the stock module
resolves from `kernel/drivers/hwmon/`, and it fails probe as it does without
this package:

    applesmc applesmc.768: probe with driver applesmc failed with error -5

Rollback must not need a kernel or Proxmox reinstall. A userspace fan
controller that drives the module loses its attributes at the unload and fails
to start after the reboot; the fan stays under firmware control.

### On a 7.3 kernel

The cases above apply with these differences:

- `verify.sh` reports `macsmc_core`, `macsmc_acpi` and `macsmc_hwmon`. Load
  with `modprobe -a macsmc_acpi macsmc_hwmon`, then confirm
  `/sys/module/macsmc_hwmon/parameters/fan_control` reads `N` before a
  read-only test: a file from another package can set it.
- Locate the hwmon device by `hwmon*/name` reading `macsmc_hwmon`, not by
  `device/name`.
- Temperatures come from the driver's key table. Compare the labeled keys
  against the 7.0 readings recorded for the same machine.
- Fan writes need `fan_control=1`. Without it, a write to `fanN_target` must
  fail with `EOPNOTSUPP`. With it, `fanN_min` and `fanN_max` are accepted, a
  value outside them or 1 fails with `EINVAL`, and 0 returns the fan to
  firmware control at once, `fanN_target` reading the firmware target.
- Restore on unload: with a target set, unload `macsmc_hwmon`. The fan must
  return to firmware control, which shows as `fanN_target` following the
  firmware target again after reload. No attribute reports the mode directly.
