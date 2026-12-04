## Summary

Replaces the prebuilt `vendor.mediatek.hardware.mtkpower@1.0-service` with the
**LineageOS no-op stub** `vendor.mediatek.hardware.mtkpower@1.2-service.stub`
already present in `hardware/mediatek` (`hidl/mtkpower/1.2/default/`) — the
same approach blossom uses.

### The bug

On this ROM the 1.0 power HAL burns ~96% of one core, forever, from boot
(`top` shows it pinned at the top; thread `waitRsploop` from
`libpowerhal.so`'s mini-symtab). That library is MIUI powerd glue: it opens a
**client/server abstract socket `@com.mediatek.powerhald`** (visible in
`/proc/net/unix` as a listening SOCK_STREAM with zero clients) and spins
waiting for a MIUI-side peer that does not exist on LineageOS. The spin is
silent — pure userspace, no binder traffic, no perfmgr fds.

Evidence trail:

- `waitRsploop` busy loop confirmed via `/proc/<pid>/task/*/syscall` =
  `running`, wchan 0, no blocking fds.
- Killing the service hard-freezes the phone: framework binder clients block
  on the dead-but-registered interface, screen-off crashes, watchdog.
  (Verified live on device.)
- `persist.vendor.powerhal.enable=0` does not stop the spin.
- `compatibility_matrix.xml` declares mtkpower **`optional="false"`** (lines
  ~244–255), so the HAL cannot simply be dropped — and the manifest keeps
  advertising 1.2.

### Why the stub

The stub from `hardware/mediatek` registers the **same `IMtkPower` /
`IMtkPerf` interfaces as no-ops**, so:

- `compatibility_matrix.xml` stays satisfied — **no VINTF changes needed**
  (matrix and manifest are untouched in this PR).
- `power-default.xml` (AIDL v2 fragment) stays as-is — nothing collides with
  it; the stub even forwards `MTKPOWER_HINT_AUDIO_POWER` to the AIDL HAL when
  present.
- No spin: every HAL call returns immediately.
- Killed-service freeze becomes impossible in practice: the interfaces stay
  registered.

This is strictly better than shipping an example service or killing the old
one (both were tested on device; both fail for the reasons above).

### Changes

- `device.mk`: add `vendor.mediatek.hardware.mtkpower@1.2-service.stub` to
  the existing `# Power` `PRODUCT_PACKAGES` block (the `@1.2` interface lib
  is already listed there).
- `proprietary-files.txt`: drop the 1.0 service binary and its 2 init rcs
  (they are removed from the blobs repo in the companion PR).
- `sepolicy/vendor/file_contexts`: label the stub binary
  `mtk_hal_power_exec` — the exec type of the old 1.0 service (domain
  `mtk_hal_power` from `device_mediatek_sepolicy_vndr`), proven able to serve
  the mtkpower HAL on this platform.

### Companion PR

https://github.com/Jagatg/proprietary_android_device_xiaomi_ice/pull/<fill-after-opening>
(drop-only: removes the 1.0 service binary + its 2 rcs from
`ice-vendor.mk`; interface libs and `power-default.xml` are kept).

## Verification

- On-device diagnosis: spin confirmed via top/proc, clientless
  `@com.mediatek.powerhald` socket in `/proc/net/unix`, kill-freeze
  reproduced, `persist.vendor.powerhal.enable=0` no-op.
- Stub builds from `hardware/mediatek` `hidl/mtkpower/1.2/default` with no
  extra deps beyond the already-shipped `@1.0/@1.1/@1.2` interface libs.
- Approach identical to blossom's tree (no-op stub, own rc, `class hal`).
