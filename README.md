# LOS-patches (Redmi A1+ / `ice`)

Fix modules for **LineageOS 22.2 unofficial (by Jagatg)** on the Redmi A1+ (`ice`, MT6761).

## ice mtkpower Restore v1.0 — `ice_mtkrestore_v1.zip`

**For Jagatg's new stub build (Dec 2026).** The stub killed the 96% CPU spin but also
killed the real power-boost engine — this module restores the original
`mtkpower@1.0` HAL *alongside* the stub, with a patched `libpowerhal.so`
(10 ms `usleep` in `_waitRsploop` between IPC polls) so boosts return and CPU
stays near 0%. Ships the complete dropped-dependency closure: service binary,
glue lib `android.hardware.power-service-mediatek.so`, and the three power XML
tables. Service runs in its original `mtk_hal_power` SELinux domain via
`type_transition` (no permissive hacks). Details: `module_mtkrestore/README.md`.

## ice Fixpack v1.0 — `ice_fixpack_v1.zip`

Flashable Magisk/Kitsune module. Fixes four ROM bugs:

| Bug | Fix in module |
|---|---|
| `vendor.mediatek.hardware.mtkpower@1.0-service` busy-spins ~1 core forever (orphaned MIUI powerd IPC server — listens on `@com.mediatek.powerhald`, no client ever connects on LOS) | Quarantine: `renice 19` + `taskset` to CPU3, applied at every boot (`service.sh` job 1). Real fix (tree-side): replace with 32-bit no-op stub like blossom's `mtkpower@1.2-service.stub` |
| `/system/bin/vtservice` restart loop every ~5 s (`libhidltransport.so` not found — A12 prebuilt vs A15) | `stop vtservice` after boot + sepolicy rule for `ctl.stop` |
| `vendor.drm-widevine-hal-1-4` linker loop every ~1 s (`android.hardware.drm@1.0.so` not shipped) | Ships the lib into `vendor/lib/` (pulled from Jagatg's stock dump). Restores Widevine L3 |
| zram/swap sometimes comes up 0 KB | Rescue job: sets `disksize` (960 MiB), `mkswap`, `swapon` if `SwapTotal=0` 40 s after boot |

Separately (on-device, not in module): `pm disable-user --user 0 com.mediatek.telephony` stops the `MtkTelephonyAssist` `NoSuchMethodError: getDataEnabledSettings()` crash loop that killed `com.android.phone` (calls/radio broken).

### Install
Kitsune/Magisk app → Install from storage → `ice_fixpack_v1.zip` → reboot.

### Verify after reboot
```
cat /data/local/tmp/ice_fixpack.log     # all 3 jobs logged
adb logcat -d | grep -c CANNOT LINK     # expect 0
free                                    # expect Swap ~937 MB
```

### Source
`module/` contains the unpacked module; the zip is built from it.

---

## 2026-12-05 update — mtkpulse v1.2 + mtkpowerfix v2.0

- **`ice_mtkpulse_v1.2.zip`** — battery rewrite: screen-aware duty cycle
  (40 ms/5000 ms pulses when the LCD is off = 0.8% duty instead of 10%),
  4 s idle polling, `DISABLE=1` killswitch in `/data/adb/ice_mtkpulse.conf`.
- **`ice_mtkpowerfix_v2.zip`** — the *corrected* `_waitRsploop` patch (v1 was
  misencoded and never took effect; v2 is decode-back-verified: loop-head BL to
  a 10 ms `usleep` thunk in a code cave). If it works: service at ~0% CPU,
  fully alive, no STOP workflow, no mtkpulse — best battery + full boosts.

---

## 2026-12-05 update — logcat triage + message #2 for Jagatg

- **`pr-drafts/message2-jagatg.md`** — follow-up maintainer message. Biggest item:
  the **infinite 1 Hz retry for `android.hardware.biometrics.fingerprint.virtualhal.IVirtualHal/virtual`**
  on a fingerprint-less device. Root cause traced to AOSP
  `FingerprintService.getDeclaredInstances()` force-appending the `"virtual"`
  instance (frameworks/base, `services/core/.../fingerprint/FingerprintService.java`):
  `FingerprintSensorConfigurations.getIFingerprint()` then does
  `ServiceManager.waitForService(...IVirtualHal/virtual)` every second, and the
  resulting `ctl.interface_start` write is rejected by init
  (`PROP_ERROR_HANDLE_CONTROL_MESSAGE 0x20`) because ice ships no
  `fingerprint-virtual` service. Fix = one-line guard (`hasSystemFeature(FEATURE_FINGERPRINT)`).
- Triage result: nothing else dangerous. `IMGSRV/PVRSRVBridgeCall errno 22` spam
  = PowerVR bridge noise (GPU works — GED boost lines present). `AALLightSensor
  FAIL -1` = no ambient light sensor on ice, harmless. `system_suspend`
  `wakeup115/116` avc denials = missing sysfs label on PMIC charger wakeup dirs,
  cosmetic. Keyguard/microgatekeeper/RPMB/keystore2 all healthy; no crash loops,
  no `CANNOT LINK`.

---

## 2026-12-05 update — `ice_fpvhal_fix_v1.zip` (the fingerprint loop, fixed on-device)

- **`dist/ice_fpvhal_fix_v1.zip`** — Magisk module with a **4-byte DEX patch**
  of the uploaded `services.jar`: `FingerprintService.getDeclaredInstances()` no
  longer force-appends the `"virtual"` instance (branch at pc 36 flipped from
  `if-nez` to `goto/16`; DEX SHA-1 + adler32 recomputed, decode-back-verified).
- Full mechanism now traced **in the actual jar bytecode**: `AuthService` only
  calls `addAidlSensors`/`addHidlSensors` when their arrays are non-empty → on
  ice the sensor map ends up as exactly `{"virtual": null}` → the
  single-sensor shortcut in `filterAvailableHalInstances()` bypasses the
  `isFingerprintVirtualEnabled()` guard → `getSensorPropForInstance("virtual")`
  → `waitForService("...IVirtualHal/virtual")` blocks a system_server binder
  thread forever (native 1 s retry = the observed loop).
- Why the patch is safe with the user's fingerprint fixpack: empty instance
  list → `hasSensorConfigurations()==false` → no provider, no HAL lookup at
  all; the HIDL path uses `waitForDeclaredService` which cannot loop.
- `customize.sh` md5-guards `services.jar` (`c238e0f0…`) and aborts on any
  other build; rollback = disable module in Kitsune + reboot.
- After flash, expect `Before/After:getDeclaredInstances … a.length=0` in
  logcat and zero `Waited one second for … IVirtualHal/virtual` lines.

---

## 2026-12-05 update — microG signature spoofing: already built in ✅

Verified in the same `services.jar` (classes2.dex):

- `Lcom/android/server/pm/ComputerEngine;.generateFakeSignature(AndroidPackage)`
  exists (the microG Project's signature-spoofing patch) and is called from
  `ComputerEngine.generatePackageInfo(...)` — the exact point where apps are
  handed their `PackageInfo` signatures.
- `isMicrogSigned(...)` gates it: build must be debuggable (unofficial LOS
  builds are userdebug ✓), the package must be `com.google.android.gms`
  (GmsCore) or `com.android.vending` (Fake Store), and the APK must be signed
  with the **official microG release key** (`MICROG_REAL_SIGNATURE` exact
  match). The spoofed signature comes from the app's `fake-signature` manifest
  meta-data and is rejected if it equals the microG self-spoof constant.

**Conclusion: no framework patch or extra module is needed for microG.**
Install official microG builds (GmsCore + Fake Store, e.g. via the microG
companion app / F-Droid microG repo) and signature spoofing works out of the
box. Self-built microG APKs will NOT spoof (different signing key by design).

---

## 2026-12-05 update — `ice_fpvhal_fix_v2.zip` (+ microG spoofing for user builds)

- v1 **confirmed working on-device**: 0× `Waited one second for … IVirtualHal/virtual`
  after flash, patched jar mounted (md5 `8ae91ce3…`).
- ROM is a **`user` build** (`ro.build.type=user`), so LineageOS's built-in
  microG signature spoofing was compiled out: `ComputerEngine.isMicrogSigned()`
  → native `isDebuggable()` → `#ifdef ANDROID_DEBUGGABLE` → false.
- **v2 adds a second 4-byte patch** (classes2.dex,
  `ComputerEngine.isMicrogSigned` pc 5: `if-nez v0,->8` → `goto/16 ->8`) that
  ignores the build-type gate. All other runtime gates still apply: only
  `com.google.android.gms` / `com.android.vending`, only official microG
  release-key signatures, only the hardcoded microG fake (Google) signature.
- Same module id (`ice_fpvhal_fix`) → flash v2 straight over v1, no cleanup.
  Patched jar md5 after mount: `f381ea27…`.
- **v2 installer fix (versionCode 3):** the md5 guard read the magic-mounted
  path, which is the *v1-patched* jar while upgrading — flash aborted although
  the phone was fine. Guard now accepts original, v1-patched and v2 jars.
- **v2 confirmed working on-device (2026-12-05):**
  - 0× `Waited one second for … IVirtualHal/virtual` in full logcat.
  - `adb shell md5sum /system/framework/services.jar` → `f381ea27…`.
  - microG Self-Check → **"System spoofs signature" ✓** with official microG
    APKs (microG Installer Revived).
- **Note on downloads:** the fixed installer is also shipped as
  `dist/ice_fpvhal_fix_v2b.zip` (identical bytes, new filename) for cases
  where the device/downloader keeps serving a stale cached copy of the
  `v2.zip` URL. Verify the zip md5 (`c37f4113…`) before flashing.

---

## 2026-12-05 update — `ice_devopts_fix_v1.zip` (Developer options black-screen fix)

**Symptom:** opening Settings → Developer options shows a black screen, then
"Settings isn't responding" and the process is killed. Reproduced 4×, all
identical ANRs (`am_anr`, `Input dispatching timed out ... SubSettings`,
`FocusEvent(hasFocus=false)`), crash buffer empty (it's an ANR, not a crash).

**Root cause (proven from ANR traces):** while building the Developer options
page, `EnableVerboseVendorLoggingPreferenceController.isAvailable()` calls
`IDumpstateDevice.V1_1.getService()` **on the main thread**. The vendor
manifest declares `android.hardware.dumpstate@1.1`, but the HAL binary never
runs on this build, so hwservicemanager makes the caller wait for a service
that never registers → Settings main thread blocked forever → ANR.

- The AIDL fallback (`ServiceManager.waitForDeclaredService`) is safe: returns
  null instantly for undeclared services — only the HIDL path hangs.
- Same code path also explains the `getAssistContextExtras failed: timeout`
  lines (same wedged main thread).

**Fix (4-byte DEX patch, classes2.dex of Settings.apk):**
`EnableVerboseVendorLoggingPreferenceController.isIDumpstateDeviceV1_1ServiceAvailable()`
(code item 0x2218c8) body replaced with `const/4 v0,0; return v0` → returns
false without ever calling `getService`. Controller reports unavailable →
"Verbose vendor logging" toggle hidden (it never worked here anyway),
Developer options page builds instantly.

**Module:** id `ice_devopts_fix`, installer auto-detects the Settings.apk
location via `pm path com.android.settings` and md5-guards against both the
stock APK (`79d3aa60…`) and the patched one (`69629e6e…`, upgrade-safe).
Invalid v1 JAR signature files were dropped from the rebuilt APK;
`resources.arsc` kept uncompressed and 4-byte aligned.

**Stock Settings.apk md5:** `79d3aa60019db9f1fd589a385d04a46f`
**Patched Settings.apk md5:** `69629e6e5e5a1afe1d10efe0509b24c8`
**Zip md5:** `7c24d53a9641ef5c698385e77d80bb50`

**Note for Jag:** the device tree should either ship the
`android.hardware.dumpstate@1.1` service binary or drop it from the vendor
manifest — that's the upstream fix; this module is the user-side workaround.


## Bug #2 diagnosed (2026-12-05) - spontaneous watchdog reboots with Void Launcher Next

**Symptom:** after using the phone "for a bit" with Void Launcher Next
(`com.anonlab.voidlauncher.next`) - especially around screen off/on - the phone
hard-freezes and reboots on its own. `ro.boot.bootreason=[Watchdog]`
(spontaneous; a `reboot_longkey` capture was ruled out as a manual force-reboot).

**Evidence (live dmesg -w + logcat -b all streamed to PC during reproduction -
phone-side recorders die silently, PC-side files survive the reset):**

- Kernel: PVR_K:(Error): 5683-<tid>: BridgedDispatchKM: returning (err = 312)
  at hundreds/sec from 1.raster / 1.io / RenderThread of the launcher UAPP -
  every GPU buffer reserve/map/unmap is rejected.
- Userspace: IMGSRV ... BridgeDevmemInt{Reserve,Map,Unreserve}Range2 ... errno 22
  from the same PID + GED: ged_boost_gpu_freq, level 100 repeatedly (GPU pinned
  at max opp while doing nothing useful).
- End of the kernel stream is silent - no soft-lockup/panic print, and
  console-ramoops is absent / pmsg-ramoops was 144 bytes -> bus/interconnect-level
  lockup, then hardware watchdog reset.
- MTK wlan chatter in the capture is normal periodic stats, not the cause.

**Root cause:** vendor PowerVR SGX kernel driver (MT6761, 4.19 tree) rejecting
all buffer mappings from the launcher's GPU context; the client-side retry storm
+ forced max-opp boost wedges the SoC. Not fixable from userspace.

**Interim mitigations:** disable blur/effects in Void Launcher Next, or use a
different launcher. LocalSend is a bystander (was merely in recents).

**Upstream note for Jag:** added as section 5 (dumpstate HAL) + section 6 (PVR
wedge) in `pr-drafts/message2-jagatg.md`. No user-side module for this one - it's
a kernel driver bug; the workaround is behavioral.

## ice_gpustorm_guard_v1.zip - reboot-prevention for the GPU wedge

Since the PVR/SGX bug is compiled into the kernel, no module can fix the root
cause - but the bus lockup is preceded by a long, machine-detectable window:
the poisoned app's 4-thread retry storm of IMGSRV "errno 22" bridge-call
failures (hundreds/sec) plus GED pinning the GPU at max opp.

**dist/ice_gpustorm_guard_v1.zip** (md5 `8d0dcaa8ce53ac15e0d1f89165e85195`)
installs a late-start service that tails `logcat -s IMGSRV:E` and:

- ignores system/vendor processes (surfaceflinger & friends spam these calls
  benignly all day),
- counts errno-22 failures per user-app PID; 120+ within 4 s from one PID =
  poisoned GPU context,
- immediately `am force-stop`s that app (threads die, storm ends, kernel
  never locks up), posts a notification, and logs to
  `/data/adb/modules/ice_gpustorm_guard/guard.log`,
- 90 s per-package cooldown so it can't flap.

Cost: one logcat reader, ~zero battery. Loss: the offending app's state at
intervention time (home screen reloads) vs. a full watchdog reset.

Tuning: edit `THRESH` / `WINDOW` in `service.sh` if it ever misses a wedge
(lower them) or false-triggers (raise them). Every intervention has a
timestamped log line - if a reset ever happens despite the guard, send
`guard.log`: that tells us the storm window is shorter than the reaction
time and by how much.

## ice_gpustorm_guard_v2.zip - kernel-side detection

v1 (logcat/logd-based) never fired: a clean Watchdog reset happened with zero
"STORM detected" lines in guard.log - the wedge starves or throttles logd
before the counter trips. v2 moves the sensor below logd: `service.sh` runs
`dmesg -w` as root and counts the actual kernel-side signature,
`PVR_K:(Error): <clientpid>-<tid>: BridgedDispatchKM ... (err = ...)`, which
cannot be throttled by logd and is visible from the exact moment the driver
starts rejecting a context.

Trigger: 60 kernel-side storm lines from one user-app client PID within 2 s
(benign system noise is excluded by executable path; the observed wedge storm
runs at hundreds/sec, so this trips in well under a second). Action identical
to v1: force-stop + kill the app, notification, guard.log entry, 90 s cooldown.

**Zip md5:** `5008806935e07ae6700e7193d858f90d`

If v2 also misses a wedge, guard.log vs. boot time tells us the lockup follows
the storm's first line by less than the read-loop latency - at which point the
only remaining userspace option is a pre-emptive approach (e.g. watching GED
boost state) and the real fix is definitively Jag's kernel.

## ice_devopts_fix_v2.zip - the v1 module was silently never mounted

v1 flashed correctly (module dir populated, no disable flags, installer ran)
but the running system kept serving the stock APK (md5 check at the pm path
returned 79d3aa60...) and Magisk's boot log showed ice_devopts_fix completely
absent from both the "loading module files" and service-script phases - silent
skip, no error.

Cause: ice is system-as-root and /system_ext is a **symlink** to
/system/system_ext. Magisk magic-mount mirrors real paths under the module's
system/ tree; a top-level system_ext/ directory matches no real mount point on
this layout and is walked past without a word. (ice_fpvhal_fix works because
services.jar lives at /system/framework - the always-supported case.)

v2 fix: symlink-aware customize.sh - if /system_ext (or the path's first
component) is a symlink, the APK is installed at
system/system_ext/priv-app/Settings/Settings.apk inside the module, i.e. the
real path through the link. Same patched APK, same dual-md5 guard.

**Zip md5:** `8100a147f5d0c42d35f2667b729463a2`
**Patched APK md5 (unchanged):** `69629e6e5e5a1afe1d10efe0509b24c8`

Post-flash verification: `md5sum /system_ext/priv-app/Settings/Settings.apk`
must read 69629e6e... (the symlink resolves through the mount).

## ice_devopts_fix_v3.zip - direct bind mount, magic mount not used at all

v2's symlink theory was disproven on-device: /system_ext is a real directory
(drwxr-xr-x), not a symlink. So why did Magisk silently skip v1's top-level
system_ext/ dir on Kitsune 30.7? Rather than reverse-engineer that, v3 removes
the dependency: the module has **no system*/ tree** - just Settings.apk at the
module root plus a post-fs-data.sh that:

1. md5-guards the target (stock 79d3aa60... / patched 69629e6e...),
2. copies the target's SELinux label onto the patched file (ls -Z | chcon),
3. `mount -o bind` the patched APK over /system_ext/priv-app/Settings/Settings.apk,
4. logs every step to mount.log in the module folder.

Runs in the global mount namespace via Magisk's post-fs-data stage (proven
working on this device by ice_fixpack). Unmount = remove/disable module +
reboot.

**Zip md5:** `75ec6dff95fcd2e49786977a4d621548`
**Patched APK md5 (unchanged):** `69629e6e5e5a1afe1d10efe0509b24c8`

Verify after flash + reboot:
`su -c 'cat /data/adb/modules/ice_devopts_fix/mount.log'` -> "bind-mount OK",
`md5sum /system_ext/priv-app/Settings/Settings.apk` -> 69629e6e...

## ice_devopts_fix_v4.zip - mount AFTER the PackageManager scan (v3 lesson)

v3 (post-fs-data bind mount) mounted the patched APK before PM's boot scan.
On a user build, PM signature-checks system apps against the factory cert
record in /data/system/packages.xml; a mismatched on-disk priv-app gets the
whole package dropped - com.android.settings vanished from `pm list packages`
(`am start` -> "Activity class does not exist"). system_server stayed healthy;
only the app was gone.

v4 keeps the identical patched APK but delays the mount to Magisk's
late-start service stage:

1. boot -> PM scans the stock APK -> package intact,
2. `sys.boot_completed` + 10 s settle -> service.sh bind-mounts the patched
   APK over /system_ext/priv-app/Settings/Settings.apk,
3. Settings processes spawned after that execute the patched dex (ART
   checksum-compares against the old odex, falls back to the new dex - same
   mechanism that made the services.jar patch work).

Every boot repeats the cycle, so PM never sees anything but stock.
mount.log in the module folder logs every step; the script is idempotent
(skips if target already patched, aborts on unknown md5).

**Zip md5:** see dist/
**Patched APK md5 (unchanged):** `69629e6e5e5a1afe1d10efe0509b24c8`

## ice_devopts_fix_v5.zip - the DEX patch itself was broken (VerifyError)

On-device testing exposed a latent bug in the original 4-byte patch: it
replaced only the FIRST 2 code units of the 27-unit method body and left the
original 25 units trailing after the new `return v0`. ART's verifier still
register-checks the (misaligned) leftover tail - "register index out of range
(12 >= 4)" - and rejects the entire class: java.lang.VerifyError the moment
DevelopmentSettingsDashboardFragment builds its controllers, i.e. Settings
crashes instantly. (This was masked earlier by PM dropping the package for
signature mismatch before ART ever loaded the dex.)

v5 patch = full-body replacement of the same size:
`const/4 v0, 0; return v0;` + 25 x `nop` - every instruction trivially
verifiable, no structural changes, insns_size untouched.

**Patched classes2.dex md5:** `417eace1809e472d9a88e62d96237901`
**Patched Settings.apk md5:** `a1374d5a505cdd7c5f564660606f9849`
(sha256 e68b43522ed705fe7481d183913469685f640c8960c6ea1e99bfaeac75af50d9)
Mount strategy unchanged from v4: late-start bind mount after PM's boot scan;
installer md5 guard accepts stock, v5-patched, and the old (broken)
v1-v4-patched APK so upgrades from any state work.

**Zip md5:** `e97f0d1e4cfde36489e238d5183054d9`

**Status: CONFIRMED WORKING ON DEVICE (2026-12-06).** Late mount OK,
target md5 a1374d5a... seen by system, Developer options opens
instantly with no VerifyError and no dumpstate-HAL ANR.

Lesson recorded: when zeroing out a DEX method body, NOP-fill the entire
insns_size - never leave a truncated tail; ART does not skip unreachable code
during register validation.
