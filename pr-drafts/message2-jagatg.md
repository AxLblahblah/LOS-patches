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

- `IMGSRV/PVRSRVBridgeCall ... errno 22` spam from surfaceflinger/launcher — PowerVR bridge calls the userspace driver doesn't implement; **normally** harmless, but see §6 — from Void Launcher Next's context these same calls all start *failing* and the retry storm ends in a watchdog reset.
- `android.system.suspend-service: Error opening kernel wakelock stats for: wakeup115/116` + avc `system_suspend → sysfs_batteryinfo` — PMIC charger wakeup dirs lack an SELinux label; only loses wakelock accounting there.

## 5. dumpstate@1.1 declared in vendor manifest but the HAL never runs

Settings → Developer options hard-hangs (ANR → black screen → process kill) on
this build. Proven from the ANR traces:
`EnableVerboseVendorLoggingPreferenceController.isAvailable()` calls
`IDumpstateDevice.V1_1.getService()` on the **main thread** while building the
page; the vendor manifest declares `android.hardware.dumpstate@1.1`, but no
dumpstate HAL binary ever registers, so hwservicemanager blocks the caller
forever (the AIDL fallback would return null instantly — only the HIDL path
hangs).

User-side workaround shipped as `ice_devopts_fix_v1.zip` (4-byte DEX patch:
`isIDumpstateDeviceV1_1ServiceAvailable()` returns false). Tree-side fix is
one of:

- ship the `android.hardware.dumpstate@1.1` service binary + rc, **or**
- strip `android.hardware.dumpstate` from the vendor VINTF manifest (nothing
  on ice implements it), **or**
- check if `lshal` even lists it — `ls /vendor/bin/hw/ | grep -i dumpstate`
  came back empty here.

## 6. PowerVR (SGX) driver wedge → spontaneous watchdog reboots (reproducible)

This one is nasty: after a few minutes of use with **Void Launcher Next**
(`com.anonlab.voidlauncher.next`), the phone hard-freezes and then the
hardware watchdog resets it. `ro.boot.bootreason=[Watchdog]`, spontaneous
(no key press). Not memory pressure, not lmkd — kernel-level.

Captured with a live `dmesg -w` stream during reproduction (PC-side file
survives the reset):

```
[  268.379813] -(1)[5716:1.raster]PVR_K:(Error): 5683-5716: BridgedDispatchKM: returning (err = 312) [1389]
[  268.400910] -(0)[5717:1.io]PVR_K:(Error): 5683-5717: BridgedDispatchKM: Dispatch table entry=28, boundary = 64, (bridge module 6, function 44) [1218]
... hundreds/sec from 1.raster / 1.io / RenderThread of the launcher UAPP ...
[  269.032016] (1)[1757:main_thread][wlan][1757]kalSetPerfReport: ... (wlan is just a bystander doing stats)
```

And the userspace side, same process:

```
E IMGSRV (5683): BridgeDevmemIntReserveRange2 / MapPMR2 / UnreserveRange2: BridgeCall failed, errno 22
I GED    (5683): ged_boost_gpu_freq, level 100 ...   (repeatedly — GPU pinned at max opp)
```

Failure model: every GPU buffer map/unmap from the launcher's context is
rejected (errno 22 / err 312), the client retries in a 4-thread storm,
GED pumps the GPU to max frequency, and eventually the SoC locks up at
bus/interconnect level — the kernel dies **silently** (no console-ramoops,
no soft-lockup print, empty pmsg) and the watchdog resets it. The
per-frame alloc/free churn (blur/animations) is the likely trigger.

Ask: anything we can tune tree-side — SGX kernel driver version on the
4.19 tree, PVR trace/FBC options, `ged` boost clamp? I've told the user to
test blur-off + an alternate launcher; but the underlying
`BridgedDispatchKM err=312` rejection of one UAPP's mappings is the real
bug. Happy to capture more (kmsg stream + pmsg-ramoops) on request.

Thanks again for keeping ice alive — happy to test any build, and everything I patch lives at https://github.com/AxLblahblah/LOS-patches.
