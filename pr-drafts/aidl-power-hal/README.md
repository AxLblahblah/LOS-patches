# PR drafts: replace spinning mtkpower HAL with AOSP AIDL power HAL

Two companion PRs for Jagatg's trees (branch name: vibe/aidl-power-hal-2e378a):

1. `0001/0002-*-device-*.patch` -> Jagatg/android_device_xiaomi_ice (base: lineage-22.2)
2. blobs patch -> Jagatg/proprietary_android_device_xiaomi_ice

Commit 1 (both repos): add AOSP `android.hardware.power-service.example` (AIDL),
remove stale AIDL v2 `power-default.xml` VINTF fragment.
Commit 2 (both repos): retire mtkpower service entirely + make it optional in
compatibility_matrix.xml + drop manifest declaration.

Evidence: libpowerhal.so waitRsploop busy-spin at ~96% of one core,
orphaned abstract socket @com.mediatek.powerhald (server with no clients
on LOS), killing the service freezes the phone (binder waiters).
