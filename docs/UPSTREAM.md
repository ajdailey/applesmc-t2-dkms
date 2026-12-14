# Upstream sources and local divergence

`scripts/generate-source.sh` produces both generated source sets. Do not edit
either. `upstream/SHA256SUMS` pins the inputs.

| Output | Kernels | Inputs |
|---|---|---|
| `src/applesmc.c` | before 7.3 | Linux `drivers/hwmon/applesmc.c` plus the t2linux AppleSMC series, from `upstream/linux/` and `upstream/patches/` |
| `src-macsmc/` | 7.3 and later | Linux 7.3 macsmc files plus the t2linux macsmc series, from `upstream/macsmc/` |

## Pinned revisions

| Input | Revision |
|---|---|
| Linux `drivers/hwmon/applesmc.c` | `v7.2.15` |
| t2linux `linux-t2-patches` | `7214248ed18659d576cc3a7feda20329d1eefc6f` (2026-09-23) |
| t2linux kernel base | 7.2.3, from that repository's `version` file |
| Linux `macsmc-hwmon.c`, `include/linux/mfd/macsmc.h` | `v7.3.6` |
| t2linux `linux-t2-patches`, macsmc set | `b0de84161e5e39c1eaa8b32d63c6fe82f97e9db0` (KVER 7.3.6) |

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

All nine applesmc patches modify `drivers/hwmon/applesmc.c` and no other file.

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

## macsmc patch series

t2linux moved T2 SMC support to a macsmc driver stack for 7.3. The package
builds five files from it as three external modules:

| File | Origin |
|---|---|
| `drivers/mfd/macsmc-core.c` | New in 3001; 3003 to 3006 add MFD cells, 3014 the key ioctl |
| `drivers/platform/x86/macsmc-acpi.c` | New in 3002 |
| `drivers/hwmon/macsmc-hwmon.c` | v7.3.6 plus 3012, 3013 and 9004 |
| `include/linux/mfd/macsmc.h` | v7.3.6 plus 3001 and 3014 |
| `include/uapi/linux/macsmc.h` | New in 3014 |

`upstream/macsmc/patches/` holds every patch at the pin that touches one of
these files: 3001 to 3006, 3012 to 3014, and 9004. `MACSMC_FILES` in
`upstream/pinned.env` lists the files, and `scripts/generate-source.sh` applies
only their hunks with `git apply --include`. The other hunks change built-in
kernel code, Kconfig or drivers this package does not ship. 3003 to 3006 add
MFD cells for watchdog, light sensor, accelerometer and keyboard backlight
drivers that are not built; they are carried to keep the built files identical
to t2linux.

9004 makes `fanN_target` mode 0644 whether or not `fan_control` is set.
`docs/INTERFACE.md` covers what that means for a caller.

The rest of the t2linux macsmc stack modifies built-in code (`arch/x86`,
`drivers/rtc`, `drivers/acpi`, `security`) and stays out of this package. None
of the five files references `has_apple_t2_chip`, the flag those patches add.

## Local modifications

The t2linux patches are vendored verbatim. One local patch per set is applied
after the series:

| Patch | Reason |
|---|---|
| `patches/0001-applesmc-restore-automatic-fan-control-on-remove.patch` | `applesmc_remove` does not clear the manual fan flag. Unloading the module with a fan in manual mode leaves the SMC holding that target with no driver able to change it. |
| `patches-macsmc/0001-macsmc-hwmon-restore-automatic-fan-control-on-remove.patch` | `macsmc_hwmon` has no remove callback, with the same result. The patch adds one that writes 0 to each fan's mode key, or clears each fan's bit of `FS! `, on x86. Verified on `Macmini8,1` under 7.3.8-1-pve: unloaded at a 4400 RPM target, the fan returns to the firmware's 1700 RPM target. |

Local patches live in `patches/` and `patches-macsmc/` rather than under
`upstream/`, which `scripts/update-upstream.sh` empties on every refresh.

Everything else in this repository is build and packaging glue: `Makefile`,
`src/Makefile`, `src-macsmc/Makefile`, `dkms.conf`, `scripts/`, and
`conf/modprobe.d/applesmc-t2.conf`.

The module is built as `applesmc_t2` rather than `applesmc`. That is a kbuild
rename in `src/Makefile`, not a source change. `docs/DESIGN.md` covers why.

