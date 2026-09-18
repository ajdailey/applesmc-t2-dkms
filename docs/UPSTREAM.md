# Upstream sources and local divergence

`scripts/generate-source.sh` produces `src/applesmc.c` from the pinned Linux
`drivers/hwmon/applesmc.c` and the t2linux AppleSMC patch series. Do not edit
it. `upstream/SHA256SUMS` pins the inputs.

## Pinned revisions

| Input | Revision |
|---|---|
| Linux `drivers/hwmon/applesmc.c` | `v7.2.3` |
| t2linux `linux-t2-patches` | `127c4f7c49bf2fa21a213380ac79acf5b323d3ef` (2026-09-18) |
| t2linux kernel base | 7.2.3, from that repository's `version` file |

`upstream/pinned.env` holds these values and is read by both
`scripts/generate-source.sh` and `scripts/update-upstream.sh`.

## Patch base selection

The series is generated against Linux 7.2.3 and applied here to the 7.2.3 file,
not to the file from the target kernel. `applesmc.c` is byte-identical between
v7.0.14 and v7.2.3 apart from the position of `MODULE_DEVICE_TABLE(dmi,
applesmc_whitelist)`, which mainline moved next to the table it exports. That
single difference rejects two of patch 3001's fifty hunks, so applying to a
7.0.14 base produces conflicts with no functional cause.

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

| Kernel base | Series applies | Fan attribute names |
|---|---|---|
| 7.0, 7.2 | Yes | `fanX_output`, `fanX_manual` |
| 7.3 and later | No | `fanX_target`, `pwmX_enable` |

Linux 7.3-rc1 converts `applesmc.c` to `hwmon_device_register_with_info`, which
removes the legacy show and store functions the series patches and renames the
fan sysfs attributes. All seven required patches fail against it.

When Proxmox ships a kernel based on 7.3 or later, take a rebased series from
t2linux rather than rebasing locally, and re-check the attribute names any fan
userspace reads.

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
regression against the module it supersedes. Both arrive when t2linux rebases
onto 7.3.

## Versions tested

| Kernel | Headers package | Compiler | Result |
|---|---|---|---|
| 7.0.14-17-pve | `proxmox-headers-7.0.14-17-pve` 7.0.14-17 | gcc 14.2.0 | builds, no driver warnings |
| 7.0.14-16-pve | `proxmox-headers-7.0.14-16-pve` | gcc 14.2.0 | builds, no driver warnings |
| 7.0.0-31-generic | `linux-headers-7.0.0-31-generic` | gcc 13.3.0 | builds, no driver warnings |
