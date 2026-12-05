# Follow-up for Jagatg — ice LOS 22.2 (issue list #2)

Hi Jag! Your mtkpower work paid off — after I binary-patched the leftover `libpowerhal.so` `_waitRsploop` spin the CPU is flat now (module here: https://github.com/AxLblahblah/LOS-patches — `ice_mtkpowerfix_v2.zip` + `ice_mtkrestore_v1.1.zip` if a future build goes back to the stub). A few tree-side things from a long logcat session on the current build:

## 1. Infinite 1 Hz retry for the virtual fingerprint HAL (battery-relevant)

Every second, forever, on a device with **no fingerprint sensor at all**:

```
W libc    : Unable to set property "ctl.interface_start" to "aidl/android.hardware.biometrics.fingerprint.virtualhal.IVirtualHal/virtual": PROP_ERROR_HANDLE_CONTROL_MESSAGE (0x20)
W ServiceManagerCppClient: Waited one second for android.hardware.biometrics.fingerprint.virtualhal.IVirtualHal/virtual
E BiometricServiceRegistry: No sensors found
```

Root cause is in frameworks/base, not the device tree: `FingerprintService.getDeclaredInstances()` **unconditionally appends the instance `"virtual"`** to the declared `IFingerprint` instances (upstream comment: "the virtual hal ... moved from vendor to system_ext partition without a device manifest. So if the old vhal is not declared, add here."). On ice there is no `fingerprint-virtual` service, so:

1. `FingerprintService` creates a provider for instance `virtual`
2. `FingerprintSensorConfigurations.getIFingerprint()` sees `"virtual"` in the fqName and calls `ServiceManager.waitForService("android.hardware.biometrics.fingerprint.virtualhal.IVirtualHal/virtual")`
3. That blocks 1 s, then libbinder tries `ctl.interface_start=aidl/...` → init has no service with that `interface aidl ...` line → `PROP_ERROR_HANDLE_CONTROL_MESSAGE` → repeat

**Suggested one-liner** (in `services/core/java/com/android/server/biometrics/sensors/fingerprint/FingerprintService.java`): only append `"virtual"` when the device actually has the feature. Ready-made, apply-tested patch:

- https://github.com/AxLblahblah/LOS-patches/raw/main/pr-drafts/fingerprint-vhal/0001-FingerprintService-Don-t-force-append-the-virtual-in.patch

(verified with `git apply --check` against upstream `FingerprintService.java`; the inline change is:)

```java
if (!ArrayUtils.contains(a, "virtual")
        && getContext().getPackageManager().hasSystemFeature(
                PackageManager.FEATURE_FINGERPRINT)) {
    a = ArrayUtils.appendElement(String.class, a, "virtual");
}
```

This kills a 24/7 binder+handler wake every second (idle drain + log spam) on any fingerprint-less device.

## 2. mtkpower follow-up (your stub builds)

- The stub removed the spin but also the real boost path (`libpowerhalwrap` → `IMtkPower/IMtkPerf` → `/proc/perfmgr/boost_ctrl/*`); UI got less smooth. If you ever ship a stub build again, please also ship `libpowerhal.so` + `power_app_cfg.xml`/`powercontable.xml`/`powerscntbl.xml` so the real engine can be layered back (my `ice_mtkrestore` module does it, but tree-side is cleaner). Also, the next build removed more than just mtkpower and was noticeably less stable — worth a look at what else got dropped in that sweep.
- Alternatively a real AIDL power HAL on libperfmgr would be the modern fix.

## 3. Small stuff (blob/service cleanup)

- `AALLightSensor: get DefaultSensor FAIL! -1` every ~1 s — ice has no ambient light sensor; AAL (`vendor.mediatek.hardware...` aal service, pid 895) polls forever. Harmless, noisy. Consider not starting AAL on ice, or a `persist` gate.
- `MtkTelephonyAssist.apk` (A12 prebuilt) still ships and crashed `com.android.phone` until I `pm disable-user`'d `com.mediatek.telephony` — please drop it.
- `vtservice`/`vtservice_hidl` are dead weight on this build (fail to start, no clients) — dropping them fixed a boot-time crash loop for me.
- `android.hardware.drm@1.0.so` is missing from the blob set (Widevine clear-level CDM factory falls back oddly); shipping it fixes some DRM paths.
- zram `disksize` isn't set at boot on the new build (swap came up 0 until I wrote it from a module).
- Dead fingerprint blob cleanup: ice has **no fingerprint sensor**, but `proprietary-files.txt` still ships the whole stock stack — `fingerprint.fpc/goodix/silead.default.so`, `libgoodixhwfingerprint.so`, `libvendor.goodix.hardware.biometrics.fingerprint@2.1.so`, `com.fingerprints.extension` jar/xml, and `vendor.silead.hardware.fingerprintext@1.0-service` + its init rc (the silead service actually starts at boot and polls nonexistent hardware). Dropping all of it (plus `android.hardware.biometrics.fingerprint@2.1.vendor` from device.mk) saves RAM and wakeups on a sensor-less device.

## 4. Known-cosmetic (no action needed, just confirming they're upstream noise)

- `IMGSRV/PVRSRVBridgeCall ... errno 22` spam from surfaceflinger/launcher — PowerVR bridge calls the userspace driver doesn't implement; GPU itself works fine.
- `android.system.suspend-service: Error opening kernel wakelock stats for: wakeup115/116` + avc `system_suspend → sysfs_batteryinfo` — PMIC charger wakeup dirs lack an SELinux label; only loses wakelock accounting there.

Thanks again for keeping ice alive — happy to test any build, and everything I patch lives at https://github.com/AxLblahblah/LOS-patches.
