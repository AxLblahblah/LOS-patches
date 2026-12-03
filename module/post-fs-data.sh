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
