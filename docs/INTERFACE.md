# Sysfs interface

The package builds a different driver for each kernel line, and the two expose
different sysfs interfaces:

| Kernel | Driver | hwmon name file | Attribute directory | Fan control |
|---|---|---|---|---|
| Before 7.3 | `applesmc_t2` | `hwmon*/device/name` reads `applesmc` | `/sys/bus/acpi/devices/APP0001:00` | `fanN_manual` plus `fanN_output` |
| 7.3 and later | `macsmc_hwmon`, on `macsmc_core` and `macsmc_acpi` | `hwmon*/name` reads `macsmc_hwmon` | `/sys/class/hwmon/hwmonN` | `fanN_target`, with `fan_control=1` |

Attribute counts depend on the model. Locate the device by name, never by hwmon
number, which depends on probe order. The sections up to `Kernel log at load`
cover the driver before 7.3; `Linux 7.3 and later` covers the macsmc driver.

## Locating the device

Before 7.3 the driver attaches its sysfs nodes to the ACPI device, not to the
hwmon class device, so the name file is `device/name` and there is no
`hwmon*/name`:

    dirname $(grep -l '^applesmc$' /sys/class/hwmon/hwmon*/device/name)

Enumeration is logged at load, here from `Macmini8,1` on 7.0.14-17-pve. Counts
and key names vary by model:

    applesmc_t2: key=653 fan=1 temp=31 index=31 acc=0 lux=0 kbd=0

## Attributes

Before 7.3:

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

This table does not apply from 7.3, where the package builds the macsmc
driver. `Linux 7.3 and later` covers its interface.

## Fan control

Before 7.3, leave `fan1_manual` at 0. Apple's firmware then manages the fan and the module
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

Before 7.3, two messages are expected:

    applesmc_t2: module verification failed: signature and/or required key missing - tainting kernel
    applesmc APP0001:00: hwmon_device_register() is deprecated.

DKMS signs the module with a key it generates, which the kernel does not trust
unless it is enrolled through MOK, so loading sets taint flag `E`. The
deprecation notice refers to the legacy hwmon registration the driver uses.

## Linux 7.3 and later

This section is read from the driver source at the pinned t2linux revision.
Probe, telemetry, fan writes and the unload restore are verified on
`Macmini8,1` under 7.3.8-1-pve. Resume is not.

Observed on `Macmini8,1`, 7.3.8-1-pve, idle:

- 20 `temp`, 36 `power` and 7 `curr` channels, and one fan with `fan1_input`,
  `fan1_label`, `fan1_min`, `fan1_max` and `fan1_target`. `fan1_input` read
  1696 to 1698 RPM against a target of 1700.
- `TC0F`, `CPU PECI Die Filtered`, read 67.4 C while `coretemp` reported a
  package temperature of 40 to 47 C. `TA0V`, the ambient virtual sensor, read
  12.6 C. Whether either is a scaling defect is unverified.

### Locating the macsmc device

`macsmc_acpi` binds the `APP0001` ACPI device and `macsmc_core` registers the
SMC as an MFD device. Its `macsmc-hwmon` cell carries the modalias
`platform:macsmc-hwmon`, so udev loads `macsmc_hwmon`, which registers a
standard hwmon device:

    dirname $(grep -l '^macsmc_hwmon$' /sys/class/hwmon/hwmon*/name)

The attributes are in that directory. Nothing is exposed under
`/sys/bus/acpi/devices/APP0001:00`.

### macsmc_hwmon attributes

`N` counts from 1 and the SMC fan number from 0, so `fan1_input` reads `F0Ac`.

| Attribute | Access | SMC key | Meaning |
|---|---|---|---|
| `fanN_input` | read | `F<n>Ac` | Current speed in RPM |
| `fanN_min` | read | `F<n>Mn` | Minimum speed in RPM |
| `fanN_max` | read | `F<n>Mx` | Maximum speed in RPM |
| `fanN_target` | read; write with `fan_control=1` | `F<n>Tg` | Target speed in RPM |
| `fanN_label` | read | `F<n>ID` | Bytes 4 to 15 of `F<n>ID`, or `Fan <n>` (counted from 0) when the key is absent |
| `tempN_input`, `tempN_label` | read | fixed table | Temperature in millidegrees Celsius. Only keys in the driver's table that the SMC has; the label names the sensor and key, such as `Ambient Cooked Temperature (TA0P)` |
| `powerN_*`, `currN_*`, `inN_*` | read | fixed tables | Power in microwatts, current in milliamperes, voltage in millivolts, each with a label |

