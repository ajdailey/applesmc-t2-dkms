# Sysfs interface

The driver exposes one hwmon device carrying the fan and temperature
attributes, plus a raw key interface. Attribute names and counts depend on the
model and the kernel version.

## Locating the device

The driver attaches its sysfs nodes to the ACPI device, not to the hwmon class
device, so the name file is `device/name` and there is no `hwmon*/name`. Locate
the directory by name rather than by hwmon number, which depends on probe
order:

    dirname $(grep -l '^applesmc$' /sys/class/hwmon/hwmon*/device/name)

Enumeration is logged at load, here from `Macmini8,1` on 7.0.14-17-pve. Counts
and key names vary by model:

    applesmc_t2: key=653 fan=1 temp=31 index=31 acc=0 lux=0 kbd=0

## Attributes

| Attribute | Access | SMC key | Meaning |
|---|---|---|---|
| `fan1_input` | read | `F0Ac` | Current speed in RPM |
| `fan1_min` | read, write | `F0Mn` | Minimum speed. The driver accepts a write, the SMC may reject it |
| `fan1_max` | read | `F0Mx` | Maximum speed |
| `fan1_safe` | read | `F0Sf` | Safe speed |
| `fan1_output` | read, write | `F0Tg` | Target speed |
| `fan1_manual` | read, write | `F0Md` | 0 leaves the fan under firmware control |
| `fan1_label` | read | `F0ID` | Position string, empty on `Macmini8,1` |
| `tempN_input` | read | varies | Temperature in millidegrees Celsius |
| `tempN_label` | read | varies | The SMC key, such as `TC0P` or `TPCD` |
| `key_at_index` | read, write | - | Selects the key the other `key_at_index_*` nodes report |
| `key_count`, `key_at_index_*` | read | - | Raw key inspection. Key data has no write path |
| `battery_charge_limit` | read, write | `BCLM` | Inert on a desktop Mac |

Allow a short delay before reading back a value just written. `fan1_manual`
read immediately after a write returns the previous value, and reads correctly
after about two seconds.

Observed on `Macmini8,1`, not T2 behavior in general:

- The SMC rejects a write to `fan1_min`: `write_smc_mmio(11 F0Mn) failed: 134`,
  returned to the caller as `EIO`.
- `fan1_safe` reads 0 and `fan1_label` is empty, so neither carries a usable
  value.
- A key the SMC enumerates with a `T` prefix is reported as a temperature
  whether or not it measures one, and absent sensors read `-127000`. `TC7C` and
  `TC8C` are absent cores on a 6-core part, and `TA0V` does not read as a
  credible temperature.

## Stable fan interface

Userspace may rely on the following on kernels before 7.3, from package 0.1.0.
A change to any row is a breaking change to this package. `N` counts from 1.
Verified on `Macmini8,1` except where a row says otherwise.

| Item | Contract |
|---|---|
| Location | The ACPI device directory, `/sys/bus/acpi/devices/APP0001:00`. It is the same directory as `hwmon*/device` for the hwmon device whose `device/name` is `applesmc` |
| `fanN_manual` | `1` takes manual control and `0` returns the fan to firmware control. The driver writes only the low bit, so `2` selects firmware control. Defaults to 0 at boot |
| `fanN_output` | Target speed in RPM, read and write. While `fanN_manual` is 0 the firmware sets its own target and overwrites a written value |
| Target range | The driver rejects a `fanN_output` value of 16384 or more with `EINVAL` and does not clamp to `fanN_min` or `fanN_max`. The caller must clamp |
| `fanN_input` | Current speed in RPM, read only |
| `fanN_min`, `fanN_max` | Firmware minimum and maximum speed in RPM. Read them; do not write `fanN_min`. The driver exposes a write, the SMC on `Macmini8,1` rejects it with `EIO`, and whether another model accepts and retains the value is unverified |
| Unload | A clean unload clears the manual flag on every fan. A panic or power loss does not, and the SMC keeps the last manual target |

The package does not build for kernels from 7.3, as `docs/UPSTREAM.md`
records, and this table does not apply to them.

## Fan control

Leave `fan1_manual` at 0. Apple's firmware then manages the fan and the module
reports telemetry alongside it. Firmware control was verified under sustained
CPU load on `Macmini8,1`: the SMC raised the fan from about 1700 RPM into the
mid 3000 RPM range and returned it afterward.

For a custom curve, `fan1_manual` and `fan1_output` are the control path, and a
userspace controller such as T2FanRD drives them.

Writing a fan value makes the caller responsible for restoring automatic
control. `applesmc_remove` clears the manual flag on a clean unload, a local
patch recorded in `docs/UPSTREAM.md`, after which the firmware resumes setting
its own target and `fan1_output` changes without anything writing it. A panic
or a power loss runs no teardown, and the SMC keeps the last manual target
across the reboot that follows. Whether the SMC reverts on a warm reboot is
unverified.

## Kernel log at load

Two messages are expected:

    applesmc_t2: module verification failed: signature and/or required key missing - tainting kernel
    applesmc APP0001:00: hwmon_device_register() is deprecated.

DKMS signs the module with a key it generates, which the kernel does not trust
unless it is enrolled through MOK, so loading sets taint flag `E`. The
deprecation notice refers to the legacy hwmon registration the driver uses.
