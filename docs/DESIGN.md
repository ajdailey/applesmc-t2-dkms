# Design

The package delivers T2 SMC support as out-of-tree kernel modules built by
DKMS against whatever Proxmox kernel is installed: `applesmc_t2` before 7.3,
the macsmc set from 7.3. `Installed files` below
lists what the package owns and what it leaves to the kernel packages.

## Why DKMS

The t2linux AppleSMC series modifies `drivers/hwmon/applesmc.c` and nothing
else, and the resulting module references only exported kernel symbols, so an
external module is possible and DKMS rebuilds it on each kernel upgrade. The
same holds for the five macsmc files built from 7.3: they build as external
modules against stock 7.3 headers, and the t2linux changes to built-in code
stay out. The
alternative, a patched Proxmox kernel, would make this project responsible for
the kernel package.

`AUTOINSTALL="yes"` in `dkms.conf` rebuilds the module when a new kernel is
configured. `proxmox-default-headers` must stay installed, since DKMS needs
headers matching the new kernel at that point.

## Module sets by kernel

DKMS sources `dkms.conf` as bash with `${kernelver}` set to the kernel it is
building for. The file branches on it:

| `${kernelver}` | `BUILT_MODULE_NAME[]` | `BUILT_MODULE_LOCATION[]` | `MAKE` passes |
|---|---|---|---|
| matches `^([0-6]\.\|7\.[0-2]\.)` | `applesmc_t2` | `src` | `SRC=src` |
| anything else | `macsmc-core`, `macsmc-acpi`, `macsmc-hwmon` | `src-macsmc` | `SRC=src-macsmc` |

One registered package therefore covers both lines, and `apt full-upgrade`
across the 7.3 boundary needs no reinstall: `dkms autoinstall` builds whichever
set the new kernel needs. There is no `BUILD_EXCLUSIVE_KERNEL`; the two
branches together cover every kernel, so a kernel that breaks the macsmc build
fails its package configuration (`Failure behavior`). `is_macsmc_kernel` in
`scripts/lib.sh` repeats the regular expression for the helper scripts, so a
change to the split goes into both files.

The 7.3 headers need `libdw.so.1` at build time (`docs/UPSTREAM.md`).
`scripts/install.sh` refuses to install without it on any kernel, because the
first 7.3 build runs unattended inside a kernel package's configuration.

`src-macsmc/Makefile` prepends `-I$(src)/include` to `LINUXINCLUDE`. The 7.3
headers ship the Apple Silicon `include/linux/mfd/macsmc.h`, which would
otherwise win over the patched copy.

Every module carries `PACKAGE_VERSION` from `dkms.conf` as its `modinfo`
version. The top-level `Makefile` reads it and passes it to kbuild, and each
Kbuild file force-includes `module-version.h`, which defines the `.modinfo`
entry without any include, so the generated sources and their include order
stay unchanged. A build that does not pass the version, such as
`scripts/qemu-test.sh`, produces modules with no version.

## Module naming

The module is built as `applesmc_t2`, not `applesmc`. `src/Makefile` renames it
through kbuild:

    obj-m += applesmc_t2.o
    applesmc_t2-y := applesmc.o

DKMS searches the kernel tree for an installed module matching
`DEST_MODULE_NAME`. With a matching module present, `dkms install` fails:

    Module /lib/modules/<kver>/kernel/drivers/hwmon/applesmc.ko already installed
    (unversioned module), override by specifying --force

and `--force` moves that file into
`/var/lib/dkms/applesmc-t2/original_module/`, restoring it on removal. The
in-tree `applesmc.ko` belongs to `proxmox-kernel-<version>-signed`, so that
path would take a Proxmox-owned file out of the kernel tree for as long as the
module is installed. Renaming avoids the collision: DKMS finds nothing to
archive and the stock file is never touched.

The macsmc modules keep their t2linux names. Their in-tree counterparts depend
on `ARCH_APPLE`, so no x86 kernel package ships a module DKMS could archive.
`scripts/verify.sh` fails if `original_module/` exists either way.

The rename does not reach userspace. The `name` attribute is the string literal
`applesmc` in the driver, so `sensors` reports the chip as `applesmc-acpi-0`
either way. The rename changes the module filename, the `lsmod` entry, and the
prefix on `pr_*` log lines, which becomes `applesmc_t2`.

## Stock module override

| Mechanism | Effect |
|---|---|
| `DEST_MODULE_LOCATION[0]="/updates"` | Installs to `updates/dkms/`, which `depmod` searches ahead of `kernel/` |
| `conf/modprobe.d/applesmc-t2.conf` | Blacklists `applesmc`, so the DMI alias loads only `applesmc_t2` before 7.3, and nothing from 7.3 |

