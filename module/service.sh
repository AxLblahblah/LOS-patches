#!/system/bin/sh
# ice Fixpack v3.0 - late_start service context
MODDIR=${0%/*}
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
  while [ $i -lt 90 ]; do
    [ "$(getprop sys.boot_completed)" = "1" ] && break
    sleep 2; i=$((i+1))
  done
  PKG=com.ice.fixpack.fingerprint
  NEW=0
  if ! pm path $PKG >/dev/null 2>&1; then
    NEW=1
    cp $MODDIR/fp_overlay.apk /data/local/tmp/ice_fp_overlay.apk >> $LOG 2>&1
    chmod 644 /data/local/tmp/ice_fp_overlay.apk
    pm install -r /data/local/tmp/ice_fp_overlay.apk >> $LOG 2>&1
    rm -f /data/local/tmp/ice_fp_overlay.apk
  fi
  cmd overlay enable --user 0 $PKG >> $LOG 2>&1
  ST=$(cmd overlay list 2>/dev/null | grep -i ice.fixpack | tr '\n' ' ')
  echo "$(date) fp overlay: installed=$(pm path $PKG >/dev/null 2>&1 && echo yes || echo no) state: $ST" >> $LOG
  case "$ST" in
    *---*)
      echo "$(date) fp overlay still disabled - idmap/OMS evidence:" >> $LOG
      logcat -d 2>/dev/null | grep -iE 'idmap|overlay' | grep -viE 'virtual|carrierconfig|xiaomi|DeviceAsWebcam' | tail -25 >> $LOG 2>&1 ;;
  esac
  if [ "$NEW" = "1" ] && pm path $PKG >/dev/null 2>&1; then
    echo "$(date) fp overlay first install OK - soft-restarting framework so FingerprintService builds its sensor list with config_biometric_sensors" >> $LOG
    sleep 3
    kill $(pidof system_server) >> $LOG 2>&1
  fi
) &

# 7) fingerprint HAL start: init does NOT parse magic-mounted /vendor/etc/init
#    .rc files (init.svc.vendor.fps_hal is empty on every boot), so launch the
#    HAL from here with a runcon transition into the real HAL domain. Guards
#    make it a no-op if init ever does pick the .rc up.
(
  i=0
  while [ $i -lt 45 ]; do
    [ -e /dev/silead_fp ] && break
    sleep 2; i=$((i+1))
  done
  SVC=$(getprop init.svc.vendor.fps_hal)
  case "$SVC" in
    running|starting|restarting)
      echo "$(date) fp HAL already init-managed (svc=$SVC)" >> $LOG
      exit 0 ;;
  esac
  if pidof android.hardware.biometrics.fingerprint@2.1-service >/dev/null 2>&1; then
    echo "$(date) fp HAL already running pid=$(pidof android.hardware.biometrics.fingerprint@2.1-service)" >> $LOG
    exit 0
  fi
  # The silead sensor chain needs the Microtrust iSEE TEE loaded; stock init
  # starts teei_daemon (defined disabled in vendor/etc/init/microtrust.rc) via
  # 'start teei_daemon' in 'on post-fs'. If it is not running the driver
  # refuses open() with ENODEV (-19). Best-effort start, fully logged.
  if [ -x /vendor/bin/teei_daemon ]; then
    TEEI=$(pidof teei_daemon)
    if [ -n "$TEEI" ]; then
      echo "$(date) teei_daemon already running pid=$TEEI" >> $LOG
    else
      echo "$(date) teei_daemon NOT running - rc present: $(ls /vendor/etc/init/microtrust.rc 2>/dev/null || echo no) - trying ctl.start" >> $LOG
      setprop ctl.start teei_daemon >> $LOG 2>&1
      sleep 4
      TEEI=$(pidof teei_daemon)
    fi
    if [ -z "$TEEI" ]; then
      echo "$(date) teei_daemon ctl.start failed - direct exec fallback (stock microtrust.rc args)" >> $LOG
      mkdir -p /data/vendor/thh/tee /data/vendor/thh/tee/tas /data/vendor/thh/ta /data/vendor/thh/tee_log /data/vendor/thh/system /data/vendor/key_provisioning 2>> $LOG
      chown system:system /data/vendor/thh /data/vendor/thh/tee /data/vendor/thh/tee/tas /data/vendor/thh/ta /data/vendor/thh/tee_log /data/vendor/thh/system /data/vendor/key_provisioning 2>> $LOG
      chmod 0755 /data/vendor/thh /data/vendor/thh/tee /data/vendor/thh/tee/tas /data/vendor/thh/ta /data/vendor/thh/tee_log /data/vendor/thh/system 2>> $LOG
      chmod 0771 /data/vendor/key_provisioning 2>> $LOG
      nohup /vendor/bin/teei_daemon \
        -r 020b0000000000000000000000000000 \
        -r 020f0000000000000000000000000000 \
        -r 06090000000000000000000000000000 \
        -r 05120000000000000000000000000000 \
        -r 40188311faf343488db888ad39496f9a \
        -r 07060000000000000000000000007169 \
        -r 4be4f7dc1f2c11e5b5f7727283247c7f \
        -r 9073f03a9618383bb1856eb3f990babd \
        -r 08050000000000000000000000003419 \
        -r 5020170115e016302017012521300000 \
        -r 0f5eed3c3b5a47afacca69a84bf0efad \
        -r 07407000000000000000000000000000 \
        -r 05160000000000000000000000000000 \
        -r 91dba524a6e24909acc48abd7163121a \
        -r 08070000000000000000000000008270 \
        -r 09080000000000000000000000009381 \
        -t 08030000000000000000000000000000 \
        -t 85f630e0f0964c5fa2cc268ce04e3da3 \
        -t 98fb95bcb4bf42d26473eae48690d7ea \
        -t 7b66512021214487ba710a51d7ea78fe \
        -t 09010000000000000000000000000000 \
        >> $LOG 2>&1 &
      sleep 4
      TEEI=$(pidof teei_daemon)
    fi
    echo "$(date) teei_daemon after start attempt: pid=${TEEI:-none}" >> $LOG
  else
    echo "$(date) teei_daemon binary not present in vendor" >> $LOG
  fi
  # fpexts_hal (vendor.silead.hardware.fingerprintext) is started by init via
  # 'on boot && ro.boot.hwname=snow' in its stock rc, but dies because the ROM
  # ships no VINTF entry for it - our manifest fragment now declares it. If it
  # is still missing at this point, kick it once via ctl.start.
  if ! pidof vendor.silead.hardware.fingerprintext@1.0-service >/dev/null 2>&1; then
    echo "$(date) fpexts_hal not running - ctl.start" >> $LOG
    setprop ctl.start fpexts_hal >> $LOG 2>&1
    sleep 2
    echo "$(date) fpexts_hal after kick: pid=$(pidof vendor.silead.hardware.fingerprintext@1.0-service)" >> $LOG
  else
    echo "$(date) fpexts_hal running pid=$(pidof vendor.silead.hardware.fingerprintext@1.0-service)" >> $LOG
  fi
  magiskpolicy --live \
    "allow magisk hal_fingerprint_default process transition" \
    "allow magisk hal_fingerprint_default process rlimitinh" \
    "allow magisk hal_fingerprint_default process siginh" \
    "allow magisk hal_fingerprint_default process noatsecure" \
    "allow magisk hal_fingerprint_default_exec file { read open getattr map execute }" \
    >> $LOG 2>&1
  mkdir -p /data/vendor/silead/config /data/vendor/fpc /data/vendor/goodix /data/silead/fp /data/system/silead 2>> $LOG
  chown system:system /data/vendor/silead /data/vendor/fpc /data/vendor/goodix /data/silead/fp /data/system/silead 2>> $LOG
  chmod 0770 /data/vendor/silead /data/vendor/silead/config 2>> $LOG
  chmod 0777 /data/vendor/fpc /data/vendor/goodix 2>> $LOG
  chmod 0770 /data/silead/fp /data/system/silead 2>> $LOG
  RUNCON=runcon
  command -v runcon >/dev/null 2>&1 || RUNCON="/data/adb/magisk/busybox runcon"
  ls -Z /vendor/bin/hw/android.hardware.biometrics.fingerprint@2.1-service >> $LOG 2>&1
  TRY=0
  while [ $TRY -lt 3 ]; do
    TRY=$((TRY+1))
    echo "$(date) fp HAL start attempt $TRY via $RUNCON (svc was empty, .rc never parsed)" >> $LOG
    nohup $RUNCON u:r:hal_fingerprint_default:s0 /vendor/bin/hw/android.hardware.biometrics.fingerprint@2.1-service >> $LOG 2>&1 &
    FPID=$!
    sleep 5
    if kill -0 $FPID 2>/dev/null; then
      echo "$(date) fp HAL alive pid=$FPID svc=$(getprop init.svc.vendor.fps_hal)" >> $LOG
      sleep 2
      logcat -d 2>/dev/null | grep -E 'Registered android.hardware.biometrics.fingerprint|must be in VINTF|No valid device|openHal HAL module ok|Can.t open' | tail -10 >> $LOG 2>&1
      break
    fi
    wait $FPID 2>/dev/null
    echo "$(date) fp HAL attempt $TRY DIED rc=$? - stderr above, logcat tail below" >> $LOG
    logcat -d 2>/dev/null | grep -viE 'virtual' | grep -iE 'silead|fps_hal|fingerprint|linker|biometricsfingerprint' | tail -25 >> $LOG 2>&1
    sleep 5
  done
  echo "$(date) fp HAL after start: pid=$(pidof android.hardware.biometrics.fingerprint@2.1-service) svc=$(getprop init.svc.vendor.fps_hal)" >> $LOG
) &

# 8) fingerprint HAL diagnostics
(
  sleep 90
  echo "$(date) fp diag: svc=$(getprop init.svc.vendor.fps_hal) pid=$(pidof android.hardware.biometrics.fingerprint@2.1-service) hwname=$(getprop ro.boot.hwname)" >> $LOG
  ls -laZ /dev/ 2>> $LOG | grep -iE 'fp|silead' >> $LOG 2>&1
  ls -laZ /vendor/bin/hw/ 2>> $LOG | grep -i fingerprint >> $LOG 2>&1
  ls -laZ /vendor/lib/ 2>> $LOG | grep -i fingerprint >> $LOG 2>&1
  echo "$(date) fp diag: /vendor/lib/hw:" >> $LOG
  ls -laZ /vendor/lib/hw/ 2>> $LOG | grep -iE 'fp|goodix|silead' >> $LOG 2>&1
  echo "$(date) fp diag: /vendor/etc/vintf/manifest:" >> $LOG
  ls -la /vendor/etc/vintf/manifest/ 2>> $LOG >> $LOG 2>&1
  echo "$(date) fp diag: /vendor/etc/silead:" >> $LOG
  ls -laR /vendor/etc/silead /system/etc/silead 2>> $LOG >> $LOG 2>&1
  logcat -d 2>/dev/null | grep -iE 'fingerprint|fps_hal|silead' | tail -15 >> $LOG 2>&1
  echo "$(date) fp diag: TEE state:" >> $LOG
  ps -A 2>/dev/null | grep -iE 'teei|microtrust|silead' >> $LOG 2>&1
  ls -laZ /vendor/bin/teei_daemon /vendor/etc/init/microtrust.rc 2>> $LOG >> $LOG 2>&1
  echo "$(date) fp diag: /proc/misc fp entries:" >> $LOG
  cat /proc/misc 2>/dev/null | grep -iE 'silead|teei|fp' >> $LOG 2>&1
  echo "$(date) fp diag: /proc/devices 49x/50x:" >> $LOG
  grep -E '^ *49[0-9]|^ *50[0-9]' /proc/devices 2>/dev/null >> $LOG 2>&1
  echo "$(date) fp diag: tee props:" >> $LOG
  getprop 2>/dev/null | grep -iE 'tee|silead' | grep -viE 'site|bus' >> $LOG 2>&1
  echo "$(date) fp diag: dmesg silead tail:" >> $LOG
  dmesg 2>/dev/null | grep -iE 'silead' | head -40 >> $LOG 2>&1
  echo "$(date) fp diag: silead impl logcat (exact failure lines):" >> $LOG
  logcat -d 2>/dev/null | grep -iE 'silfp|silead|sl_fp|libmtee|mtee' | grep -viE 'virtual' | tail -60 >> $LOG 2>&1
  echo "$(date) fp diag: tee dev nodes:" >> $LOG
  ls -laZ /dev/teei_client /dev/teei_config /dev/silead_stub 2>> $LOG >> $LOG 2>&1
  ls -laZ /vendor/lib/libmtee.so /system/lib/libmtee.so /system/lib64/libmtee.so 2>> $LOG >> $LOG 2>&1
  echo "$(date) fp diag: registration check:" >> $LOG
  logcat -d 2>/dev/null | grep -E 'Registered android.hardware.biometrics.fingerprint|must be in VINTF|No valid device|openHal HAL module ok' | tail -5 >> $LOG 2>&1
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
