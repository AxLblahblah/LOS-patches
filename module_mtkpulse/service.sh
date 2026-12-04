#!/system/bin/sh
# ice mtkpulse v1.0 - keep a SIGSTOPped mtkpower service responsive
LOG=/data/adb/ice_mtkpulse.log
CONF=/data/adb/ice_mtkpulse.conf
ACTIVE_MS=100
CYCLE_MS=1000
[ -r "$CONF" ] && . "$CONF"
echo "$(date) ice_mtkpulse start (active=${ACTIVE_MS}ms cycle=${CYCLE_MS}ms)" > $LOG

(
  magiskpolicy --live \
    "allow su mtk_hal_power process { sigstop sigcont sigkill signal }" \
    "allow magisk mtk_hal_power process { sigstop sigcont sigkill signal }" \
    "allow su mtk_hal_power dir *" "allow su mtk_hal_power file *" \
    "allow magisk mtk_hal_power dir *" "allow magisk mtk_hal_power file *" >> $LOG 2>&1

  while :; do
    P=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
    if [ -z "$P" ]; then
      sleep 5
      continue
    fi
    ST=$(awk '{print $3}' /proc/$P/stat 2>/dev/null)
    if [ "$ST" != "T" ]; then
      # not stopped - nothing to guard
      sleep 2
      continue
    fi
    # wake it so queued binder calls get served, then freeze again
    kill -CONT $P 2>>$LOG
    sleep "$(awk "BEGIN{print $ACTIVE_MS/1000}")"
    kill -STOP $P 2>>$LOG
    R=$((CYCLE_MS - ACTIVE_MS))
    [ "$R" -lt 50 ] && R=50
    sleep "$(awk "BEGIN{print $R/1000}")"
  done
) &
