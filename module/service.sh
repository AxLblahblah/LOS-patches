#!/system/bin/sh
# ice Fixpack v3.0 - late_start service context
MODDIR=${0%/*}
LOG=/data/local/tmp/ice_fixpack.log
# keep the previous boot's log (it contains this boot's post-fs-data relabel
# results, which service.sh would otherwise truncate away)
[ -f $LOG ] && mv -f $LOG $LOG.prev 2>/dev/null
echo "$(date) fixpack service.sh start" > $LOG

# 0) boot guard bookkeeping + crash-buffer streamer. post-fs-data writes
#    .ice_fp_boot_pending before zygote; clear it only after a COMPLETED boot
#    so a failed boot (e.g. a static-overlay crash during PM scan) is detected
#    on the next boot and auto-reverts the overlay to the mutable build.
#    The crash streamer persists every AndroidRuntime/FATAL stack to disk even
#    if the system_server that crashed is gone by the time we read logcat.
(
  i=0
  while [ $i -lt 150 ]; do
    [ "$(getprop sys.boot_completed)" = "1" ] && break
    sleep 2; i=$((i+1))
  done
  if [ "$(getprop sys.boot_completed)" = "1" ]; then
    rm -f /data/local/tmp/.ice_fp_boot_pending
    echo "$(date) boot guard: boot_completed reached - pending marker cleared" >> $LOG
  else
    echo "$(date) boot guard: no boot_completed within 300s - leaving pending marker for post-fs-data revert" >> $LOG
  fi
) &
(
  nohup logcat -b crash -f /data/local/tmp/ice_crash.log -r 512 -n 2 >/dev/null 2>&1 &
  echo "$(date) crash streamer: logcat -b crash -> /data/local/tmp/ice_crash.log" >> $LOG
) &

# 1) mtkpower: keep the REAL HAL registered (v3.12 proved system_server's MTK
#    framework blocks on a missing IMtkPower at boot) but stop the ~100%-CPU
#    spin. On-device measured: the FIRST instance of this ROM's HAL wedges on
#    the not-yet-ready SSPM/perfmgr surface during boot and busy-spins a core
#    forever; killing it lets init restart it, and the fresh instance attaches
#    cleanly at 0% CPU (verified: kill -> new pid, svc=running, 350% idle of
#    400, phone fully usable incl. lockscreen - no freeze, unlike SIGSTOP,
#    which hangs sync binder callers: the PIN screen froze with a frozen HAL,
#    while a dead one just returns DEAD_OBJECT to pending calls).
#    Design: quarantine (renice 19 + cpu3 pin) immediately, then after
#    sys.boot_completed a babysitter samples /proc/PID/stat utime+stime over
#    30s windows; any instance burning >50% of a core gets kill -9'd (init
#    restarts it), max 5 kills, until one comes up quiet. Escape hatch:
#    touch /data/local/tmp/.ice_mtkpower_nofreeze for quarantine-only.
(
  PID=""
  i=0
  while [ $i -lt 60 ]; do
    PID=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
    [ -n "$PID" ] && break
    sleep 2; i=$((i+1))
  done
  SVC=$(getprop init.svc.power-hal-1-0)
  if [ -n "$PID" ]; then
    magiskpolicy --live "allow su * process setsched" "allow magisk * process setsched" >> $LOG 2>&1
    renice -n 19 -p $PID >> $LOG 2>&1
    taskset -ap 8 $PID >> $LOG 2>&1
    echo "$(date) mtkpower quarantined pid=$PID svc=$SVC" >> $LOG
    if [ ! -f /data/local/tmp/.ice_mtkpower_nofreeze ]; then
      j=0
      while [ $j -lt 150 ]; do
        [ "$(getprop sys.boot_completed)" = "1" ] && break
        sleep 2; j=$((j+1))
      done
      if [ "$(getprop sys.boot_completed)" = "1" ]; then
        K=0
        while [ $K -lt 5 ]; do
          PID=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
          [ -z "$PID" ] && break
          T1=$(awk '{print $14+$15}' /proc/$PID/stat 2>/dev/null)
          sleep 30
          PID=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
          [ -z "$PID" ] && break
          T2=$(awk '{print $14+$15}' /proc/$PID/stat 2>/dev/null)
          D=$(( ${T2:-0} - ${T1:-0} ))
          if [ "$D" -gt 1500 ]; then
            kill -9 $PID >> $LOG 2>&1
            K=$((K+1))
            echo "$(date) mtkpower spinning (${D} ticks/30s) - killed instance #$K, waiting for init restart" >> $LOG
            sleep 10
            PID=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
            if [ -n "$PID" ]; then
              renice -n 19 -p $PID >> $LOG 2>&1
              taskset -ap 8 $PID >> $LOG 2>&1
            fi
          else
            echo "$(date) mtkpower quiet (pid=$PID, ${D} ticks/30s) - babysitter done after $K kills" >> $LOG
            break
          fi
        done
      else
        echo "$(date) mtkpower: boot never completed - leaving HAL alone" >> $LOG
      fi
    else
      echo "$(date) mtkpower: nofreeze marker set - quarantine only, HAL left alone" >> $LOG
    fi
  else
    echo "$(date) mtkpower: not found (svc=$SVC) - init never started it" >> $LOG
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

# 6) fingerprint: config_biometric_sensors RRO, shipped as a PREINSTALLED
#    overlay magic-mounted at /vendor/overlay/fp_overlay.apk (v3.2 log: a
#    /system/overlay copy was never registered by PM - path=none after the
#    data-leftover revert - so the apk moved to the standard OEM RRO dir
#    /vendor/overlay). idmap2 refuses to let DATA-installed, self-signed
#    overlays touch config_biometric_sensors (v3.1 log: 'must be preinstalled,
#    signed with the same signature as the target, or ...'), but a preinstalled
#    copy satisfies the 'preinstalled' policy, so no signature tricks are
#    needed. v3.9 log proved a MUTABLE overlay never delivers its value to
#    system_server on this ROM (registration saw an empty HIDL config and
#    dead-ended on the framework's auto-appended 'virtual' instance), so
#    v3.10 tried isStatic=true like the ROM's own working framework overlays -
#    and BOOTLOOPED: something in the force-enable-at-scan path of our
#    self-signed APK crashes the system (the ROM's static overlays boot fine,
#    and per LOS source the HIDL-config registration path itself is
#    crash-safe). v3.11 ships BOTH variants and post-fs-data materializes the
#    chosen one in-place: fp_overlay_mut.apk is the default, a static attempt
#    is armed with touch /data/local/tmp/.ice_fp_static_test and protected by
#    the boot guard - if it bootloops, the next post-fs-data captures
#    last-boot evidence (logcat -L + pstore) and auto-reverts to mutable.
#    'cmd overlay enable' below only matters for the mutable variant.
(
  i=0
  while [ $i -lt 90 ]; do
    [ "$(getprop sys.boot_completed)" = "1" ] && break
    sleep 2; i=$((i+1))
  done
  PKG=com.ice.fixpack.fingerprint
  P=$(pm path $PKG 2>/dev/null)
  case "$P" in
    *data/app*)
      echo "$(date) fp overlay: v3.1 data-installed leftover found ($P) - removing so the package reverts to its /system/overlay base" >> $LOG
      pm uninstall $PKG >> $LOG 2>&1
      rm -f /data/resource-cache/*com.ice.fixpack.fingerprint*idmap 2>> $LOG
      sleep 3 ;;
  esac
  cmd overlay enable --user 0 $PKG >> $LOG 2>&1
  ST=$(cmd overlay list 2>/dev/null | grep -i ice.fixpack | tr '\n' ' ')
  PP=$(pm path $PKG 2>/dev/null | head -1)
  echo "$(date) fp overlay: path=${PP:-none} state: $ST" >> $LOG
  case "$ST" in
    *---*)
      echo "$(date) fp overlay still disabled - idmap/OMS evidence:" >> $LOG
      logcat -d 2>/dev/null | grep -iE 'idmap|overlay' | grep -viE 'virtual|carrierconfig|xiaomi|DeviceAsWebcam|Iconify' | tail -25 >> $LOG 2>&1 ;;
    "")
      echo "$(date) fp overlay not visible to PM - overlay dir + stock overlay location evidence:" >> $LOG
      ls -la /system/overlay /system_ext/overlay /product/overlay /vendor/overlay 2>> $LOG >> $LOG 2>&1
      echo "$(date) fp overlay: stock overlay package locations:" >> $LOG
      pm path com.xiaomi.ice.frameworkresoverlay >> $LOG 2>&1
      pm path com.android.DeviceAsWebcam.overlay.mssi >> $LOG 2>&1
      echo "$(date) fp overlay: PM scan evidence (fixpack):" >> $LOG
      logcat -d 2>/dev/null | grep -i fixpack | tail -20 >> $LOG 2>&1 ;;
  esac
  case "$ST" in
    "[x]"*)
      if [ ! -f /data/local/tmp/.ice_fp_restart_done ]; then
        touch /data/local/tmp/.ice_fp_restart_done
        echo "$(date) fp overlay ENABLED for the first time - soft-restarting framework so FingerprintService rebuilds its sensor list with config_biometric_sensors" >> $LOG
        sleep 3
        kill $(pidof system_server) >> $LOG 2>&1
      fi ;;
  esac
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
  # fpexts_hal (vendor.silead.hardware.fingerprintext) is the socket ext layer
  # the silead impl's TEE command layer talks to over the com_silead_fpext unix
  # socket - without it silfp_cmd_init fails and open() returns -19/-1 (stock
  # never shipped libmtee.so, so the ext path is THE command path). init starts
  # it via 'on boot && ro.boot.hwname=snow' in its stock rc, but the ROM build
  # lost the file context: stock vendor_file_contexts labels this exact binary
  # u:object_r:hal_fingerprint_default_exec:s0, the ROM left it vendor_file, so
  # init refused to start it (no domain transition). We ship our own copy of the
  # binary at the same path, relabeled at install, and add the init transition
  # rules; then init's own start (or ctl.start) should work with stock uid/group.
  FE=/vendor/bin/hw/vendor.silead.hardware.fingerprintext@1.0-service
  # v3.2 log: the magic-mount view of this file kept the target's vendor_file
  # label, so post-fs-data/installer relabels may not stick for replaced files.
  # Try again here (may fail on the read-only mount - the sepolicy entrypoint
  # allow on vendor_file now covers that case), then log both views' labels.
  chcon u:object_r:hal_fingerprint_default_exec:s0 $FE >> $LOG 2>&1 \
    && echo "$(date) fpexts chcon ok" >> $LOG \
    || echo "$(date) fpexts chcon FAILED (expected if magic mount is read-only - entrypoint allow covers it)" >> $LOG
  ls -laZ $FE >> $LOG 2>&1
  echo "$(date) fpexts module-file attrs (installer xattr check):" >> $LOG
  ls -laZ /data/adb/modules/ice_fixpack/system/vendor/bin/hw/ >> $LOG 2>&1
  if ! pidof vendor.silead.hardware.fingerprintext@1.0-service >/dev/null 2>&1; then
    echo "$(date) fpexts_hal not running - ctl.start (init-managed path, binary relabeled hal_fingerprint_default_exec)" >> $LOG
    setprop ctl.start fpexts_hal >> $LOG 2>&1
    sleep 2
  fi
  if ! pidof vendor.silead.hardware.fingerprintext@1.0-service >/dev/null 2>&1; then
    echo "$(date) fpexts_hal still not running - direct launch as uid system via runcon" >> $LOG
    RUNCON2=runcon
    command -v runcon >/dev/null 2>&1 || RUNCON2="/data/adb/magisk/busybox runcon"
    su 1000 -c "nohup $RUNCON2 u:r:hal_fingerprint_default:s0 /vendor/bin/hw/vendor.silead.hardware.fingerprintext@1.0-service >/dev/null 2>&1 &" >> $LOG 2>&1
    sleep 3
  fi
  echo "$(date) fpexts_hal after start attempts: pid=$(pidof vendor.silead.hardware.fingerprintext@1.0-service)" >> $LOG
  if ! pidof vendor.silead.hardware.fingerprintext@1.0-service >/dev/null 2>&1; then
    echo "$(date) fpexts_hal launch evidence - avc + hwservicemanager:" >> $LOG
    dmesg 2>/dev/null | grep -iE 'fpexts|avc.*vendor_file' | tail -8 >> $LOG 2>&1
    logcat -d 2>/dev/null | grep -iE 'hwservicemanager|silead' | grep -viE 'virtual' | tail -10 >> $LOG 2>&1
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
  # v3.6 log: launching as uid 0 fails - /dev/silead_fp is 0660 system:system and
  # hal_fingerprint_default lacks dac_override (avc denied { dac_override }
  # tclass=capability -> EACCES -> -1008 loop). Stock .rc runs the HAL as
  # 'user system', so launch as uid system exactly like the working fpexts launch.
  TRY=0
  while [ $TRY -lt 3 ]; do
    TRY=$((TRY+1))
    echo "$(date) fp HAL start attempt $TRY via su 1000 + $RUNCON (uid system like stock .rc; svc was empty, .rc never parsed)" >> $LOG
    su 1000 -c "nohup $RUNCON u:r:hal_fingerprint_default:s0 /vendor/bin/hw/android.hardware.biometrics.fingerprint@2.1-service >/dev/null 2>&1 &" >> $LOG 2>&1
    sleep 5
    FPID=$(pidof android.hardware.biometrics.fingerprint@2.1-service)
    if [ -n "$FPID" ]; then
      echo "$(date) fp HAL alive pid=$FPID uid=$(stat -c %u /proc/$FPID 2>/dev/null) svc=$(getprop init.svc.vendor.fps_hal)" >> $LOG
      sleep 2
      logcat -d 2>/dev/null | grep -E 'Registered android.hardware.biometrics.fingerprint|must be in VINTF|No valid device|openHal HAL module ok|Can.t open' | tail -10 >> $LOG 2>&1
      echo "$(date) silead unix sockets (impl<->fpexts com_silead_fpext):" >> $LOG
      grep -i silead /proc/net/unix >> $LOG 2>&1 || echo "none" >> $LOG
      break
    fi
    echo "$(date) fp HAL attempt $TRY not running - logcat tail below" >> $LOG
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
  echo "$(date) fp diag: dmesg silead/fpexts tail:" >> $LOG
  dmesg 2>/dev/null | grep -iE 'silead|fpexts|silfp' | tail -60 >> $LOG 2>&1
  echo "$(date) fp diag: ROM selinux contexts for silead/fpexts (confirms lost stock labels):" >> $LOG
  grep -inE 'silead|fpexts' /vendor/etc/selinux/vendor_hwservice_contexts /vendor/etc/selinux/vendor_file_contexts 2>/dev/null | head -12 >> $LOG 2>&1
  echo "$(date) fp diag: silead unix sockets:" >> $LOG
  grep -i silead /proc/net/unix >> $LOG 2>&1 || echo "none" >> $LOG
  echo "$(date) fp diag: silead impl logcat (exact failure lines):" >> $LOG
  logcat -d 2>/dev/null | grep -iE 'silfp|silead|sl_fp|mtee|fpext|SileadFingerprint|beanpod|Failed to get socket|accept socket|open dev' | grep -viE 'virtual' | tail -60 >> $LOG 2>&1
  echo "$(date) fp diag: tee dev nodes:" >> $LOG
  ls -laZ /dev/teei_client /dev/teei_config /dev/silead_stub 2>> $LOG >> $LOG 2>&1
  echo "$(date) fp diag: libmtee anywhere on device:" >> $LOG
  find /vendor /system -name 'libmtee*' 2>/dev/null >> $LOG
  echo "(empty = libmtee truly absent; stock dump never shipped it either - red herring)" >> $LOG
  echo "$(date) fp diag: TEE-side evidence (disassembly: -19 is the response status of ioctl(/dev/teei_fp, 0x5402) in the beancpod sender at 0x30F70 of libsl_fp_impl; all local paths return -1000/-1002/-1009):" >> $LOG
  echo "--- dmesg teei/tz/ut ---" >> $LOG
  dmesg 2>/dev/null | grep -iE 'teei|tz_vfs|ut_|microtrust|thh|tee ' | tail -60 >> $LOG 2>&1
  echo "--- /data/vendor/thh (teei_daemon's own dir; TA load state lives here) ---" >> $LOG
  ls -laR /data/vendor/thh 2>/dev/null | head -60 >> $LOG 2>&1
  for f in /data/vendor/thh/tee_log/*; do echo "== $f" >> $LOG; tail -20 "$f" 2>/dev/null >> $LOG 2>&1; done
  echo "--- /dev/silead_stub (stock fp rc chowns it; stock kernel driver creates it - ROM does not) ---" >> $LOG
  ls -laZ /dev/silead_stub >> $LOG 2>&1
  echo "--- keymaster/gatekeeper health (TEE discriminator: if these work, TEE is fine and only the fp TA is broken) ---" >> $LOG
  getprop 2>/dev/null | grep -iE 'keymaster|keymint|gatekeeper' >> $LOG 2>&1
  ls -laZ /dev/ut_keymaster 2>> $LOG >> $LOG 2>&1
  dumpsys keystore 2>/dev/null | head -15 >> $LOG 2>&1
  echo "$(date) fp diag: registration check:" >> $LOG
  logcat -d 2>/dev/null | grep -E 'Registered android.hardware.biometrics.fingerprint|must be in VINTF|No valid device|openHal HAL module ok' | tail -5 >> $LOG 2>&1
) &

# 8a2) framework registration capture: the sensor registry is populated by
# AuthService.onStart -> registerFingerprintSensors (config_biometric_sensors HIDL
# entries + FingerprintService.getDeclaredInstances AIDL instances, with 'virtual'
# unconditionally appended) -> FingerprintService.registerAuthenticators. The v3.8
# device state is: registry empty, BiometricServiceRegistry 'No sensors found',
# only ~16 IVirtualHal waits, and the system buffer rotates within a minute - so
# the registration-time lines must be grabbed the moment they appear. Everything
# is captured UNFILTERED (earlier versions grepped out 'virtual' and erased the
# decisive evidence). What each line discriminates:
#   'Before/After:getDeclaredInstances: a.length=N' - AIDL list actually seen
#   'No fingerprint sensors.' (AuthService)      - BOTH hidl and aidl empty
#   'HIDL sensor configuration format is incorrect.' - config present but parse threw (wrong format/value)
#   'getIFingerprint fqName is mapped'           - framework fell into the virtual dead-end (config resolved empty)
#   FingerprintProvider construction lines       - HIDL path taken (config worked)
(
  I=0
  while [ $I -lt 50 ]; do
    I=$((I+1))
    if logcat -d -b system 2>/dev/null | grep -aq 'getDeclaredInstances'; then
      break
    fi
    sleep 2
  done
  echo "$(date) fp reg capture: waited $((I*2))s for the getDeclaredInstances marker" >> $LOG
  echo "--- framework fingerprint registration (main+system, UNFILTERED) ---" >> $LOG
  logcat -d -b main -b system 2>/dev/null | grep -aE 'AuthService|FingerprintService|FingerprintSensorConfig|HidlFingerprintSensorConfig|FingerprintProvider|BiometricServiceRegistry|HIDL sensor configuration|No fingerprint sensors|getDeclaredInstances|fqName is mapped|IVirtualHal' | head -120 >> $LOG 2>&1
  echo "--- trigger getSingleProvider ('No sensors found' = empty registry proof) ---" >> $LOG
  dumpsys fingerprint >/dev/null 2>&1
  sleep 1
  logcat -d -b system 2>/dev/null | grep -a 'No sensors found' | tail -5 >> $LOG 2>&1
  echo "--- overlay forensics (value actually shipped + ROM overlay priority war) ---" >> $LOG
  echo -n 'grep 0:2:15 in /vendor/overlay/fp_overlay.apk: ' >> $LOG
  grep -ac '0:2:15' /vendor/overlay/fp_overlay.apk >> $LOG 2>&1
  echo "idmap2 dump of our idmap:" >> $LOG
  idmap2 dump --idmap-path /data/resource-cache/vendor@overlay@fp_overlay.apk@idmap 2>&1 | head -20 >> $LOG 2>&1
  echo "--- crash buffer snapshot (AndroidRuntime/FATAL, this boot) ---" >> $LOG
  logcat -d -b crash 2>/dev/null | tail -40 >> $LOG 2>&1
  echo "--- shipped overlay variant (size: mut=3312 static=3326) ---" >> $LOG
  stat -c '%s %n' /vendor/overlay/fp_overlay.apk >> $LOG 2>&1
  for OVL in com.ice.fixpack.fingerprint com.xiaomi.ice.frameworkresoverlay com.xiaomi.ice.frameworkresoverlayext; do
    echo "== cmd overlay dump $OVL" >> $LOG
    cmd overlay dump $OVL 2>&1 | head -20 >> $LOG 2>&1
  done
  echo "--- services framework string markers (detect jag-tree framework patches) ---" >> $LOG
  for ODEX in /system/framework/oat/arm64/services.odex /system/framework/services.jar; do
    if [ -f $ODEX ]; then
      echo "== $ODEX" >> $LOG
      for MARK in getDeclaredInstances 'HIDL sensor configuration' 'No fingerprint sensors' config_biometric_sensors; do
        echo -n "  marker '$MARK': " >> $LOG
        grep -ac "$MARK" $ODEX >> $LOG 2>&1
      done
    fi
  done
  echo "$(date) fp reg capture done" >> $LOG
) &

# 8b) fingerprint TEE live capture: restart the HAL with clean log buffers so the
# teei_daemon-side evidence for the beancpod -19 lands in one window. libteei_daemon_vfs
# logs every TEE file request ('TZ_VFS_OPEN pathname=...') under the [mTEE] tag; the
# secure world logs via teei_log_thread as [TZ_LOG]. TA files confirmed present at
# /vendor/thh/ta (stock-identical) and daemon UUID args are stock-identical, so this
# shows exactly which file/step fails when the fp TA is loaded on demand.
(
  sleep 130
  HAL=android.hardware.biometrics.fingerprint@2.1-service
  echo "$(date) fp tee capture: clearing logcat and restarting $HAL" >> $LOG
  logcat -c 2>/dev/null
  kill $(pidof $HAL) 2>/dev/null
  RC=runcon
  command -v runcon >/dev/null 2>&1 || RC="/data/adb/magisk/busybox runcon"
  su 1000 -c "nohup $RC u:r:hal_fingerprint_default:s0 /vendor/bin/hw/$HAL >/dev/null 2>&1 &"
  sleep 10
  CPID=$(pidof $HAL)
  echo "$(date) fp tee capture: relaunched pid=$CPID uid=$(stat -c %u /proc/$CPID 2>/dev/null) scontext=$(cat /proc/$CPID/attr/current 2>/dev/null)" >> $LOG
  echo "$(date) fp tee capture: daemon vfs/TA evidence (mTEE/TZ_VFS):" >> $LOG
  logcat -d 2>/dev/null | grep -iE 'mTEE|TZ_VFS|silead|silfp|beanpod|teei_fp' | grep -viE 'virtual|Iconify' | tail -80 >> $LOG 2>&1
  echo "--- kernel TZ_LOG / teei tail ---" >> $LOG
  dmesg 2>/dev/null | grep -iE 'TZ_LOG|teei_fp|silead|silfp' | tail -40 >> $LOG 2>&1
  echo "--- avc denials in capture window (SELinux would show here if the relaunched HAL is denied device access) ---" >> $LOG
  dmesg 2>/dev/null | grep -i 'avc' | tail -20 >> $LOG 2>&1
  echo "--- /data/vendor/thh/tee_log ---" >> $LOG
  ls -la /data/vendor/thh/tee_log >> $LOG 2>&1
  for f in /data/vendor/thh/tee_log/*; do echo "== $f" >> $LOG; tail -30 "$f" 2>/dev/null >> $LOG 2>&1; done
  echo "$(date) fp tee capture done" >> $LOG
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
