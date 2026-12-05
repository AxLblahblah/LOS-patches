#!/system/bin/sh
# ice mtkrestore v1.0 - restore the REAL mtkpower 1.0 HAL on Jagatg's stub build
#   - ships: original 1.0-service binary, glue lib, 3 power XML tables,
#     and a PATCHED libpowerhal.so (_waitRsploop sleeps 10ms between polls:
#     boosts work, no 96% spin)
#   - spawns the service into its ORIGINAL mtk_hal_power SELinux domain
#     via type_transition, so all existing vendor policy just works
#   - the no-op stub (1.2) is stopped first so it cannot win @1.2/default
# Killswitch: /data/adb/ice_mtkrestore.conf with DISABLE=1
MODDIR=${0%/*}
LOG=/data/adb/ice_mtkrestore.log
CONF=/data/adb/ice_mtkrestore.conf
SVC=/vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service
SVCNAME=vendor.mediatek.hardware.mtkpower@1.0-service

log() { echo "$(date) $*"; }
log "===== ice_mtkrestore v1.0 starting ====="

[ -r "$CONF" ] && . "$CONF"
if [ "$DISABLE" = "1" ]; then log "DISABLE=1 in $CONF - not starting"; exit 0; fi

# mtkpulse must NOT run against the restored service (it SIGSTOPs the old
# binary name - which is now a healthy, spinning-free service)
if [ -d /data/adb/modules/ice_mtkpulse ] && [ ! -f /data/adb/modules/ice_mtkpulse/disable ]; then
  touch /data/adb/modules/ice_mtkpulse/disable
  log "WARNING: ice_mtkpulse auto-disabled (would SIGSTOP the restored service)."
  log "         It stays mounted until next reboot; remove it in Kitsune."
fi

# live policy (belt & braces next to sepolicy.rule; errors go to the log)
magiskpolicy --live \
  "type_transition magisk mtk_hal_power_exec process mtk_hal_power" \
  "type_transition su mtk_hal_power_exec process mtk_hal_power" \
  "allow magisk mtk_hal_power:process { transition siginh rlimitinh }" \
  "allow su mtk_hal_power:process { transition siginh rlimitinh }" \
  "allow magisk mtk_hal_power_exec:file { read open getattr map execute }" \
  "allow su mtk_hal_power_exec:file { read open getattr map execute }" \
  "allow mtk_hal_power mtk_hal_power_exec:file { entrypoint read open getattr map execute }" \
  "allow magisk * file relabelfrom" \
  "allow magisk mtk_hal_power_exec:file relabelto" \
  "allow magisk vendor_file:file relabelto" \
  "allow magisk vendor_configs_file:file relabelto" \
  "allow mtk_hal_power vendor_configs_file:file { read open getattr map }" \
  "allow mtk_hal_power unlabeled:file { read open getattr map }" \
  "allow magisk ctl_default_prop property_service set" \
  "allow magisk ctl_vendor_prop property_service set" \
  >> "$LOG" 2>&1 || log "WARN: some magiskpolicy rules failed (see above)"
log "policies applied"

# wait for boot (max ~4 min)
N=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$N" -lt 120 ]; do
  sleep 2; N=$((N+1))
done
log "boot_completed=$(getprop sys.boot_completed) (waited $((N*2))s)"

# label the restored files (new build does not ship them -> no file_contexts hits)
chcon u:object_r:mtk_hal_power_exec:s0 "$SVC" 2>/dev/null \
  && log "labelled $SVC mtk_hal_power_exec" || log "WARN: chcon service binary failed"
chcon u:object_r:vendor_file:s0 /vendor/lib/libpowerhal.so 2>/dev/null
chcon u:object_r:vendor_file:s0 /vendor/lib/android.hardware.power-service-mediatek.so 2>/dev/null
chcon u:object_r:vendor_configs_file:s0 /vendor/etc/power_app_cfg.xml 2>/dev/null
chcon u:object_r:vendor_configs_file:s0 /vendor/etc/powercontable.xml 2>/dev/null
chcon u:object_r:vendor_configs_file:s0 /vendor/etc/powerscntbl.xml 2>/dev/null

# data-side config dir (lib prefers /data/vendor/powerhal/power_app_cfg.xml;
# also doubles as a user-tunable override)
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
  log "stub rc not found - continuing (worst case stub keeps @1.2/default)"
fi

# idempotency: already running?
OLD=$(pidof "$SVCNAME")
if [ -n "$OLD" ]; then
  log "restored service already running pid=$OLD - nothing to do"
  exit 0
fi

# spawn (exec transition fires here: magisk -> mtk_hal_power)
LD_LIBRARY_PATH=/vendor/lib setsid "$SVC" >/dev/null 2>&1 &
sleep 3
NEW=$(pidof "$SVCNAME")
if [ -n "$NEW" ]; then
  log "started pid=$NEW domain=$(cat /proc/$NEW/attr/current 2>/dev/null)"
else
  log "ERROR: service died within 3s - check logcat for CANNOT LINK / avc denials"
  exit 1
fi

sleep 5
if [ -n "$NEW" ] && [ -d "/proc/$NEW" ]; then
  log "health: still alive after 8s - OK"
else
  log "health: process gone - restore FAILED"
fi

if command -v lshal >/dev/null 2>&1; then
  lshal 2>/dev/null | grep -i mtkpower >> "$LOG" 2>&1
fi
log "===== done. verify: ps -A | grep mtkpower ; lshal | grep mtkpower ====="
