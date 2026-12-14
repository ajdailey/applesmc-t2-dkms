# applesmc-t2-dkms

T2 AppleSMC hardware enablement for stock kernels. The driver ships as a DKMS
module and rebuilds against each new kernel, with an initial focus on Proxmox
VE running on T2 Macs.

The in-tree `applesmc` driver reaches the SMC through legacy I/O ports. T2 Macs
expose the SMC over MMIO instead, so the in-tree probe fails and no Apple hwmon
or fan interface appears:

    applesmc applesmc.768: probe with driver applesmc failed with error -5
    applesmc: driver init failed (ret=-5)!

This package carries the t2linux T2 SMC drivers as external modules and
blacklists the stock module, so no file owned by a Proxmox kernel package is
modified:

| Kernel | Modules | Source |
|---|---|---|
| Before 7.3 | `applesmc_t2` | the t2linux AppleSMC patch series, which adds the MMIO key interface and T2 fan support |
| 7.3 and later | `macsmc_core`, `macsmc_acpi`, `macsmc_hwmon` | the t2linux macsmc stack, without its changes to built-in kernel code |

DKMS selects the set per kernel, so an installed package needs no reinstall
across the 7.3 boundary.

## Scope

The project delivers T2 SMC support as an external kernel module on an
otherwise stock kernel. Out of scope: replacing or maintaining a kernel, a
fan-control daemon, a thermal-management policy, and T2 hardware support beyond
AppleSMC.

    Stock Linux or Proxmox kernel
              |
              v
       applesmc-t2 DKMS module
              |
              v
           Apple T2 SMC
           /          \
          v            v
      telemetry    fan controls
          |             |
       sensors      optional userspace
                    fan controller

The module exposes the SMC interfaces for telemetry and, where the model
supports it, manual fan control. A userspace controller such as T2FanRD is one
way to drive a custom curve; nothing here requires one.

## Supported hardware

Apple Mac mini 2018 (`Macmini8,1`, Core i7-8700B) on Proxmox VE 9.2. The
driver's DMI whitelist matches Apple systems broadly, so other T2 Macs may
work. None is tested here, and `Macmini8,1` results do not generalize.

The packaging is not Proxmox-specific. Any distribution shipping DKMS and
matching kernel headers can build it; the container helper scripts fetch
Proxmox headers and default to Proxmox kernel versions.

## Status

Before 7.3, verified on `Macmini8,1`, Proxmox VE 9.2, kernel `7.0.14-17-pve`,
module version 0.1.0:

| Behavior | State |
|---|---|
| SMC probe over MMIO | verified |
| Temperature telemetry | verified, 31 keys |
| Fan RPM telemetry | verified |
| Firmware automatic fan control | verified under sustained CPU load |
| Manual target RPM control | verified |
| Fan control returned to firmware on module unload | verified |

From 7.3 the macsmc modules build against `proxmox-headers-7.3.8-1-pve` with
no driver warnings. On `Macmini8,1` under 7.3.8-1-pve, DKMS builds and installs
them, `macsmc_acpi` probes the SMC over MMIO, and `macsmc_hwmon` reports
temperature, power, current and fan speed. Target RPM control with
`fan_control=1`, the release to firmware control and the restore on unload are
verified on the same machine. Restore after suspend is unverified.

Install, kernel upgrade including the crossing to 7.3, build failure and
rollback are verified in a container against real Proxmox kernel and headers
packages. A kernel upgrade to 7.0.14-33-pve, a build failure inside that
kernel's postinst with its recovery, and rollback are verified on
`Macmini8,1`. The modules build against these kernels:

| Kernel | Headers | Compiler | Result |
|---|---|---|---|
| 7.0.14-33-pve | `proxmox-headers-7.0.14-33-pve` 7.0.14-33 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.14-17-pve | `proxmox-headers-7.0.14-17-pve` 7.0.14-17 | gcc 14.2.0 (Debian 14.2.0-19) | builds, no driver warnings |
| 7.0.14-16-pve | `proxmox-headers-7.0.14-16-pve` 7.0.14-16 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.0-31-generic | `linux-headers-7.0.0-31-generic` | gcc 13.3.0 | builds, no driver warnings |
| 7.3.8-1-pve | `proxmox-headers-7.3.8-1-pve` 7.3.8-1 | gcc 14.2.0 | macsmc set builds, no driver warnings |

Not validated: a live upgrade across 7.3 on hardware, and any T2 Mac other
than `Macmini8,1`.

## Supported kernels

| Kernel | Module set | Tested |
|---|---|---|
| Before 7.3 | `applesmc_t2` | On hardware with 7.0.14 |
| 7.3 and later, no upper bound | macsmc | On hardware with 7.3.8 |

Linux 7.3 removes the ACPI driver interface the AppleSMC series binds through,
so `dkms.conf` switches to the macsmc set there. A later kernel that breaks the
macsmc build fails its DKMS build and boots with the stock module and no SMC
support. `docs/UPSTREAM.md` covers the 7.3 changes.

## Prerequisites

- `dkms`
- `proxmox-default-headers`, so matching headers follow each kernel upgrade
- `build-essential`
- `libdw1t64`, which Linux 7.3 headers need at build time. `scripts/install.sh`
  refuses without it on any kernel

With Secure Boot and kernel lockdown disabled, a locally built module loads
unsigned. DKMS signs the module with a key it generates; with Secure Boot
enabled, enroll that key through MOK before the module loads.

