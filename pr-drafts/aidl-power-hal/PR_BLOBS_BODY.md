## Companion to android_device_xiaomi_ice: drop spinning mtkpower HAL blobs + stale AIDL v2 power VINTF fragment

Removes from the ice vendor blobs what the device-tree PR stops shipping:

- `vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service` + its two init rcs — the MTK HIDL power HAL whose `libpowerhal.so` busy-spins one core forever on LineageOS (`waitRsploop` worker; MIUI's powerd IPC peer doesn't exist, its abstract server socket `@com.mediatek.powerhald` has no clients). Killing the process is not viable: system_server binder waiters block and the phone freezes/watches out.
- `vendor/etc/vintf/manifest/power-default.xml` — stale AIDL **v2** `IPower/default` fragment that collides at the same install path with the v5 fragment shipped by `android.hardware.power-service.example` (added in the device-tree PR).

`ice-vendor.mk` continuation lines verified after removal.

Device-tree companion PR: see companion PR (branch `vibe/aidl-power-hal-2e378a` in android_device_xiaomi_ice)
