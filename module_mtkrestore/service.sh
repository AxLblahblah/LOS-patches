#!/system/bin/sh
# ice mtkrestore v1.1 - restore the REAL mtkpower 1.0 HAL on Jagatg's stub build
#   - ships: original 1.0-service binary, glue lib, 3 power XML tables,
#     and a PATCHED libpowerhal.so (_waitRsploop 10ms usleep experiment)
#   - v1.1: FIXED magiskpolicy syntax (space-separated, no colons),
#     added mtkpulse-proven spin-thread taming (nice 19 + cpu3) as
#     belt-and-braces so CPU stays low even if the lib patch underperforms
# Killswitch: /data/adb/ice_mtkrestore.conf with DISABLE=1
MODDIR=${0%/*}
LOG=/data/adb/ice_mtkrestore.log
CONF=/data/adb/ice_mtkrestore.conf
SVC=/vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service
SVCNAME=vendor.mediatek.hardware.mtkpower@1.0-service

log() { echo "$(date) $*"; }
log "===== ice_mtkrestore v1.1 starting ====="

[ -r "$CONF" ] && . "$CONF"
if [ "$DISABLE" = "1" ]; then log "DISABLE=1 in $CONF - not starting"; exit 0; fi

# mtkpulse must NOT run against the restored service (it SIGSTOPs the old
# binary name - which is now our healthy restored service)
if [ -d /data/adb/modules/ice_mtkpulse ] && [ ! -f /data/adb/modules/ice_mtkpulse/disable ]; then
  touch /data/adb/modules/ice_mtkpulse/disable
  log "WARNING: ice_mtkpulse auto-disabled (would SIGSTOP the restored service)."
fi

# live policy (same statements as sepolicy.rule, magiskpolicy CLI syntax)
magiskpolicy --live \
  "type_transition magisk mtk_hal_power_exec process mtk_hal_power" \
  "type_transition su mtk_hal_power_exec process mtk_hal_power" \
  "allow magisk mtk_hal_power process { transition siginh rlimitinh }" \
  "allow su mtk_hal_power process { transition siginh rlimitinh }" \
  "allow magisk mtk_hal_power_exec file { read open getattr map execute }" \
  "allow su mtk_hal_power_exec file { read open getattr map execute }" \
  "allow mtk_hal_power mtk_hal_power_exec file { entrypoint read open getattr map execute }" \
  "allow magisk mtk_hal_power process setsched" \
  "allow magisk magisk process setsched" \
  "allow magisk * file relabelfrom" \
  "allow magisk mtk_hal_power_exec file relabelto" \
  "allow magisk vendor_file file relabelto" \
  "allow magisk vendor_configs_file file relabelto" \
  "allow mtk_hal_power vendor_configs_file file { read open getattr map }" \
  "allow mtk_hal_power unlabeled file { read open getattr map }" \
  "allow magisk ctl_default_prop property_service set" \
  >> "$LOG" 2>&1 || log "WARN: some magiskpolicy rules failed (see above)"
log "policies applied"

# wait for boot (max ~4 min)
N=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$N" -lt 120 ]; do
  sleep 2; N=$((N+1))
done
log "boot_completed=$(getprop sys.boot_completed) (waited $((N*2))s)"

# label the restored files
chcon u:object_r:mtk_hal_power_exec:s0 "$SVC" 2>/dev/null \
  && log "labelled $SVC mtk_hal_power_exec" || log "WARN: chcon service binary failed"
chcon u:object_r:vendor_file:s0 /vendor/lib/libpowerhal.so 2>/dev/null
chcon u:object_r:vendor_file:s0 /vendor/lib/android.hardware.power-service-mediatek.so 2>/dev/null
chcon u:object_r:vendor_configs_file:s0 /vendor/etc/power_app_cfg.xml 2>/dev/null
chcon u:object_r:vendor_configs_file:s0 /vendor/etc/powercontable.xml 2>/dev/null
chcon u:object_r:vendor_configs_file:s0 /vendor/etc/powerscntbl.xml 2>/dev/null

# DIAGNOSTIC: which libpowerhal is actually visible (mounted view)?
log "mounted libpowerhal.so md5: $(md5sum /vendor/lib/libpowerhal.so 2>/dev/null | cut -d' ' -f1) (patched = 30e5fd6f6cfad98544a5362807408975)"

# data-side config dir (lib prefers /data/vendor/powerhal/power_app_cfg.xml)
mkdir -p /data/vendor/powerhal 2>/dev/null
chmod 0775 /data/vendor/powerhal 2>/dev/null
[ -f /data/vendor/powerhal/power_app_cfg.xml ] || \
  cp -f "$MODDIR/system/vendor/etc/power_app_cfg.xml" /data/vendor/powerhal/ 2>/dev/null

# stop the no-op stub so @1.2::IMtkPower|IMtkPerf/default is free for us
STUB_SVC=""
for f in /vendor/etc/init/*.rc /vendor/etc/init/hw/*.rc; do
  if grep -q "mtkpower@1.2-service.stub" "$f" 2>/dev/null; then
    STUB_SVC=$(sed -n 's/^service \([^ ]*\).*/\1/p' "$f" | head -n 1)
    break
  fi
done
if [ -n "$STUB_SVC" ]; then
  setprop ctl.stop "$STUB_SVC" && log "requested stop of stub service: $STUB_SVC" \
    || log "WARN: ctl.stop $STUB_SVC failed (stub keeps @1.2; 1.0/1.1 unaffected)"
  sleep 2
else
  log "stub rc not found - continuing"
fi

# idempotency
PID=$(pidof "$SVCNAME")
if [ -z "$PID" ]; then
  LD_LIBRARY_PATH=/vendor/lib setsid "$SVC" >/dev/null 2>&1 &
  sleep 3
  PID=$(pidof "$SVCNAME")
  if [ -z "$PID" ]; then
    log "ERROR: service died within 3s - check logcat for CANNOT LINK / avc denials"
    exit 1
  fi
  log "started pid=$PID"
fi
log "pid=$PID domain=$(cat /proc/$PID/attr/current 2>/dev/null)"

# ---- spin-thread taming (mtkpulse-proven): nice 19 + cpu3 on the hottest
# thread whenever it burns >2% of a core over the check window ----
(
  TAMED_TID=""
  LAST_TICKS=0
  while :; do
    [ -r "$CONF" ] && . "$CONF"
    [ "$TAME" = "0" ] && { sleep 60; continue; }
    P=$(pidof "$SVCNAME")
    [ -n "$P" ] || { sleep 15; LAST_TICKS=0; TAMED_TID=""; continue; }
    HOT=""
    HOTV=0
    for t in /proc/$P/task/*; do
      V=$(awk '{print $14+$15}' "$t/stat" 2>/dev/null) || continue
      [ -n "$V" ] || continue
      [ "$V" -gt "$HOTV" ] && { HOTV=$V; HOT="${t##*/}"; }
    done
    if [ -n "$HOT" ] && [ "$HOT" != "$TAMED_TID" ]; then
      # new hottest thread: record baseline, tame it anyway (costs nothing)
      renice -n 19 -p "$HOT" >/dev/null 2>&1 \
        && taskset -p 8 "$HOT" >/dev/null 2>&1 \
        && { echo "$(date) tamed spin thread tid=$HOT (ticks=$HOTV): nice 19 + cpu3" >> $LOG; TAMED_TID=$HOT; }
    elif [ -n "$HOT" ]; then
      D=$((HOTV - LAST_TICKS))
      # 300 ticks/s per core; >60 ticks over 30s window = >2% burn -> re-pin
      if [ "$D" -gt 60 ]; then
        renice -n 19 -p "$HOT" >/dev/null 2>&1
        taskset -p 8 "$HOT" >/dev/null 2>&1
        echo "$(date) re-tamed tid=$HOT (+$D ticks in 30s)" >> $LOG
      fi
    fi
    LAST_TICKS=$HOTV
    sleep 30
  done
) &

sleep 5
if [ -n "$PID" ] && [ -d "/proc/$PID" ]; then
  log "health: still alive after 8s - OK"
  log "thread CPU snapshot:"
  top -n 1 -H -b 2>/dev/null | grep "$PID" >> "$LOG" 2>&1
else
  log "health: process gone - restore FAILED"
fi

if command -v lshal >/dev/null 2>&1; then
  lshal 2>/dev/null | grep -i mtkpower >> "$LOG" 2>&1
fi
log "===== done. verify: ps -A | grep mtkpower ; top -n 1 -H -b | grep mtkpower ====="
