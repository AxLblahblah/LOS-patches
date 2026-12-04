# mtkpower stub PR package (for Jagatg's trees)

Two ready-to-paste draft PRs. Open **both**, cross-link the URLs, then edit
each body to replace `<fill-after-opening>` with the other PR's real URL.

| | Repo | Base | Compare from |
|---|---|---|---|
| PR 1 (device tree) | `Jagatg/android_device_xiaomi_ice` | `lineage-22.2` | `AxLblahblah:android_device_xiaomi_ice:vibe/mtkpower-stub-2e378a` |
| PR 2 (blobs repo) | `Jagatg/proprietary_android_device_xiaomi_ice` | `lineage-22.2` | `AxLblahblah:proprietary_android_device_xiaomi_ice:vibe/mtkpower-stub-2e378a` |

Compare URLs (open, then "Create pull request" → tick **Draft**):

- https://github.com/Jagatg/android_device_xiaomi_ice/compare/lineage-22.2...AxLblahblah:android_device_xiaomi_ice:vibe/mtkpower-stub-2e378a
- https://github.com/Jagatg/proprietary_android_device_xiaomi_ice/compare/lineage-22.2...AxLblahblah:proprietary_android_device_xiaomi_ice:vibe/mtkpower-stub-2e378a

## Files

- `PR_DEVICE_TITLE.txt` / `PR_DEVICE_BODY.md` — PR 1 (single commit `eaeb422`:
  stub in device.mk, 3 blob lines out of proprietary-files.txt, sepolicy label)
- `PR_BLOBS_TITLE.txt` / `PR_BLOBS_BODY.md` — PR 2 (single commit `0c811d4`:
  service binary + 2 rcs out of ice-vendor.mk; interface libs and
  `power-default.xml` stay)
- `0001-device-ice-Switch-power-HAL-to-the-mtkpower-1.2-no-op-stub.patch` —
  `git format-patch` of PR 1 (apply with `git am` in the device tree)
- `0002-ice-Drop-the-spinning-mtkpower-1.0-HAL-blobs.patch` —
  `git format-patch` of PR 2 (apply with `git am` in the blobs tree)

## Approach (why the stub)

`vendor.mediatek.hardware.mtkpower@1.0-service` busy-spins ~96% of one core
forever on LineageOS (libpowerhal `waitRsploop` polling the clientless
abstract socket `@com.mediatek.powerhald`). It can neither be killed (binder
freeze) nor dropped (compat matrix `optional="false"`), so we swap in the
LineageOS **no-op stub** from `hardware/mediatek`
(`hidl/mtkpower/1.2/default/`) — the same thing blossom ships. It registers
`IMtkPower`/`IMtkPerf` as no-ops, so the existing manifest, compatibility
matrix and AIDL `power-default.xml` fragment are all left untouched.