Against the driver before 7.3:

| Before 7.3 | 7.3 and later |
|---|---|
| `fanN_output` | `fanN_target` |
| `fanN_manual` | No attribute. A target write enters manual mode and a write of 0 leaves it |
| `fanN_min`, writable | `fanN_min`, read only |
| `fanN_safe`, `key_*`, `battery_charge_limit` | Not exposed |
| Every enumerated `T` key as `tempN` | Only keys in the driver's table |

### Fan control opt-in

`fanN_target` accepts a write only while the `macsmc_hwmon` parameter
`fan_control` is set. The package leaves it off, so a default install is
telemetry only. To opt in, add a file under `/etc/modprobe.d/` containing:

    options macsmc_hwmon fan_control=1

then reload `macsmc_hwmon` or reboot. The parameter is declared unsafe: passing
it with any value, `fan_control=0` included, logs `Setting dangerous option
fan_control - tainting kernel` and sets taint flag `U`. Measured on 7.3.8-1-pve.
Another package's file under `/etc/modprobe.d/` can set the parameter, so read
it back before a test that must not write.

Read `/sys/module/macsmc_hwmon/parameters/fan_control` (`Y` or `N`) to learn
whether writes are enabled. The file mode of `fanN_target` does not tell:
t2linux patch 9004 makes it 0644 whenever a mode key exists for the fan, and a
write with the parameter off returns `EOPNOTSUPP`. The parameter is also
writable at runtime and takes effect at the next target write. A fan without an `F<n>Md`
key, on an SMC without the `FS! ` bitmask key, has a read-only `fanN_target`.

### Fan interface on 7.3 and later

From source, verified on `Macmini8,1` under 7.3.8-1-pve except the
re-entry and resume rows. `N` counts from 1.

| Item | Behavior |
|---|---|
| Location | The hwmon directory whose `name` is `macsmc_hwmon` |
| Enter manual control | Write a target in [`fanN_min`, `fanN_max`]; both bounds are inclusive and read from the SMC on every write. If the driver holds the fan in firmware mode, it first writes 1 to `F<n>Md`, or sets bit `n` of `FS! ` on models without per-fan mode keys, then writes `F<n>Tg` |
| Return to firmware control | Write 0. If the driver holds the fan in manual mode, it writes 0 to the mode key; otherwise the write does nothing |
| Other values | `EINVAL` |
| Readback | `fanN_target` reads `F<n>Tg` live: the written target in manual mode, the firmware's own target otherwise. No attribute reports the mode, and `F<n>Md` is not exposed |
| Re-entering manual control | The driver keeps its own manual flag and writes the mode key only when that flag is clear. If `fanN_target` reads back different from the value written, the SMC has left manual mode without the driver: write 0, then the target |
| Unload | A local patch writes 0 to every fan's mode key, or clears every fan's bit of `FS! `, in the remove callback. A panic or power loss runs no remove callback |
| Resume | The driver writes 1 to the mode key of each fan it holds in manual mode. Models using `FS! ` are not re-asserted |

### Kernel log on 7.3 and later

The first module to load logs `module verification failed: signature and/or
required key missing - tainting kernel`, for the reason given under `Kernel log
at load`; the kernel prints it once per boot. A successful probe logs the key
count, here from `Macmini8,1`:

    macsmc-acpi APP0001:00: Successfully Initialized (653 keys First key: #KEY (0x234b4559) Last key: pmFC (0x706d4643))

When `fan_control` is passed, the unsafe-parameter notice above follows.
`macsmc_hwmon` uses the current hwmon registration, so no deprecation notice
appears.
