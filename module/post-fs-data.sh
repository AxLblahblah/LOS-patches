#!/system/bin/sh
# ice Fixpack v3.11 - post-fs-data: (a) fix selinux labels of module-shipped
# binaries/libs before init starts the services (magic mount labels new
# /vendor files as system_file, which breaks the HAL domain transition),
# (b) materialize the fp overlay APK - mutable by default (the v3.10 static
# overlay bootlooped); a static attempt is opt-in via
# /data/local/tmp/.ice_fp_static_test and is protected by a boot guard:
# if the previous boot never reached boot_completed, post-fs-data captures
# last-boot evidence (logcat -L + pstore) and reverts to the mutable overlay
# so the phone boots. post-fs-data always runs (before zygote/PM scan), so no
# system_server crash can bypass this guard - service.sh clears the pending
# marker only after a completed boot.
LOG=/data/local/tmp/ice_fixpack.log
PENDING=/data/local/tmp/.ice_fp_boot_pending
STATT=/data/local/tmp/.ice_fp_static_test
MUTONLY=/data/local/tmp/.ice_fp_mut_only
FIRST=/data/local/tmp/.ice_fp_v311_first
# snapshot BEFORE the fp section touches PENDING: marker still present at
# post-fs-data time <=> the previous boot never reached boot_completed
# (service.sh clears it only after a completed boot)
LASTBOOT_OK=1
[ -f $PENDING ] && LASTBOOT_OK=0
OVLDST=$MODDIR/system/vendor/overlay/fp_overlay.apk
echo "$(date) fixpack post-fs-data start" >> $LOG

if [ ! -f $FIRST ]; then
  touch $FIRST
  echo "$(date) fp overlay: first v3.11 boot - last-boot (v3.10 bootloop) evidence from logd persistence:" >> $LOG
  logcat -L -b all 2>/dev/null | grep -aiE 'FATAL|AndroidRuntime|fingerprint|biometric|overlay|idmap|FingerprintService|AuthService|SIGSEGV|SIGABRT' | tail -100 >> $LOG 2>&1
  echo "$(date) fp overlay: pstore inventory (kernel log of the crashed boot):" >> $LOG
  ls -la /sys/fs/pstore 2>/dev/null >> $LOG 2>&1
  for F in /sys/fs/pstore/console-ramoops*; do
    [ -f "$F" ] && { echo "--- $F (tail) ---" >> $LOG; tail -100 "$F" >> $LOG 2>&1; }
  done
fi

SELECT=static
if [ -f $MUTONLY ]; then
  SELECT=mut
  echo "$(date) fp overlay: .ice_fp_mut_only marker set - mutable forced" >> $LOG
elif [ -f $PENDING ]; then
  SELECT=mut
  echo "$(date) fp overlay: PREVIOUS BOOT FAILED (static attempt) - reverting to mutable; last-boot evidence:" >> $LOG
  logcat -L -b all 2>/dev/null | grep -aiE 'FATAL|AndroidRuntime|fingerprint|biometric|overlay|idmap|FingerprintService|AuthService|SIGSEGV|SIGABRT' | tail -100 >> $LOG 2>&1
  echo "$(date) fp overlay: pstore inventory (kernel log of the crashed boot):" >> $LOG
  ls -la /sys/fs/pstore 2>/dev/null >> $LOG 2>&1
  for F in /sys/fs/pstore/console-ramoops*; do
    [ -f "$F" ] && { echo "--- $F (tail) ---" >> $LOG; tail -100 "$F" >> $LOG 2>&1; }
  done
  rm -f $PENDING $STATT
  echo "$(date) fp overlay: static-test marker cleared - re-touch $STATT to retry static" >> $LOG
elif [ ! -f $STATT ]; then
  SELECT=mut
  echo "$(date) fp overlay: mutable default (touch $STATT to opt in to a static attempt, auto-revert armed)" >> $LOG
fi
touch $PENDING
if [ -f "$OVLDST" ] && [ -f "$MODDIR/fp_overlay_$SELECT.apk" ]; then
  cat "$MODDIR/fp_overlay_$SELECT.apk" > "$OVLDST"
  SZ=$(stat -c %s "$OVLDST" 2>/dev/null)
  echo "$(date) fp overlay: materialized variant=$SELECT size=$SZ" >> $LOG
else
  echo "$(date) fp overlay: WARNING - materialization skipped (dst=$OVLDST src=$MODDIR/fp_overlay_$SELECT.apk)" >> $LOG
fi

FP=/vendor/bin/hw/android.hardware.biometrics.fingerprint@2.1-service
if [ -f "$FP" ]; then
  chcon u:object_r:hal_fingerprint_default_exec:s0 "$FP" 2>> $LOG \
    && echo "$(date) fp service relabeled" >> $LOG \
    || echo "$(date) fp service relabel FAILED" >> $LOG
else
  echo "$(date) fp service binary missing" >> $LOG
fi

FE=/vendor/bin/hw/vendor.silead.hardware.fingerprintext@1.0-service
if [ -f "$FE" ]; then
  chcon u:object_r:hal_fingerprint_default_exec:s0 "$FE" 2>> $LOG \
    && echo "$(date) fpexts service relabeled" >> $LOG \
    || echo "$(date) fpexts service relabel FAILED" >> $LOG
else
  echo "$(date) fpexts service binary missing" >> $LOG
