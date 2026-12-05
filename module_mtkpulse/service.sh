#!/system/bin/sh
# ice mtkpulse v1.2 - pulse-guard + spin taming + adaptive, screen-aware duty
#   v1.2 changes (battery):
#     - IDLE_MS (default 4000): when the service is NOT stopped, we only poll
#       its state every 4s instead of 2s -> fewer CPU wakeups
#     - screen-aware pulses: when the LCD backlight is 0 (screen off), pulses
#       drop to SCREEN_ACTIVE_MS every SCREEN_CYCLE_MS (default 40ms/5000ms =
#       0.8% duty instead of 10%) -> far less standby burn, deep sleep kept
#     - DISABLE=1 in conf stops the loop entirely (killswitch without uninstall)
#   Everything stays hot-reloadable via /data/adb/ice_mtkpulse.conf
LOG=/data/adb/ice_mtkpulse.log
CONF=/data/adb/ice_mtkpulse.conf
ACTIVE_MS=100
CYCLE_MS=1000
IDLE_MS=4000
SCREEN_ACTIVE_MS=40
SCREEN_CYCLE_MS=5000
TAME=1
DISABLE=0
echo "$(date) ice_mtkpulse v1.2 start (active=${ACTIVE_MS}ms cycle=${CYCLE_MS}ms idle=${IDLE_MS}ms screen=${SCREEN_ACTIVE_MS}ms/${SCREEN_CYCLE_MS}ms)" > $LOG

(
  magiskpolicy --live \
    "allow su mtk_hal_power process { sigstop sigcont sigkill signal setsched }" \
    "allow magisk mtk_hal_power process { sigstop sigcont sigkill signal setsched }" \
    "allow su mtk_hal_power dir *" "allow su mtk_hal_power file *" \
    "allow magisk mtk_hal_power dir *" "allow magisk mtk_hal_power file *" >> $LOG 2>&1

  TAMED_PID=""
  tamespin() {
    P=$1
    T=$(for t in /proc/$P/task/*; do
          [ -r "$t/stat" ] || continue
          u=$(awk '{print $14+$15}' "$t/stat" 2>/dev/null); echo "$u ${t##*/}"
        done | sort -rn | head -1)
    TU=${T%% *}; TID=${T#* }
    renice -n 19 -p "$TID" >/dev/null 2>&1 && taskset -p 8 "$TID" >/dev/null 2>&1 \
      && echo "$(date) tamed spin thread tid=$TID (utime=$TU): nice 19 + cpu3" >> $LOG
  }

  screenoff() {
    B=$(cat /sys/class/leds/lcd-backlight/brightness 2>/dev/null)
    [ -n "$B" ] && [ "$B" = "0" ]
  }

  while :; do
    [ -r "$CONF" ] && . "$CONF"
    [ "$DISABLE" = "1" ] && { sleep 30; continue; }
    P=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
    if [ -z "$P" ]; then sleep 5; continue; fi
    if [ "$TAME" = "1" ] && [ "$P" != "$TAMED_PID" ]; then
      sleep 20
      tamespin "$P"
      TAMED_PID=$P
    fi
    ST=$(awk '{print $3}' /proc/$P/stat 2>/dev/null)
    if [ "$ST" != "T" ]; then
      sleep "$(awk "BEGIN{print $IDLE_MS/1000}")"
      continue
    fi
    if screenoff; then
      A=$SCREEN_ACTIVE_MS; C=$SCREEN_CYCLE_MS
    else
      A=$ACTIVE_MS; C=$CYCLE_MS
    fi
    kill -CONT $P 2>>$LOG
    sleep "$(awk "BEGIN{print $A/1000}")"
    kill -STOP $P 2>>$LOG
    R=$((C - A))
    [ "$R" -lt 50 ] && R=50
    sleep "$(awk "BEGIN{print $R/1000}")"
  done
) &
