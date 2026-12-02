#!/system/bin/sh
# ice Fixpack v1.8 - late_start service context
LOG=/data/local/tmp/ice_fixpack.log
echo "$(date) fixpack service.sh start" > $LOG

# 1) mtkpower quarantine: renice 19 + pin to cpu3 (mask 0x8)
(
  PID=""
  i=0
  while [ $i -lt 60 ]; do
    PID=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
    [ -n "$PID" ] && break
    sleep 2; i=$((i+1))
  done
  if [ -n "$PID" ]; then
    magiskpolicy --live "allow su * process setsched" "allow magisk * process setsched" >> $LOG 2>&1
    renice -n 19 -p $PID >> $LOG 2>&1
    taskset -ap 8 $PID >> $LOG 2>&1
    echo "$(date) mtkpower quarantined pid=$PID" >> $LOG
  else
    echo "$(date) mtkpower not found" >> $LOG
  fi
) &

# 2) stop vtservice linker restart loop
(
  sleep 20
  magiskpolicy --live "allow su ctl_default_prop property_service set" \
                      "allow magisk ctl_default_prop property_service set" >> $LOG 2>&1
  stop vtservice >> $LOG 2>&1
  echo "$(date) vtservice stop sent" >> $LOG
) &

# 3) zram rescue: re-enable swap if it came up empty
(
  sleep 40
  ST=$(awk '/SwapTotal/ {print $2}' /proc/meminfo)
  echo "$(date) zram rescue: SwapTotal=${ST:-unknown}" >> $LOG
  if [ "$ST" = "0" ] || [ -z "$ST" ]; then
    DSZ=$(cat /sys/block/zram0/disksize 2>/dev/null)
    if [ -z "$DSZ" ] || [ "$DSZ" = "0" ]; then
      echo "$(date) zram rescue: setting disksize" >> $LOG
      echo 1006632960 > /sys/block/zram0/disksize 2>> $LOG
      sleep 1
    fi
    ls -l /dev/block/zram0 >> $LOG 2>&1
    mkswap /dev/block/zram0 >> $LOG 2>&1 \
      && swapon /dev/block/zram0 >> $LOG 2>&1 \
      && echo "$(date) zram rescue: swap enabled" >> $LOG \
      || echo "$(date) zram rescue: FAILED (see mkswap/swapon output above)" >> $LOG
  fi
) &

# 5) fingerprint: disable debug virtual-fingerprint toggles (framework would
#    otherwise wait forever for the nonexistent IVirtualHal/virtual on userdebug)
(
  sleep 30
  settings put secure biometric_virtual_enabled 0 >> $LOG 2>&1
  settings put secure biometric_fingerprint_virtual_enabled 0 >> $LOG 2>&1
  echo "$(date) fingerprint virtual toggles zeroed" >> $LOG
) &

# 6) fingerprint: runtime-install + enable the config_biometric_sensors RRO.
#    NEVER ship the overlay in /vendor/overlay: a boot-scanned static framework
#    overlay with a non-platform signature crash-looped the system on v2.0.
#    Installing it from late_start means a failure can only be a no-op.
(
  i=0
  while [ $i -lt 60 ]; do
    pm path com.android.settings >/dev/null 2>&1 && break
    sleep 2; i=$((i+1))
  done
  PKG=com.ice.fixpack.fingerprint
  if ! pm path $PKG >/dev/null 2>&1; then
    cp $MODPATH/fp_overlay.apk /data/local/tmp/ice_fp_overlay.apk >> $LOG 2>&1
    chmod 644 /data/local/tmp/ice_fp_overlay.apk
    pm install -r /data/local/tmp/ice_fp_overlay.apk >> $LOG 2>&1
    rm -f /data/local/tmp/ice_fp_overlay.apk
  fi
  cmd overlay enable --user 0 $PKG >> $LOG 2>&1
  echo "$(date) fp overlay: installed=$(pm path $PKG >/dev/null 2>&1 && echo yes || echo no) state: $(cmd overlay list 2>/dev/null | grep -i ice.fixpack | tr '\n' ' ')" >> $LOG
) &

# 7) fingerprint HAL diagnostics
(
  sleep 90
  echo "$(date) fp diag: svc=$(getprop init.svc.vendor.fps_hal) pid=$(pidof android.hardware.biometrics.fingerprint@2.1-service) hwname=$(getprop ro.boot.hwname)" >> $LOG
  ls -laZ /dev/ 2>> $LOG | grep -iE 'fp|silead' >> $LOG 2>&1
  ls -laZ /vendor/bin/hw/ 2>> $LOG | grep -i fingerprint >> $LOG 2>&1
  ls -laZ /vendor/lib/ 2>> $LOG | grep -i fingerprint >> $LOG 2>&1
  logcat -d 2>/dev/null | grep -iE 'fingerprint|fps_hal|silead' | tail -15 >> $LOG 2>&1
) &

# 8) DRM mount diagnostics: is the shipped lib visible and linkable?
(
  sleep 60
  echo "$(date) drm diag: /vendor/lib listing:" >> $LOG
  ls -laZ /vendor/lib/ 2>> $LOG | grep -i drm >> $LOG 2>&1
  echo "$(date) drm diag: /system copy:" >> $LOG
  ls -laZ /system/lib/android.hardware.drm@1.0.so >> $LOG 2>&1
  N=$(logcat -d 2>/dev/null | grep -c 'CANNOT LINK')
  echo "$(date) drm diag: CANNOT LINK count at 60s: ${N:-unknown}" >> $LOG
) &
