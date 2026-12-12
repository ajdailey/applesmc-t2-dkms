# Testing

Four tests run on a development host without Apple hardware or Proxmox. The
rest run on the target machine.

## Development host

| Script | Covers | Needs |
|---|---|---|
| `scripts/test-build.sh [kver]` | Compiles in the working tree against installed headers and fails on any diagnostic from the driver | make, gcc, headers |
| `scripts/container-build.sh [kver]` | Compiles against a Proxmox kernel's headers with the compiler Proxmox used | docker, network |
| `scripts/container-test.sh [old] [new] [excluded]` | The DKMS lifecycle: install, kernel upgrade, excluded kernel, build failure, rollback | docker, network |
| `scripts/qemu-test.sh [kver] [kbuild-dir]` | Boots the Proxmox kernel in QEMU and loads, binds and unloads the modules against an emulated SMC | docker, network, `/dev/kvm` for speed |

`scripts/test-build.sh` treats a compiler diagnostic naming `applesmc.c` as a
failure. The kbuild notes about pahole and about the compiler differing from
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
| The stock `applesmc.ko` is byte-identical before and after | `dkms install --force` moves a same-named in-tree module into `/var/lib/dkms/<pkg>/original_module/`, taking a Proxmox-owned file out of the kernel tree |
| `dkms autoinstall` builds and installs for a newly added kernel | The kernel-upgrade path is an acceptance criterion, not an assumption |
| The previous kernel still verifies after the upgrade | A rebuild for a new kernel must not disturb an existing one |
| `dkms autoinstall` for a kernel outside `BUILD_EXCLUSIVE_KERNEL` exits 0 and installs nothing, and `scripts/install.sh` refuses it | A 7.3 kernel cannot build this source; the skip must not fail the kernel package's configuration |
| A source that cannot compile installs nothing | A failed build must leave the host booting a stock kernel |
| Rollback removes the module, the blacklist and the DKMS state | Removal has to return the host to stock behavior without a kernel reinstall |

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

A `kbuild-dir` other than `src/` loads its modules by retrying until no new
module loads, so a module loaded before its dependency logs `Unknown symbol`
once.

| Kernel | Modules | Result |
|---|---|---|
| 7.0.14-17-pve | `applesmc_t2` from `src/` | pass; probe fails with `-5` after the `#KEY` retries |

## Target machine

These need a T2 Mac running Proxmox. The values recorded so far come from
`Macmini8,1`.

### Install and module resolution

    scripts/install.sh
    scripts/verify.sh

`verify.sh` must report the module under `updates/dkms/`, a vermagic matching
the running kernel, the stock module still in `kernel/drivers/hwmon/` and not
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

### Rollback

    scripts/uninstall.sh

Then reboot and confirm the host matches its original state: the stock module
resolves from `kernel/drivers/hwmon/`, and it fails probe as it does without
this package:

    applesmc applesmc.768: probe with driver applesmc failed with error -5

Rollback must not need a kernel or Proxmox reinstall.
