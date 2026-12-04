## Summary

Companion to the device-tree PR
(https://github.com/Jagatg/android_device_xiaomi_ice/pull/<fill-after-opening>):
removes the prebuilt `vendor.mediatek.hardware.mtkpower@1.0-service` blobs and
switches the device to the LineageOS **no-op stub**
(`vendor.mediatek.hardware.mtkpower@1.2-service.stub`, built from
`hardware/mediatek` `hidl/mtkpower/1.2/default`).

### Why

The prebuilt 1.0 service's `libpowerhal.so` busy-spins ~96% of one core
forever on LineageOS: its `waitRsploop` worker polls the abstract server
socket `@com.mediatek.powerhald`, which has no clients here (it is MIUI
powerd IPC glue). Killing it freezes the system (framework clients block on
the registered interface; the compat matrix declares mtkpower
`optional="false"`). The stub registers the same interfaces as no-ops, which
keeps VINTF satisfied with **zero manifest/matrix changes** — this is exactly
the blossom approach.

### Removed here

- `vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service`
- `vendor/etc/init/vendor.mediatek.hardware.mtkpower@1.0-init.rc`
- `vendor/etc/init/vendor.mediatek.hardware.mtkpower@1.0-service.rc`
- the matching `ice-vendor.mk` entries

### Kept (intentionally)

- `vendor/lib/vendor.mediatek.hardware.mtkpower@1.0/1.1/1.2.so` and
  `vendor/lib/hw/...mtkpower@1.2-impl.so` — interface/impl libraries still
  referenced by the stub and vendor clients.
- `vendor/etc/vintf/manifest/power-default.xml` — pre-existing AIDL v2
  fragment, harmless and unchanged under the stub.

## Verification

- On-device: spin confirmed (top, `/proc/*/task/*/syscall` = running,
  clientless `@com.mediatek.powerhald` in `/proc/net/unix`), kill-freeze
  reproduced, quarantine (renice+taskset) only masks ~1 core — the stub
  eliminates it.