## Refreshing the vendored sources

    scripts/update-upstream.sh [t2linux-commit]

It re-fetches both sets and regenerates `src/` and `src-macsmc/`:

- applesmc: the base file at `LINUX_TAG` and the series at `T2_COMMIT`. No
  later t2linux commit carries this series, so the pin does not move.
- macsmc: the base files at `MACSMC_LINUX_TAG` and the patches touching
  `MACSMC_FILES` at the given commit, default `MACSMC_T2_COMMIT`. The commit
  is recorded in `upstream/pinned.env`.

It rewrites `upstream/SHA256SUMS`. Review the result with `git diff` and run
`scripts/container-build.sh` for a kernel of each line before committing.

When t2linux moves the macsmc set to a newer kernel base, `MACSMC_LINUX_TAG`
must move with it. The script warns when the two disagree. A new patch that
touches one of the five files is picked up automatically and shows in the
diff; a new file the modules need goes into `MACSMC_FILES` by hand.

## Kernel compatibility

`dkms.conf` selects the module set from the kernel release DKMS is building
for:

| Kernel | Module set | Source | Fan attribute names |
|---|---|---|---|
| Before 7.3 | `applesmc_t2` | `src/` | `fanX_output`, `fanX_manual` |
| 7.3 and later, no upper bound | `macsmc_core`, `macsmc_acpi`, `macsmc_hwmon` | `src-macsmc/` | `fanX_target` |

The applesmc series cannot serve 7.3:

- Linux 7.3-rc1 converts `applesmc.c` to `hwmon_device_register_with_info`,
  which removes the legacy show and store functions the series patches and
  renames the fan sysfs attributes. All seven required patches fail against
  it.
- Linux 7.3 removes `struct acpi_driver` and `acpi_bus_register_driver`, which
  the series binds through (patch 3003). The generated module fails to compile
  against `proxmox-headers-7.3.8-1-pve`.

The macsmc set has no upper bound. A later kernel that breaks its build fails
that kernel's DKMS build, and that kernel boots with the stock module and no
SMC support; other kernels keep their modules.

Proxmox 7.3.8 builds `SENSORS_APPLESMC=m` and neither `MFD_MACSMC` nor
`SENSORS_MACSMC_HWMON`, which depend on `ARCH_APPLE`, so no in-tree module
shares a name with the macsmc set.

Linux 7.3 headers run `scripts/gendwarfksyms` during a module build. It links
`libdw.so.1`, and `proxmox-headers-7.3.8-1-pve` does not depend on the package
that provides it. Without `libdw1t64` the build fails with `error while
loading shared libraries: libdw.so.1` (measured).

## Known gaps against mainline

Two mainline fixes to `applesmc.c` landed after 7.2 and are therefore absent
from `applesmc_t2`:

| Fix | Effect |
|---|---|
| `smp_load_acquire` / `smp_store_release` on `cache->valid` | Closes a data race where a lockless reader can see the valid flag before the cache contents it guards |
| Cached fan position labels in `smcreg.fan_positions` | Supplies fan labels to the `hwmon_device_register_with_info` conversion |

Neither can be taken here. Both arrived alongside the 7.3 conversion, and the
t2linux series applies to a 7.2 base. The stock `applesmc.ko` on Proxmox
7.0.14-17-pve carries the same unfixed code, so this package is not a
regression against the module it supersedes. From 7.3 the package builds the
macsmc set instead, which does not contain `applesmc.c`.

## Versions tested

| Kernel | Headers package | Compiler | Result |
|---|---|---|---|
| 7.0.14-33-pve | `proxmox-headers-7.0.14-33-pve` 7.0.14-33 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.14-17-pve | `proxmox-headers-7.0.14-17-pve` 7.0.14-17 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.14-16-pve | `proxmox-headers-7.0.14-16-pve` | gcc 14.2.0 | builds, no driver warnings |
| 7.0.0-31-generic | `linux-headers-7.0.0-31-generic` | gcc 13.3.0 | builds, no driver warnings |
| 7.3.8-1-pve | `proxmox-headers-7.3.8-1-pve` 7.3.8-1 | gcc 14.2.0 | `src/` fails: `struct acpi_driver` is gone. `src-macsmc/` builds, no driver warnings |
