# LOS-patches (Redmi A1+ / `ice`)

Fix modules for **LineageOS 22.2 unofficial (by Jagatg)** on the Redmi A1+ (`ice`, MT6761).

## ice Fixpack v2.6 — `ice_fixpack_v2.6.zip`

Flashable Magisk/Kitsune module. Fixes four ROM bugs:

| Bug | Fix in module |
|---|---|
| `vendor.mediatek.hardware.mtkpower@1.0-service` busy-spins ~1 core forever (orphaned MIUI powerd IPC server — listens on `@com.mediatek.powerhald`, no client ever connects on LOS) | Quarantine: `renice 19` + `taskset` to CPU3, applied at every boot (`service.sh` job 1). Real fix (tree-side): replace with 32-bit no-op stub like blossom's `mtkpower@1.2-service.stub` |
| `/system/bin/vtservice` restart loop every ~5 s (`libhidltransport.so` not found — A12 prebuilt vs A15) | `stop vtservice` after boot + sepolicy rule for `ctl.stop` |
| `vendor.drm-widevine-hal-1-4` linker loop every ~1 s (`android.hardware.drm@1.0.so` not shipped; then 1.1–1.4 + `libprotobuf-cpp-lite-3.9.1.so` missing; then `execute` denied on magic-mounted libs) | Ships all 5 drm HIDL interface libs, plus the **genuine stock A12** `libprotobuf-cpp-lite-3.9.1.so` (from Jagatg's stock dump — the ROM's A15 protobuf lacks `InternalSerializeWithCachedSizesToArray` which `libwvhidl.so` needs), into `vendor/lib/`, plus sepolicy allows for `hal_drm_widevine` on `system_file` (read/open/getattr/map/**execute**) |
| zram/swap sometimes comes up 0 KB | Rescue job: sets `disksize` (960 MiB), `mkswap`, `swapon` if `SwapTotal=0` 40 s after boot |
| Fingerprint not detected (Redmi A1+ HAS a rear sensor): ROM is missing `android.hardware.biometrics.fingerprint@2.1-service` + its interface lib (dropped from Jagatg's proprietary tree; stock dump has them) | Ships the HAL binary, `android.hardware.biometrics.fingerprint@2.1.so`, an init `.rc` (always starts `vendor.fps_hal`, no hwname condition), and the `android.hardware.fingerprint` feature xml; `post-fs-data.sh` relabels the HAL binary to `hal_fingerprint_default_exec`; sepolicy allows `hal_fingerprint` on the magic-mounted interface lib.
    Plus: the ROM's `config_biometric_sensors` framework resource is empty (no entry in Jagatg's device tree), so `AuthService` registers no sensors even with the HAL running — the module ships a non-static RRO (`fp_overlay.apk`, targets `android`, sets `config_biometric_sensors` = `0:2:15`) and zeroes the debug `biometric_virtual_enabled` toggles that make userdebug builds probe the nonexistent `IVirtualHal/virtual`.
    The overlay is **installed at runtime** from `service.sh` (`pm install` + `cmd overlay enable`, after `system_server` is up) — v2.0 shipped it as a boot-scanned overlay in `/vendor/overlay` and that **bootlooped the device**: a self-signed framework RRO present during early boot scan is unsafe, and a runtime install turns any overlay failure into a harmless no-op.
    The HAL itself is also **started from `service.sh`** (job 7): init never parses magic-mounted `/vendor/etc/init/*.rc` files — `init.svc.vendor.fps_hal` stayed empty on every boot — so the script waits for `/dev/silead_fp`, then launches the HAL with a `runcon u:r:hal_fingerprint_default:s0` transition (sepolicy rules added for the magisk→hal transition and the HAL's device/data access). Guards skip the launch if init ever does manage the service itself.
    v2.3 adds the missing sensor driver chain the ROM also dropped: the HAL loads its sensor via `hw_get_module_by_class`, so it needs `vendor/lib/hw/fingerprint.silead.default.so` + `vendor/lib/libsl_fp_impl.so` (from the stock dump; goodix chain needs the 2 MB `libgf_hal.so` and fpc needs A12-only `libhidltransport.so`, both skipped — the device is snow/silead). `service.sh` pre-creates `/data/vendor/silead/config`, `/data/silead/fp` and `/data/system/silead` (referenced by `libsl_fp_impl.so`), and sepolicy grants the HAL access to system_data_file/unlabeled dirs it may create in |

Note on mtkpower: the binary also serves `android.hardware.power@1.3::IPower` (the device's only framework power HAL — see `hardware/power/service/main/service.cpp` in the MTK opensource tree), so replacing it with a stub is NOT safe; quarantine (renice 19 + CPU3 pin) stays the module-side mitigation.

Separately (on-device, not in module): `pm disable-user --user 0 com.mediatek.telephony` stops the `MtkTelephonyAssist` `NoSuchMethodError: getDataEnabledSettings()` crash loop that killed `com.android.phone` (calls/radio broken).

`com.android.phone` `SecurityException: SELinux denied for service` crash (CarrierConfigLoader → `carrier_config` service) is fixed in-module: the ROM labels `carrier_config` as `radio_service` and the `phone` domain lacked `service_manager add`.

### Install
Kitsune/Magisk app → Install from storage → `ice_fixpack_v2.9.zip` → reboot.

v2.8 → v2.9:
- overlay hit the next gate: `INSTALL_FAILED_INTERNAL_ERROR: Overlay ... must target Q or later, or be signed with the platform certificate` — OverlayManagerService only accepts self-signed RROs that target API 29+. Relinked with `--target-sdk-version 29` while keeping `--min-sdk-version 23` (v1-only signing stays valid because the v1/v2 decision keys off minSdk, not targetSdk). All three constraints now hold simultaneously: min 23 (v1 sign ok), target 24+ (install ok), target 29+ (overlay ok).
- service.sh now dumps the registration logcat immediately after the HAL stays alive (the 90s diag was losing those lines to IVirtualHal buffer churn).

v2.7 → v2.8:
- HAL **is alive** with the silead-as-goodix swap (pid stable, `openHal` succeeded — if the hw module had failed, the process would exit with `No valid device`).
- overlay still failed: `failed verification of META-INF/CERT.SF: ... PKCS9 SMIMECapability attribute not supported` — openssl `cms -sign` adds an SMIMECapabilities authenticated attribute that Android's CMS parser rejects (jarsigner never emits it). Re-signed with `-nosmimecap`.
- `dumpsys biometric` shows no sensors because FingerprintService builds its sensor list once at boot from `config_biometric_sensors`, which only exists via the overlay. service.sh now soft-restarts system_server once, on the first boot where the overlay installs successfully, so FingerprintService rescans with the overlay active (one-time; skipped on subsequent boots).
- fp diag additionally greps registration evidence (`Registered android.hardware.biometrics.fingerprint` / `must be in VINTF` / `openHal HAL module ok`).

v3.0 → v3.1 (from the v3.0 boot log):
- Overlay installs now (`Success`, `installed=yes`), but sits disabled (`---` in `cmd overlay list`): the one-shot `cmd overlay enable` threw `SecurityException: commit failed` right after install. service.sh now inspects the overlay state every boot and, when the overlay is still disabled, dumps the logcat `idmap`/overlay-manager evidence into the module log so the actual idmap2 failure is visible.
- silead open() ENODEV: the v3.0 TEE state ps listing showed `vendor.silead.hardware.fingerprintext@1.0-service` is NOT running. Its stock rc (`vendor/etc/init/vendor.silead.hardware.fingerprintext@1.0-service.rc`, parsed by init since it's a physical vendor file) starts it on `on boot && ro.boot.hwname=snow` — but it dies because the ROM ships no VINTF entry for `vendor.silead.hardware.fingerprintext@1.0::ISileadFingerprint/default` (stock declares it in the sensor-variant `manifest_c3sfg.xml`). Fix: the module's VINTF fragment now also declares the silead extension HAL; service.sh additionally kicks `fpexts_hal` via ctl.start if it is not running.
- Disassembly of the failure chain (fingerprint.silead module → libsl_fp_impl): `open()` → `silfp_finger_init` → `silfp_common_init` → `silfp_impl_init` → (device init `silfp_dev_init` SUCCEEDS — `/dev/silead_fp` opens, failures there return -1000, which we never saw) → `silfp_cmd_init` (TEE command layer, libmtee/iSEE) returns -19/-1. So the sensor device itself is fine; the TEE-side session is what fails. The lib logs precise failure lines with file:line tags — the fp diag now captures them (`silfp|silead|sl_fp|libmtee|mtee` in logcat, no more virtualhal spam) plus a clean `dmesg | grep -i silead` head, and `ls -Z` of `/dev/teei_client`, `/dev/teei_config`, `/dev/silead_stub` and `libmtee.so`.

v2.9 → v3.0:
- overlay `INSTALL_FAILED_INTERNAL_ERROR: ... and target android signed with different certificates, and the overlay lacks <overlay android:targetName>`: for non-platform-signed overlays PackageManager requires the `<overlay>` tag to declare `android:targetName`. Added `android:targetName="System"` (name value is irrelevant on this ROM: Lineage's framework-res ships no overlayable block, so idmap2's fallback marks every framework resource overlayable — verified against the lineage-22.2 frameworks/base tree, `core/res` contains no overlayable.xml). Overlay relinked (min 23 / target 29) and re-signed (`-nosmimecap`), full verify PASS.
- silead `open()` returns -19 (ENODEV): the silead driver chain runs through the Microtrust iSEE TEE; stock init defines `service teei_daemon /vendor/bin/teei_daemon` (disabled, `class core`, user system) in `vendor/etc/init/microtrust.rc` and starts it via `start teei_daemon` in `on post-fs`. If the daemon is not running, the driver refuses the sensor open with ENODEV. service.sh now checks `pidof teei_daemon` before starting the fingerprint HAL: if it is running, nothing happens; if not, it first tries `setprop ctl.start teei_daemon` (works if the ROM kept microtrust.rc), then falls back to executing `/vendor/bin/teei_daemon` directly with the exact stock `-r`/`-t` argument list, pre-creating the `/data/vendor/thh` tree the daemon expects. Everything logged.
- fp diag now additionally logs: teei/microtrust/silead processes, `ls -Z` of `/vendor/bin/teei_daemon` + `microtrust.rc`, `/proc/misc` fp entries (proves kernel driver registration vs bare node), `/proc/devices` majors 49x/50x, tee-related props, and a `dmesg` tail grepped for `silead|teei|isee|fingerprint|ut_`.

v2.6 → v2.7 (fingerprint root causes, all from disassembling the HAL binary):
- The stock `android.hardware.biometrics.fingerprint@2.1-service` picks its legacy hw module via `hw_get_module_by_class("fingerprint", ...)` in a hardcoded order: **goodix → fpc → silead**, and — critically — it only advances to the next variant when the previous module *loads but its open() fails*. On this ROM the A12 goodix module dlopens into a missing A15 HIDL symbol (`gBnConstructorMap`), the load fails with -22, and silead (the sensor this device actually has) is **never attempted**. Fix: ship the silead hw module magic-mounted as `/vendor/lib/hw/fingerprint.goodix.default.so` (silead module's `hw_module_t.id` is `fingerprint`, which is what `load()` checks, so the swap is legal). The HAL now dlopens the silead module on attempt 1 and its `open()` goes through `libsl_fp_impl.so` to the real `/dev/silead_fp` + `/dev/teei_fp` hardware.
- `hwservicemanager: ... must be in VINTF manifest` — stock declares the fingerprint HAL in the sensor-variant device manifests (`manifest_c3s*.xml`, containing `android.hardware.biometrics.fingerprint@2.1::IBiometricsFingerprint/default`), which this ROM doesn't ship; the stock per-HAL fragment is an empty stub. Fix: module ships a VINTF fragment at `/vendor/etc/vintf/manifest/ice_fingerprint.xml` declaring the HAL; hwservicemanager merges fragments when it resolves the transport at registration time (our HAL registers ~60 s post-boot, after Magisk mounts).
- overlay `INSTALL_FAILED_DEPRECATED_SDK_VERSION: must target at least SDK 24`: relinked with `--target-sdk-version 24` (min stays 23 so v1-only signing remains valid), re-signed with the fixed jarsigner-semantics pipeline (verified: whole-manifest digest, per-entry SF chunk digests, CMS verify all pass).
- fp diag now also lists `/vendor/lib/hw`, `/vendor/etc/vintf/manifest` and `/vendor/etc/silead` (`libsl_fp_impl.so` also reads `/vendor/etc/silead/sysparms`, which the stock dump does not contain — if the silead open fails, the diag will show whether that path matters).

v2.5 → v2.6:
- overlay signature fixed for real: `INSTALL_PARSE_FAILED_NO_CERTIFICATES at AndroidManifest.xml` — Android's strict JAR verifier (StrictJarVerifier.initEntry) requires a per-entry section in `CERT.SF` for every payload entry in `MANIFEST.MF`; the previous `.SF` only carried the whole-manifest digest. Rebuilt with jarsigner semantics: whole-manifest digest + per-entry `.SF` digests over the exact manifest chunk bytes (verified against AOSP StrictJarVerifier/StrictJarManifestReader sources), CMS signature over `CERT.SF`, all digests recomputed from the zip-stored bytes.
- fp HAL start now retries 3x and on death dumps a spam-filtered logcat tail (IVirtualHal lines excluded) into the module log so the HAL's dying words are visible.

v2.4 → v2.5 fixes, both diagnosed from the on-device log:
- `runcon: exec ...: Permission denied (rc=126)`: the magic-mounted HAL binary was labeled `system_file`, but a domain transition requires the exec file to carry the target domain's entrypoint type. post-fs-data relabeling cannot work (post-fs-data scripts run before modules are mounted). Fix: installer sets the label via `set_perm ... u:object_r:hal_fingerprint_default_exec:s0` — the xattr lives on the module file's inode and survives magic mount.
- `pm install` crashed with "Cannot access system provider 'settings' before system providers are installed": the wait loop polled `pm path`, which succeeds before the settings provider exists. Fix: wait for `sys.boot_completed=1`.
(v2.4 fix: `service.sh` used the installer-only `$MODPATH` variable in boot context — the overlay copy got an empty path, so `pm install` always failed; boot scripts must use `MODDIR=${0%/*}`. The fp HAL start job now also logs the child exit code to pinpoint why the process died.

### Verify after reboot
```
cat /data/local/tmp/ice_fixpack.log          # all 4 jobs logged
adb logcat -d | grep -c 'CANNOT LINK'        # expect 0 (or stale pre-flash hits)
free                                         # expect Swap ~937 MB
adb shell ps -A | grep widevine              # HAL process alive
adb shell su -c 'lshal | grep -i drm'        # IDrmFactory/widevine registered
adb shell ps -A | grep com.android.phone     # no crash loop
cmd overlay list | grep -i ice.fixpack       # fp overlay: x=com.ice.fixpack.fingerprint
cat /data/local/tmp/ice_fixpack.log | grep 'fp overlay'   # installed=yes + state
cat /data/local/tmp/ice_fixpack.log | grep 'fp HAL'       # starting via runcon / after start pid=...
getprop init.svc.vendor.fps_hal                           # (empty unless init manages it - expected)
pidof android.hardware.biometrics.fingerprint@2.1-service  # expect a pid
dumpsys biometric | head -40                              # expect sensor id 0, strength strong
```
NOTE: `dumpsys media.drm` is NOT a valid check on Android 15 — the `media.drm`
binder service no longer exists; the framework's `DrmHal` talks to the DRM HALs
directly (AIDL first, HIDL fallback). Test Widevine with a DRM-info app instead.

### Source
`module/` contains the unpacked module; the zip is built from it.
