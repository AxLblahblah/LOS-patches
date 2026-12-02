# LOS-patches (Redmi A1+ / `ice`)

Fix modules for **LineageOS 22.2 unofficial (by Jagatg)** on the Redmi A1+ (`ice`, MT6761).

## ice Fixpack v1.9 — `ice_fixpack_v1.9.zip`

Flashable Magisk/Kitsune module. Fixes four ROM bugs:

| Bug | Fix in module |
|---|---|
| `vendor.mediatek.hardware.mtkpower@1.0-service` busy-spins ~1 core forever (orphaned MIUI powerd IPC server — listens on `@com.mediatek.powerhald`, no client ever connects on LOS) | Quarantine: `renice 19` + `taskset` to CPU3, applied at every boot (`service.sh` job 1). Real fix (tree-side): replace with 32-bit no-op stub like blossom's `mtkpower@1.2-service.stub` |
| `/system/bin/vtservice` restart loop every ~5 s (`libhidltransport.so` not found — A12 prebuilt vs A15) | `stop vtservice` after boot + sepolicy rule for `ctl.stop` |
| `vendor.drm-widevine-hal-1-4` linker loop every ~1 s (`android.hardware.drm@1.0.so` not shipped; then 1.1–1.4 + `libprotobuf-cpp-lite-3.9.1.so` missing; then `execute` denied on magic-mounted libs) | Ships all 5 drm HIDL interface libs, plus the **genuine stock A12** `libprotobuf-cpp-lite-3.9.1.so` (from Jagatg's stock dump — the ROM's A15 protobuf lacks `InternalSerializeWithCachedSizesToArray` which `libwvhidl.so` needs), into `vendor/lib/`, plus sepolicy allows for `hal_drm_widevine` on `system_file` (read/open/getattr/map/**execute**) |
| zram/swap sometimes comes up 0 KB | Rescue job: sets `disksize` (960 MiB), `mkswap`, `swapon` if `SwapTotal=0` 40 s after boot |
| Fingerprint not detected (Redmi A1+ HAS a rear sensor): ROM is missing `android.hardware.biometrics.fingerprint@2.1-service` + its interface lib (dropped from Jagatg's proprietary tree; stock dump has them) | Ships the HAL binary, `android.hardware.biometrics.fingerprint@2.1.so`, an init `.rc` (always starts `vendor.fps_hal`, no hwname condition), and the `android.hardware.fingerprint` feature xml; `post-fs-data.sh` relabels the HAL binary to `hal_fingerprint_default_exec`; sepolicy allows `hal_fingerprint` on the magic-mounted interface lib |

Note on mtkpower: the binary also serves `android.hardware.power@1.3::IPower` (the device's only framework power HAL — see `hardware/power/service/main/service.cpp` in the MTK opensource tree), so replacing it with a stub is NOT safe; quarantine (renice 19 + CPU3 pin) stays the module-side mitigation.

Separately (on-device, not in module): `pm disable-user --user 0 com.mediatek.telephony` stops the `MtkTelephonyAssist` `NoSuchMethodError: getDataEnabledSettings()` crash loop that killed `com.android.phone` (calls/radio broken).

`com.android.phone` `SecurityException: SELinux denied for service` crash (CarrierConfigLoader → `carrier_config` service) is fixed in-module: the ROM labels `carrier_config` as `radio_service` and the `phone` domain lacked `service_manager add`.

### Install
Kitsune/Magisk app → Install from storage → `ice_fixpack_v1.9.zip` → reboot.

### Verify after reboot
```
cat /data/local/tmp/ice_fixpack.log          # all 4 jobs logged
adb logcat -d | grep -c 'CANNOT LINK'        # expect 0 (or stale pre-flash hits)
free                                         # expect Swap ~937 MB
adb shell ps -A | grep widevine              # HAL process alive
adb shell su -c 'lshal | grep -i drm'        # IDrmFactory/widevine registered
adb shell ps -A | grep com.android.phone     # no crash loop
```
NOTE: `dumpsys media.drm` is NOT a valid check on Android 15 — the `media.drm`
binder service no longer exists; the framework's `DrmHal` talks to the DRM HALs
directly (AIDL first, HIDL fallback). Test Widevine with a DRM-info app instead.

### Source
`module/` contains the unpacked module; the zip is built from it.
