# Vendored upstream inputs

`src/applesmc.c` and `src-macsmc/` are generated from these files. Do not edit
either side by hand.

| Path | Contents |
|---|---|
| `linux/applesmc.c` | `drivers/hwmon/applesmc.c` at the pinned Linux tag |
| `patches/` | The t2linux AppleSMC series, verbatim and unrenumbered |
| `macsmc/linux/` | `macsmc-hwmon.c` and `include/linux/mfd/macsmc.h` at the pinned Linux 7.3 tag, in their kernel tree paths |
| `macsmc/patches/` | Every t2linux patch at the macsmc pin that touches a built file, verbatim |
| `pinned.env` | The revisions both scripts read |
| `SHA256SUMS` | Checksums of the vendored files, checked before generation |

Regenerate with `scripts/generate-source.sh`, which checks `SHA256SUMS` first
and exits non-zero on a mismatch. Refresh from upstream with
`scripts/update-upstream.sh`.

The patches keep their t2linux filenames so a refreshed series can be compared
name for name. This repository's own patches are in `../patches/` and
`../patches-macsmc/`, applied after each series. Revisions, the required subset and the refresh procedure are
in `../docs/UPSTREAM.md`.
