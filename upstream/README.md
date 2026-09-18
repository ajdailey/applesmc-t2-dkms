# Vendored upstream inputs

`src/applesmc.c` is generated from these files. Do not edit either by hand.

| Path | Contents |
|---|---|
| `linux/applesmc.c` | `drivers/hwmon/applesmc.c` at the pinned Linux tag |
| `patches/` | The t2linux AppleSMC series, verbatim and unrenumbered |
| `pinned.env` | The revisions both scripts read |
| `SHA256SUMS` | Checksums of the two above, checked before generation |

Regenerate with `scripts/generate-source.sh`, which checks `SHA256SUMS` first
and exits non-zero on a mismatch. Refresh from upstream with
`scripts/update-upstream.sh`.

The patches keep their t2linux filenames so a refreshed series can be compared
name for name. This repository's own patches are in `../patches/`, applied
after this series. Revisions, the required subset and the refresh procedure are
in `../docs/UPSTREAM.md`.