## Install

    sudo scripts/install.sh

It stages the source under `/usr/src/applesmc-t2-<version>`, registers and
builds it with DKMS, installs `/etc/modprobe.d/applesmc-t2.conf`, and verifies
the result. It does not load anything. To load without rebooting, before 7.3:

    sudo modprobe -r applesmc
    sudo modprobe applesmc_t2

From 7.3:

    sudo modprobe -a macsmc_acpi macsmc_hwmon

It refuses while any version of the package is registered; run
`scripts/uninstall.sh` first, which removes every version.

## Verify

    scripts/verify.sh [kernel-release]

Reports the DKMS status, the resolved path, vermagic and version of each module
in the kernel's set, that the stock
module is in the kernel tree and has not been archived by DKMS, that the
blacklist is in place, and the ACPI device when the module is loaded. Exits
non-zero if any of those is wrong.

## Sensors and fan control

Once loaded, the driver exposes one hwmon device with fan and temperature
attributes. Locate it by name rather than by hwmon number, which depends on
probe order:

    dirname $(grep -l '^applesmc$' /sys/class/hwmon/hwmon*/device/name)   # before 7.3
    dirname $(grep -l '^macsmc_hwmon$' /sys/class/hwmon/hwmon*/name)      # 7.3 and later

Fans start under Apple's firmware control on both lines. Before 7.3,
`fan1_manual` and `fan1_output` are always writable. From 7.3, `fanN_target`
accepts a write only with `options macsmc_hwmon fan_control=1`, which the
package does not set and which taints the kernel. `docs/INTERFACE.md`
documents both interfaces, the model-specific observations and the kernel
messages expected at load.

## Kernel upgrades

`apt full-upgrade` installs a new kernel and its headers, and DKMS builds the
module set for that kernel during the kernel package's configuration, including
the switch to the macsmc set at 7.3. No manual step is needed.
This path is verified on hardware for an upgrade within 7.0 and in a container
for the crossing to 7.3.

If the build fails against a new kernel, the kernel package's configuration
fails: that kernel gets no initramfs and no boot entry, apt reports the error
on every run, and the host keeps booting the previous kernel. Recover with
`sudo scripts/uninstall.sh` followed by `sudo dpkg --configure -a`.
`docs/DESIGN.md` has the detail.

## Uninstall

    sudo scripts/uninstall.sh

Unloads the loaded module set, which returns the fans to firmware control and
cuts off any fan controller driving them. Then removes every registered
version, the staged sources and the blacklist, and confirms the stock module
resolves again and no module of either set remains. A busy module stays loaded
until reboot, with a warning. After a reboot the host behaves as it did before
installation, including the stock driver's probe failure.

## Known limitations

- The fan interface differs between the two lines: `fanN_output` and
  `fanN_manual` before 7.3, `fanN_target` from 7.3, in a different sysfs
  directory. A fan controller configured on one line needs reconfiguring on
  the other.
- The AppleSMC series carries a battery charge limiter, which has no effect on
  a desktop Mac.

## Layout

| Path | Contents |
|---|---|
| `src/applesmc.c` | Generated driver source, before 7.3. Do not edit |
| `src/Makefile` | Kbuild file that renames the module to `applesmc_t2` |
| `src/module-version.h`, `src-macsmc/module-version.h` | Package version as module info, force-included by each Kbuild file |
| `src-macsmc/` | Generated macsmc sources and headers, 7.3 and later, plus their Kbuild file. Do not edit the sources |
| `upstream/` | Pinned Linux base files, the t2linux patch series for both sets, checksums |
| `patches/`, `patches-macsmc/` | Local patches, applied after the t2linux series of each set |
| `scripts/` | Install, uninstall, verify, source generation, build and lifecycle tests |
| `conf/modprobe.d/` | The blacklist installed to `/etc/modprobe.d` |
| `docs/` | Interface reference, design, upstream tracking, testing |

## Development

    scripts/test-build.sh                 # build against installed headers
    scripts/container-build.sh [kver]     # build against Proxmox headers, in docker
    scripts/container-test.sh [old] [new] [7.3] # install, upgrade, 7.3 crossing, failure, rollback
    scripts/qemu-test.sh [kver] [kbuild-dir] # load and unload on the real kernel in QEMU
    scripts/generate-source.sh            # regenerate src/ and src-macsmc/
    scripts/update-upstream.sh [commit]   # refresh the vendored upstream

The container scripts need docker and network access. `docs/TESTING.md`
describes what each covers.

## License

GPL-2.0-only, matching `drivers/hwmon/applesmc.c` and the t2linux patch series.
See `LICENSE`. The macsmc sources are dual-licensed GPL-2.0-only or MIT, as
their SPDX identifiers state.

`src/applesmc.c` derives from the in-tree Linux driver, copyright Nicolas
Boichat, Henrik Rydberg and Paul Pawlowski, with the T2 support patches from
`t2linux/linux-t2-patches` by Paul Pawlowski, Aun-Ali Zaidi and Orlando
Chamberlain. The macsmc sources are by the Asahi Linux contributors, James
Calligeros and Atharva Tiwari, with T2 support from t2linux. The copyright
headers and the SPDX identifiers are carried through unchanged. `docs/UPSTREAM.md` records the pinned revisions.