fi
ls -laZ /vendor/bin/hw/android.hardware.biometrics.fingerprint@2.1-service \
  /vendor/bin/hw/vendor.silead.hardware.fingerprintext@1.0-service >> $LOG 2>&1


# mtkpower full neutralization (OPT-IN): the v3.12 binary stub wedge-bootlooped
# the phone (system_server's MTK framework blocks on a missing IMtkPower), so
# the REAL HAL must keep running - but the user wants it ENTIRELY out of the
# CPU's way, not just boost-dampened. magiskpolicy deny (= allow-rule removal
# in the live policy) strips the mtk_hal_power domain of every file write to
# /proc and /sys: perfmgr, cpufreq, core_ctl, thermal knob writes, all fail
# from the moment the HAL starts, so it can neither boost NOR throttle NOR
# re-pin frequencies. Runs in post-fs-data, before class hal starts. Cannot
# wedge boot: the HAL still registers IMtkPower; every write it attempts just
# returns EACCES. Non-file actions (hwservice add, binder) are untouched.
# Activate: touch /data/local/tmp/.ice_mtkpower_noboost
# Deactivate: rm /data/local/tmp/.ice_mtkpower_noboost && reboot
if [ -f /data/local/tmp/.ice_mtkpower_noboost ]; then
  echo "$(date) mtkpower: neutralize marker found - stripping ALL proc/sysfs write access" >> $LOG
  magiskpolicy --live "deny mtk_hal_power proc file write" \
                      "deny mtk_hal_power proc_perfmgr file write" \
                      "deny mtk_hal_power sysfs file write" \
                      "deny mtk_hal_power sysfs_devices_system_cpu file write" \
                      "deny mtk_hal_power sysfs_mtk_core_ctl file write" >> $LOG 2>&1
  echo "$(date) mtkpower: neutralized (HAL registered but cannot touch proc/sysfs)" >> $LOG
fi


# wired headset jack fix (v3.17): module/system/framework/framework-res.apk is
# a byte-patched copy of THIS ROM's framework-res - resources.arsc was patched
# at exactly 4 bytes (0x11d7f70..73): the compact bool entry
# config_useDevInputEventForAudioJack (resource DEFAULT config, key 13650,
# compact entry @0x11d7f6c, type 0x12 INT_BOOLEAN) flipped data 0x00000000
# (false) -> 0xffffffff (aapt2's true). With the bool false (stock ROM/Jag tree
# never sets it), InputManagerService.notifySwitch drops every SW_* jack event
# from the mt63xx-accdet evdev device and WiredAccessoryManager's onSystemReady
# never reads the switch, so AudioService never learns a headset is plugged in
# (dumpsys audio: no wired device types at all; getevent shows the kernel
# reporting SW_HEADPHONE_INSERT/SW_MICROPHONE_INSERT perfectly). With it true,
# the existing kernel->evdev->notifySwitch->WiredAccessoryManager chain works
# unmodified - no RRO, no idmap, the compiled arsc value is just correct now.
#
# SAFETY GUARD (this script runs before zygote loads framework-res, so an
# unmount here restores the stock apk before anything reads it):
#  - escape hatch: touch /data/local/tmp/.ice_nojackfix -> always unmount
#  - fingerprint guard: the patched arsc was extracted from the ROM matching
#    fingerprint Redmi/snow_global/snow:12/SP1A.210812.016/V13.0.17.0.SGMINXM
#    (Jag's ROM reuses the stock MIUI fingerprint). On ANY other value (ROM
#    update with different resource layout) the patch would silently disable
#    the wrong offsets' meaning -> unmount instead.
#  - if the previous boot never reached boot_completed, treat the patch as the
#    prime suspect, unmount, and leave evidence (same philosophy as the fp
#    overlay boot guard). Rescue on a hard bootloop: Magisk app -> Modules ->
#    remove/disable ice Fixpack (no recovery/data access needed).
EXPECT_FP='Redmi/snow_global/snow:12/SP1A.210812.016/V13.0.17.0.SGMINXM:user/release-keys'
JACK_APK=/system/framework/framework-res.apk
CUR_FP=$(getprop ro.build.fingerprint)
JACK_OK=1
JACK_WHY=''
if [ -f /data/local/tmp/.ice_nojackfix ]; then
  JACK_OK=0; JACK_WHY='escape marker .ice_nojackfix present'
elif [ "$CUR_FP" != "$EXPECT_FP" ]; then
  JACK_OK=0; JACK_WHY="fingerprint changed: '$CUR_FP'"
elif [ "$LASTBOOT_OK" != "1" ]; then
  JACK_OK=0; JACK_WHY='previous boot did not reach boot_completed (pending marker survived)'
fi
if [ "$JACK_OK" = "1" ]; then
  echo "$(date) jackfix: guard PASS (fp match, no escape marker) - patched framework-res stays mounted" >> $LOG
else
  UM=0
  for M in $(grep -w "$JACK_APK" /proc/mounts | awk '{print $2}'); do
    umount "$M" 2>> $LOG && UM=$((UM+1))
  done
  echo "$(date) jackfix: guard FAIL ($JACK_WHY) - unmounted $UM framework-res layer(s), stock arsc restored" >> $LOG
fi
if [ -f "$MODDIR/system/framework/framework-res.apk" ]; then
  echo "$(date) jackfix: module apk size=$(stat -c %s $MODDIR/system/framework/framework-res.apk)" >> $LOG
else
  echo "$(date) jackfix: WARNING - module framework-res.apk missing" >> $LOG
fi
