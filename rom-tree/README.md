# Building the ice ROM with fingerprint support and working wired audio
(Redmi A1/A1+ / POCO C50, mt6761)

This kit bakes the fingerprint fix and the wired-headset fix into the ROM
itself. The fingerprint pieces were proven working on-device through the
fixpack module (v3.7-v3.11); the jag tree
(`Jagatg/android_device_xiaomi_ice`, branch `lineage-22.2`) is missing
exactly six pieces, all provided here:

| Missing in tree | Consequence | Kit file |
|---|---|---|
| `config_biometric_sensors` value (LOS declares it empty) | FingerprintService registry empty forever, virtual-instance dead-end (v3.9 log) | `framework-config/rro/` |
| `config_useDevInputEventForAudioJack` (AOSP default false) | WiredAccessoryManager never told about jack events; 3.5mm headsets never detected (on-device verified: kernel fires EV_SW, framework deaf) | `framework-config/` (same overlay, `bools.xml`) |
| fp HAL init `.rc` | init never starts `vendor.fps_hal` | `init/android.hardware.biometrics.fingerprint@2.1-service.rc` |
| fpexts init `.rc` | init never starts `fpexts_hal` | `init/vendor.silead.hardware.fingerprintext@1.0-service.rc` |
| fpexts `file_contexts` label | init refuses to start it (`vendor_file` context) | append to `sepolicy/vendor/file_contexts` |
| fingerprint HAL block in `manifest.xml` | framework doesn't declare the HIDL HALs | `vintf/ice_fingerprint.xml` |

The ROM's vendor already ships all binaries (both HALs, silead libs,
`fingerprint.silead.default.so`; device.mk even pulls the VNDK lib
`android.hardware.biometrics.fingerprint@2.1.vendor`) - no blob extraction
needed. Stock values here are verbatim from the stock vendor dump
(`Jagatg/dump_device_xiaomi_ice`), including the `user system` service uid,
the `ro.boot.hwname=snow` start gate, and the SPI sysfs chowns.

## 1. Build host (Arch Linux)

```bash
sudo pacman -S --needed base-devel git python curl zip unzip rsync xmlstarlet ncurses jdk17-openjdk
yay -S ncurses5-compat-libs lib32-ncurses lib32-zlib
mkdir -p ~/bin && curl https://storage.googleapis.com/git-repo-downloads/repo > ~/bin/repo && chmod a+x ~/bin/repo
```

Disk: ~400 GB free. RAM: 16 GB min, 32 GB comfortable.

## 2. Sync

```bash
mkdir -p ~/los222 && cd ~/los222
repo init -u https://github.com/LineageOS/android.git -b lineage-22.2 --git-lfs
repo sync -c -j$(nproc)
```

Then fetch the jag trees (lineage.dependencies is picked up automatically by
`breakfast` via roomservice, or sync them now):

- `https://github.com/Jagatg/android_device_xiaomi_ice` -> `device/xiaomi/ice` (branch `lineage-22.2`)
- `https://github.com/Jagatg/proprietary_android_device_xiaomi_ice` -> `vendor/xiaomi/ice` (branch `lineage-22.2`)
- `https://github.com/Jagatg/android_kernel_xiaomi_ice` -> `kernel/xiaomi/ice`
- `https://github.com/Jagatg/android_hardware_mediatek` -> `hardware/mediatek`

Fork `android_device_xiaomi_ice` (and any others you change) on GitHub first,
then clone your forks into those paths.

## 3. Integrate the kit (six edits)

### 3.1 config_biometric_sensors RRO

```
cp -r rom-tree/framework-config/rro device/xiaomi/ice/rro_overlay/FingerprintFrameworkRes
```

Then in `device/xiaomi/ice/device.mk`, next to the other PRODUCT_PACKAGES:

```make
PRODUCT_PACKAGES += \
    FingerprintFrameworkRes
```

(The RRO is platform-signed by the build and static via
`android:isStatic="true"` in its manifest - force-enabled at PM scan, before
system_server reads framework resources. This is exactly the vendor auto-RRO
mechanism, and immune to the v3.10 Magisk-side static-overlay bootloop.)

### 3.2 Init rc files

Copy both `rom-tree/init/*.rc` into `device/xiaomi/ice/init/`, then add to
`device/xiaomi/ice/init/Android.bp` (matching the existing pattern):

```
prebuilt_etc {
    name: "init.fingerprint.rc",
    src: "android.hardware.biometrics.fingerprint@2.1-service.rc",
    sub_dir: "init/hw",
    vendor: true,
}

prebuilt_etc {
    name: "init.fpexts.rc",
    src: "vendor.silead.hardware.fingerprintext@1.0-service.rc",
    sub_dir: "init/hw",
    vendor: true,
}
```

(If `init/Android.bp` uses a `filegroup`/list, add the names there too -
follow how `init.target.rc` is wired.)

### 3.3 VINTF manifest

`device/xiaomi/ice/manifest.xml` (wired via `DEVICE_MANIFEST_FILE`) has NO
fingerprint HAL declaration. Insert the two `<hal>` blocks from
`rom-tree/vintf/ice_fingerprint.xml` inside its `<manifest>` root element.

### 3.4 file_contexts label

Append `rom-tree/file_contexts/fingerprint.additions` (the four context
lines, verbatim from stock `vendor_file_contexts`) to
`device/xiaomi/ice/sepolicy/vendor/file_contexts`. Without the fpexts line,
init refuses to start the service.

### 3.5 Sepolicy (only if denials appear)

`rom-tree/sepolicy/vendor/hal_fingerprint_default.te` carries the two
belt-and-braces rules from the fixpack (property set + dac_override). Skip it
on the first build - stock vendor sepolicy likely already covers a properly
init-launched HAL. Add it to `device/xiaomi/ice/sepolicy/vendor/` only if
boot logs show `hal_fingerprint` avc denials.

## 4. Build

```bash
cd ~/los222
source build/envsetup.sh
breakfast ice          # lineage_ice-user
mka bacon -j$(nproc)   # first build: hours
```

Output: `out/target/product/ice/lineage-22.2-*-UNOFFICIAL-ice.zip`

## 5. Flash + verify

- Reboot to recovery, flash the new ROM zip (no wipe needed for the fp fix).
- First boot checks:
  - `getprop init.svc.vendor.fps_hal` -> `running` (init starts it natively)
  - `getprop init.svc.fpexts_hal` -> `running`
  - `dumpsys biometric | head -25` -> `Sensors:` lists sensor 0
  - Settings -> Security -> Fingerprint: enroll (first time ever on this ROM)
- Once enrollment works, the fixpack's fp sections become dead code;
  zram/mtkpower/DRM sections still do real work.

## Known non-blockers (from fixpack logs)

- `/dev/silead_stub` absent: kernel driver doesn't create it; the HAL logs
  "directly use silead_fp dev" and works. Optional kernel-config item.
- `fp_impl_calibrate cal line_reg ret=-1013`: unknown harm, observed with the
  sensor otherwise fully functional; re-check after first enrollment.
