#!/system/bin/sh
# ice mtkpulse v1.1 - pulse-guard + spin-thread taming
LOG=/data/adb/ice_mtkpulse.log
CONF=/data/adb/ice_mtkpulse.conf
ACTIVE_MS=100
CYCLE_MS=1000
TAME=1
echo "$(date) ice_mtkpulse v1.1 start (defaults: active=${ACTIVE_MS}ms cycle=${CYCLE_MS}ms)" > $LOG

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

  while :; do
    [ -r "$CONF" ] && . "$CONF"
    P=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
    if [ -z "$P" ]; then sleep 5; continue; fi
    if [ "$TAME" = "1" ] && [ "$P" != "$TAMED_PID" ]; then
      sleep 20
      tamespin "$P"
      TAMED_PID=$P
    fi
    ST=$(awk '{print $3}' /proc/$P/stat 2>/dev/null)
    if [ "$ST" != "T" ]; then sleep 2; continue; fi
    kill -CONT $P 2>>$LOG
    sleep "$(awk "BEGIN{print $ACTIVE_MS/1000}")"
    kill -STOP $P 2>>$LOG
    R=$((CYCLE_MS - ACTIVE_MS))
    [ "$R" -lt 50 ] && R=50
    sleep "$(awk "BEGIN{print $R/1000}")"
  done
) &
