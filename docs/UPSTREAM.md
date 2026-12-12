# Upstream sources and local divergence

`scripts/generate-source.sh` produces `src/applesmc.c` from the pinned Linux
`drivers/hwmon/applesmc.c` and the t2linux AppleSMC patch series. Do not edit
it. `upstream/SHA256SUMS` pins the inputs.

## Pinned revisions

| Input | Revision |
|---|---|
| Linux `drivers/hwmon/applesmc.c` | `v7.2.15` |
| t2linux `linux-t2-patches` | `7214248ed18659d576cc3a7feda20329d1eefc6f` (2026-09-23) |
| t2linux kernel base | 7.2.3, from that repository's `version` file |

`7214248` is the last t2linux commit that carries the applesmc series. It
rebases patch 3001 onto the 7.2.7 file without changing the `version` file, so
`scripts/update-upstream.sh` warns that 7.2.3 and `v7.2.15` disagree. The
warning is expected for this pin. `applesmc.c` is identical from v7.2.7 through
v7.2.15.

`upstream/pinned.env` holds these values and is read by both
`scripts/generate-source.sh` and `scripts/update-upstream.sh`.

## Patch base selection

The series is applied to the v7.2.15 file, not to the file from the target
kernel. `applesmc.c` in v7.2.15 differs from v7.0.14 in two places:

- `MODULE_DEVICE_TABLE(dmi, applesmc_whitelist)` sits next to the table it
  exports. This difference alone rejects two of patch 3001's fifty hunks
  against a 7.0.14 base.
- `applesmc_create_key_backlight` destroys its workqueue when
  `led_classdev_register` fails. Patch 3001 at the pinned commit expects this
  code.

Patch 3001 converts the same function to per-device state with the same error
path, so the generated `src/applesmc.c` is identical whichever 7.2 file the
pinned series applies to.

The generated module is compiled against the target kernel's headers, so the
base file's version affects only patch application.

## Patch series

All nine patches modify `drivers/hwmon/applesmc.c` and no other file.

| Patch | Effect | Required |
|---|---|---|
| 3001 | Moves the static driver state into per-device `struct applesmc_device` | Yes |
| 3002 | Makes the I/O port base address dynamic | Yes |
| 3003 | Binds the `APP0001` ACPI device instead of a fixed platform device | Yes |
| 3004 | Adds the key-interface wrappers the MMIO path plugs into | Yes |
| 3005 | Implements the MMIO SMC transport used by T2 | Yes |
| 3006 | Adds T2 fan support | Yes |
| 3007 | Adds iMacPro to `applesmc_whitelist` | No, `Macmini*` already matches |
| 3008 | Changes `applesmc_remove` to return `void` | Yes, required to compile |
| 3009 | Adds the battery charge limiter | No, desktop Mac |

3008 reads as a cleanup but is required: `acpi_driver.remove` returns `void` in
this kernel line, so building 3001 through 3006 alone fails with
`initialization of 'void (*)(struct acpi_device *)' from incompatible pointer
type`.

3007 and 3009 are inert on this hardware and are carried anyway. Keeping the
series identical to t2linux reduces the next refresh to a fetch.

## Local modifications

The t2linux patches are vendored verbatim. One local patch is applied after
them, from `patches/`:

| Patch | Reason |
|---|---|
| `0001-applesmc-restore-automatic-fan-control-on-remove.patch` | `applesmc_remove` does not clear the manual fan flag. Unloading the module with a fan in manual mode leaves the SMC holding that target with no driver able to change it. |

Local patches live in `patches/` rather than `upstream/patches/`, which
`scripts/update-upstream.sh` empties on every refresh.

Everything else in this repository is build and packaging glue: `Makefile`,
`src/Makefile`, `dkms.conf`, `scripts/`, and
`conf/modprobe.d/applesmc-t2.conf`.

The module is built as `applesmc_t2` rather than `applesmc`. That is a kbuild
rename in `src/Makefile`, not a source change. `docs/DESIGN.md` covers why.

## Refreshing the vendored sources

    scripts/update-upstream.sh [t2linux-commit]

It re-fetches the base file at `LINUX_TAG`, re-fetches the series at the given
commit, records the commit in `upstream/pinned.env`, rewrites
`upstream/SHA256SUMS`, and regenerates `src/applesmc.c`. Review the result with
`git diff` and run `scripts/test-build.sh` before committing.

When t2linux moves to a newer kernel base, `LINUX_TAG` must move with it. The
script warns when the two disagree.

## Kernel compatibility

| Kernel | Series applies to its `applesmc.c` | Generated module builds | Fan attribute names |
|---|---|---|---|
| 7.0, 7.2 | Yes | Yes | `fanX_output`, `fanX_manual` |
| 7.3 and later | No | No | `fanX_target`, `pwmX_enable` |

Two 7.3 changes break this package:

- Linux 7.3-rc1 converts `applesmc.c` to `hwmon_device_register_with_info`,
  which removes the legacy show and store functions the series patches and
  renames the fan sysfs attributes. All seven required patches fail against
  it.
- Linux 7.3 removes `struct acpi_driver` and `acpi_bus_register_driver`, which
  the series binds through (patch 3003). The generated module fails to compile
  against `proxmox-headers-7.3.8-1-pve`.

`BUILD_EXCLUSIVE_KERNEL` in `dkms.conf` limits DKMS to kernels before 7.3. On a
7.3 or later kernel, DKMS skips the module, `dkms autoinstall` exits 0, and the
kernel boots with the stock module and no SMC support. `scripts/install.sh`
refuses such a kernel before registering anything.

t2linux at `b0de841` (KVER 7.3.6) carries no applesmc series. Its T2 SMC
support for 7.3 is a macsmc driver stack (`mfd/macsmc-core`,
`platform/x86/macsmc-acpi`, `hwmon/macsmc-hwmon`) with further changes to
built-in code under `arch/x86`, `drivers/rtc`, `drivers/acpi` and `security`.
Whether its hwmon path builds as external modules against a stock kernel is
not yet assessed.

## Known gaps against mainline

Two mainline fixes to `applesmc.c` landed after 7.2 and are therefore absent
from the pinned base:

| Fix | Effect |
|---|---|
| `smp_load_acquire` / `smp_store_release` on `cache->valid` | Closes a data race where a lockless reader can see the valid flag before the cache contents it guards |
| Cached fan position labels in `smcreg.fan_positions` | Supplies fan labels to the `hwmon_device_register_with_info` conversion |

Neither can be taken here. Both arrived alongside the 7.3 conversion, and the
t2linux series applies to a 7.2 base. The stock `applesmc.ko` on Proxmox
7.0.14-17-pve carries the same unfixed code, so this package is not a
regression against the module it supersedes. Both are in mainline 7.3, which
this package does not build against.

## Versions tested

| Kernel | Headers package | Compiler | Result |
|---|---|---|---|
| 7.0.14-33-pve | `proxmox-headers-7.0.14-33-pve` 7.0.14-33 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.14-17-pve | `proxmox-headers-7.0.14-17-pve` 7.0.14-17 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.14-16-pve | `proxmox-headers-7.0.14-16-pve` | gcc 14.2.0 | builds, no driver warnings |
| 7.0.0-31-generic | `linux-headers-7.0.0-31-generic` | gcc 13.3.0 | builds, no driver warnings |
| 7.3.8-1-pve | `proxmox-headers-7.3.8-1-pve` 7.3.8-1 | gcc 14.2.0 | fails: `struct acpi_driver` is gone |