The blacklist applies on both lines. From 7.3 `macsmc_acpi` loads through the
`acpi*:APP0001:*` alias instead, and the stock module, still built as
`SENSORS_APPLESMC=m`, would otherwise load on its DMI alias and probe the
legacy ports. Before 7.3 both modules carry the same DMI aliases, so without the blacklist a modalias
request would load both. The blacklist stops the stock module from loading and
logging its probe failure on every boot. It does not stop an explicit `modprobe
applesmc`.

With the rename in place, the blacklist decides which driver binds. The
`updates/` location is where DKMS installs a module, not a tiebreak against the
stock one.

`depmod` prints no warning when two modules of the same name exist in one tree,
so `scripts/verify.sh` reports the resolved path rather than assuming it.

## Installed files

| Path | Owner | Removed by |
|---|---|---|
| `/usr/src/applesmc-t2-<version>/` | this package | `scripts/uninstall.sh` |
| `/var/lib/dkms/applesmc-t2/` | DKMS | `dkms remove --all` |
| `/lib/modules/<kver>/updates/dkms/applesmc_t2.ko`, before 7.3 | DKMS | `dkms remove --all` |
| `/lib/modules/<kver>/updates/dkms/macsmc-{core,acpi,hwmon}.ko`, from 7.3 | DKMS | `dkms remove --all` |
| `/etc/modprobe.d/applesmc-t2.conf` | this package | `scripts/uninstall.sh` |
| `/lib/modules/<kver>/kernel/drivers/hwmon/applesmc.ko` | `proxmox-kernel-*` | never |

After `scripts/uninstall.sh` and a reboot, the host is in its original state:
the stock module loads, fails probe with `-EIO` on T2 hardware, and no Apple
hwmon device appears.

## Failure behavior

A build that fails against a new kernel fails the `proxmox-kernel-<kver>`
postinst. `/etc/kernel/postinst.d/dkms` exits 1 after DKMS reports:

    Autoinstall on <kver> failed for module(s) applesmc-t2(10).
    Error! One or more modules failed to install during autoinstall.

- `run-parts` stops at that hook, so `initramfs-tools` and the boot-loader
  update do not run: the new kernel has no initramfs and no boot entry.
- dpkg leaves `proxmox-kernel-<kver>` half-configured (`iF`), and every later
  apt run reports the error until it is resolved.
- The host keeps booting the previous kernel, whose modules are untouched.

Recovery: run `scripts/uninstall.sh`, then `dpkg --configure -a`, which
completes the kernel's configuration without this package. Install a release
that builds against the kernel afterward.

Measured in a container with the real `proxmox-kernel-7.3.8-1-pve` package and
deliberately broken macsmc source, and on `Macmini8,1` with
`proxmox-kernel-7.0.14-33-pve-signed` and broken `src/applesmc.c`, where the
host booted its default kernel afterward. A 7.3 or later kernel fails the same way if
`libdw.so.1` is missing. The headers package runs no DKMS hook.

## Upgrade path

    apt full-upgrade
        -> proxmox-kernel-<new> and proxmox-headers-<new> install
        -> the proxmox-kernel-<new> postinst runs /etc/kernel/postinst.d/dkms:
           dkms autoinstall builds the module set for <new> against its headers
        -> /lib/modules/<new>/updates/dkms/applesmc_t2.ko         (before 7.3)
           /lib/modules/<new>/updates/dkms/macsmc-*.ko            (7.3 and later)
        -> reboot into the new kernel

DKMS runs `depmod` after installing, but skips it when
`/lib/modules/<kver>/modules.dep` is absent, on the assumption that the kernel
image is not installed. It prints `Running depmod... done.` in both cases, so
that line does not prove `depmod` ran. `scripts/verify.sh` checks the resolved
path instead.

## Source generation

`src/applesmc.c` and `src-macsmc/` are generated by
`scripts/generate-source.sh` from pinned upstream bases, the t2linux series and
the local patches in `patches/` and `patches-macsmc/`, and committed. DKMS
compiles the committed files, so a patch conflict surfaces when
the series is refreshed rather than during a kernel upgrade on the hypervisor.

DKMS can apply patches itself through `PATCH[]`. That would avoid committing
generated source and move patch application to the moment a new kernel is
installed, which is the wrong place for it to fail. `docs/UPSTREAM.md` covers
the pinning and refresh procedure.

## Other packagings of this driver

`arrjay/applesmc-dkms` builds the same driver under the stock name `applesmc`
into `/kernel/drivers/hwmon`, and vendors the source as a single file without a
recorded upstream revision. This package installs under a separate name
instead, for the reason given under `Module naming`.

The `MCMrARM/mbp2018-etc` sources predate the current t2linux series and need
hand-patching for kernel API changes. A build from them produces a module for
one kernel version rather than a package that rebuilds on upgrade.

