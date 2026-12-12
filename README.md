# applesmc-t2-dkms

T2 AppleSMC hardware enablement for stock kernels. The driver ships as a DKMS
module and rebuilds against each new kernel, with an initial focus on Proxmox
VE running on T2 Macs.

The in-tree `applesmc` driver reaches the SMC through legacy I/O ports. T2 Macs
expose the SMC over MMIO instead, so the in-tree probe fails and no Apple hwmon
or fan interface appears:

    applesmc applesmc.768: probe with driver applesmc failed with error -5
    applesmc: driver init failed (ret=-5)!

This package carries the t2linux AppleSMC patch series, which adds the MMIO key
interface and T2 fan support. It builds as `applesmc_t2` and blacklists the
stock module, so no file owned by a Proxmox kernel package is modified.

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

Verified on `Macmini8,1`, Proxmox VE 9.2, kernel `7.0.14-17-pve`, module
version 0.1.0:

| Behavior | State |
|---|---|
| SMC probe over MMIO | verified |
| Temperature telemetry | verified, 31 keys |
| Fan RPM telemetry | verified |
| Firmware automatic fan control | verified under sustained CPU load |
| Manual target RPM control | verified |
| Fan control returned to firmware on module unload | verified |

Install, kernel upgrade, build failure and rollback are verified in a container
against real Proxmox headers, and the module builds against these kernels:

| Kernel | Headers | Compiler | Result |
|---|---|---|---|
| 7.0.14-33-pve | `proxmox-headers-7.0.14-33-pve` 7.0.14-33 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.14-17-pve | `proxmox-headers-7.0.14-17-pve` 7.0.14-17 | gcc 14.2.0 (Debian 14.2.0-19) | builds, no driver warnings |
| 7.0.14-16-pve | `proxmox-headers-7.0.14-16-pve` 7.0.14-16 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.0-31-generic | `linux-headers-7.0.0-31-generic` | gcc 13.3.0 | builds, no driver warnings |

Not validated: an automatic DKMS rebuild across a live Proxmox kernel upgrade,
and any T2 Mac other than `Macmini8,1`.

## Supported kernels

Kernels before 7.3. Linux 7.3 removes the ACPI driver interface the patch
series binds through, and `dkms.conf` sets `BUILD_EXCLUSIVE_KERNEL` so DKMS
skips 7.3 and later rather than failing the build. On such a kernel the stock
module loads and no SMC support is available. `docs/UPSTREAM.md` covers the
7.3 changes.

## Prerequisites

- `dkms`
- `proxmox-default-headers`, so matching headers follow each kernel upgrade
- `build-essential`

With Secure Boot and kernel lockdown disabled, a locally built module loads
unsigned. DKMS signs the module with a key it generates; with Secure Boot
enabled, enroll that key through MOK before the module loads.

## Install

    sudo scripts/install.sh

It stages the source under `/usr/src/applesmc-t2-<version>`, registers and
builds it with DKMS, installs `/etc/modprobe.d/applesmc-t2.conf`, and verifies
the result. It does not load the module. To load it without rebooting:

    sudo modprobe -r applesmc
    sudo modprobe applesmc_t2

## Verify

    scripts/verify.sh [kernel-release]

Reports the DKMS status, the resolved module path, the vermagic, that the stock
module is in the kernel tree and has not been archived by DKMS, that the
blacklist is in place, and the ACPI device when the module is loaded. Exits
non-zero if any of those is wrong.

## Sensors and fan control

Once loaded, the driver exposes one hwmon device with fan and temperature
attributes. Locate it by name rather than by hwmon number, which depends on
probe order:

    dirname $(grep -l '^applesmc$' /sys/class/hwmon/hwmon*/device/name)

`fan1_manual` defaults to 0, which leaves the fan under Apple's firmware
control. `docs/INTERFACE.md` documents every attribute, the model-specific
observations, the fan control path and the kernel messages expected at load.

## Kernel upgrades

`apt full-upgrade` installs a new kernel and its headers, and DKMS rebuilds the
module during the kernel package's configuration. No manual step is needed.
This path is verified in a container against real Proxmox headers, not across a
live kernel upgrade on hardware.

If the build fails against a new kernel, DKMS reports the failure, nothing is
installed for that kernel, and it boots normally with the stock module and no
SMC support. Other kernels keep their working module. A 7.3 or later kernel
gets the same result without a build attempt.

## Uninstall

    sudo scripts/uninstall.sh

Removes the DKMS registration, the staged source and the blacklist, then
confirms the stock module resolves again. After a reboot the host behaves as it
did before installation, including the stock driver's probe failure.

## Known limitations

- Linux 7.3 reworks `applesmc.c` onto `hwmon_device_register_with_info`, and
  the t2linux series does not apply to it. A Proxmox kernel based on 7.3 needs
  a rebased series from t2linux, and the fan sysfs attributes are renamed.
  `docs/UPSTREAM.md` has the detail.
- The series carries a battery charge limiter, which has no effect on a desktop
  Mac.

## Layout

| Path | Contents |
|---|---|
| `src/applesmc.c` | Generated driver source. Do not edit |
| `src/Makefile` | Kbuild file that renames the module to `applesmc_t2` |
| `upstream/` | Pinned Linux base file, the t2linux patch series, checksums |
| `patches/` | Local patches, applied after the t2linux series |
| `scripts/` | Install, uninstall, verify, source generation, build and lifecycle tests |
| `conf/modprobe.d/` | The blacklist installed to `/etc/modprobe.d` |
| `docs/` | Interface reference, design, upstream tracking, testing |

## Development

    scripts/test-build.sh                 # build against installed headers
    scripts/container-build.sh [kver]     # build against Proxmox headers, in docker
    scripts/container-test.sh [old] [new] [excluded] # install, upgrade, skip, failure, rollback
    scripts/qemu-test.sh [kver] [kbuild-dir] # load and unload on the real kernel in QEMU
    scripts/generate-source.sh            # regenerate src/applesmc.c
    scripts/update-upstream.sh [commit]   # refresh the vendored upstream

The container scripts need docker and network access. `docs/TESTING.md`
describes what each covers.

## License

GPL-2.0-only, matching `drivers/hwmon/applesmc.c` and the t2linux patch series.
See `LICENSE`.

`src/applesmc.c` derives from the in-tree Linux driver, copyright Nicolas
Boichat, Henrik Rydberg and Paul Pawlowski, with the T2 support patches from
`t2linux/linux-t2-patches` by Paul Pawlowski, Aun-Ali Zaidi and Orlando
Chamberlain. The copyright headers and the SPDX identifier are carried through
unchanged. `docs/UPSTREAM.md` records the pinned revisions.
