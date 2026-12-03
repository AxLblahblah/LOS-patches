# Building the ice ROM with fingerprint support (snow / mt6761)

This kit bakes the fingerprint fix into the ROM itself. Everything in it was
proven working on-device through the fixpack module (v3.7-v3.11); the ROM
build is missing exactly five things, all provided here:

| Missing in ROM build | Consequence | Kit file |
|---|---|---|
| `config_biometric_sensors` value (LOS declares it empty) | FingerprintService registry empty forever, virtual-instance dead-end (v3.9 log) | `framework-config/` |
| fp HAL init `.rc` | init never starts `vendor.fps_hal` | `init/android.hardware.biometrics.fingerprint@2.1-service.rc` |
| fpexts init `.rc` | init never starts `fpexts_hal` | `init/vendor.silead.hardware.fingerprintext@1.0-service.rc` |
| fpexts `file_contexts` label | init refuses to start it (`vendor_file` context) | `file_contexts/fingerprint.additions` |
| VINTF manifest fragment | framework doesn't declare the HIDL HALs | `vintf/ice_fingerprint.xml` |

The ROM's vendor partition **already ships all binaries** (both HALs, silead
libs, `fingerprint.silead.default.so`) - no proprietary extraction needed.
The stock values here are verbatim from the stock vendor dump, including the
`user system` service uid, the `ro.boot.hwname=snow` start gate, and the SPI
sysfs chowns.

## 1. Build host (Arch Linux)

```bash
sudo pacman -S --needed base-devel git python curl zip unzip rsync xmlstarlet ncurses jdk17-openjdk
# AUR (needed by AOSP prebuilt tools):
yay -S ncurses5-compat-libs lib32-ncurses lib32-zlib
```

Repo tool (if not packaged):
```bash
mkdir -p ~/bin && curl https://storage.googleapis.com/git-repo-downloads/repo > ~/bin/repo && chmod a+x ~/bin/repo
```

Disk: ~400 GB free. RAM: 16 GB min, 32 GB comfortable.

## 2. Sync LOS 22.2 + add the jag tree

```bash
mkdir -p ~/los222 && cd ~/los222
repo init -u https://github.com/LineageOS/android.git -b lineage-22.2 --git-lfs
# fork the jag tree, then add it via a local manifest (adjust paths/URLs to
# whatever the fork is called):
mkdir -p .repo/local_manifests
cat > .repo/local_manifests/snow.xml <<'EOF'
<manifest>
  <remove-project name="LineageOS/android_device_xiaomi_snow" />  <!-- if jag replaces it -->
  <project name="YOURGITHUB/android_device_xiaomi_snow" path="device/xiaomi/snow" remote="github" revision="lineage-22.2" />
  <project name="YOURGITHUB/proprietary_vendor_xiaomi_snow" path="vendor/xiaomi/snow" remote="github" revision="lineage-22.2" />
</manifest>
EOF
repo sync -c -j$(nproc)
```

(Names/branches above must match the actual jag tree - adapt after forking.)

## 3. Integrate the kit into the device tree

1. **Framework config** (the actual fingerprint fix):
   - Preferred: copy `framework-config/overlay/` content into the tree's
     existing device overlay dir, or add a new one and append to
     `device.mk`: `DEVICE_PACKAGE_OVERLAYS += device/xiaomi/snow/overlay`
     -> bakes the array directly into framework-res.apk at build time.
   - Alternative (auto-RRO style): copy `framework-config/rro/` as
     `device/xiaomi/snow/overlay/FingerprintFrameworkRes/` and add
     `PRODUCT_PACKAGES += SnowFingerprintFrameworkResOverlay` to `device.mk`.
2. **Init rc files**: copy both `init/*.rc` into the tree where vendor rc
   files live (e.g. `device/xiaomi/snow/rootdir/vendor/etc/init/` or the
   vendor tree's `vendor/etc/init/`), or `PRODUCT_COPY_FILES +=` them to
   `$(TARGET_COPY_OUT_VENDOR)/etc/init/`.
3. **VINTF**: `PRODUCT_COPY_FILES += ...:$(TARGET_COPY_OUT_VENDOR)/etc/vintf/manifest/ice_fingerprint.xml`
   (or drop it in the vendor tree's `etc/vintf/manifest/`).
4. **file_contexts**: append `file_contexts/fingerprint.additions` to the
   vendor file_contexts the build consumes.
5. **Sepolicy**: skip `sepolicy/vendor/hal_fingerprint_default.te` on the
   first build (stock vendor sepolicy likely already covers it); add it only
   if boot logs show hal_fingerprint avc denials.

## 4. Build

```bash
cd ~/los222
source build/envsetup.sh
breakfast snow          # or ice - whichever codename the jag tree uses
mka bacon -j$(nproc)    # first build: hours
```

Output: `out/target/product/snow/lineage-22.2-*-UNOFFICIAL-snow.zip`

## 5. Flash + verify

- Reboot to recovery, flash the new ROM zip. Wipe is NOT required for the
  fingerprint fix (keep data unless the build differs badly).
- First boot checks (adb or Termux):
  - `getprop init.svc.vendor.fps_hal` -> `running` (init starts it natively now)
  - `getprop init.svc.fpexts_hal` -> `running`
  - `dumpsys biometric | head -25` -> `Sensors:` must list sensor 0
  - Settings -> Security -> Fingerprint: enroll (first time ever on this ROM)
- If enrollment works: fingerprint is DONE; the fixpack module's fp sections
  (HAL launch, overlay, sepolicy) become dead code - zram/mtkpower/DRM
  sections still do real work until those are baked in too.

## Known non-blockers (from fixpack logs)

- `/dev/silead_stub` absent: the ROM kernel driver doesn't create it; the HAL
  logs "directly use silead_fp dev" and works. Optionally enable the stub
  node in the kernel config later.
- `fp_impl_calibrate cal line_reg ret=-1013`: unknown harm, observed with the
  sensor otherwise fully functional; re-check after first successful
  enrollment.
