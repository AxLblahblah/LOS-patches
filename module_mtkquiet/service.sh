#!/system/bin/sh
# ice mtkquiet v1.0 - kill the spinning thread, keep the service alive
LOG=/data/adb/ice_mtkquiet.log
echo "$(date) ice_mtkquiet start" > $LOG

(
  # wait for the mtkpower service to appear (up to 4 min)
  P=""
  i=0
  while [ $i -lt 120 ]; do
    P=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
    [ -n "$P" ] && break
    sleep 2; i=$((i+1))
  done
  if [ -z "$P" ]; then
    echo "$(date) mtkpower service not found (stubbed?) - nothing to do" >> $LOG
    exit 0
  fi
  echo "$(date) service pid=$P" >> $LOG

  snap() {
    for t in /proc/$P/task/*; do
      [ -r "$t/stat" ] || continue
      u=$(awk '{print $14+$15}' "$t/stat" 2>/dev/null)
      echo "$u ${t##*/}"
    done | sort -rn | head -1
  }

  n=0
  while [ $n -lt 10 ]; do
    sleep 60
    S1=$(snap); sleep 3; S2=$(snap)
    U1=${S1%% *}; U2=${S2%% *}; TID=${S2#* }
    GAIN=$((U2 - U1))
    if [ "$GAIN" -lt 200 ]; then
      echo "$(date) pass $n: no spinning thread (max utime gain ${GAIN} ticks) - ok" >> $LOG
      break
    fi
    magiskpolicy --live "allow su mtk_hal_power process sigkill" \
                        "allow magisk mtk_hal_power process sigkill" >> $LOG 2>&1
    kill -9 "$TID" 2>>$LOG
    sleep 1
    if [ -d "/proc/$P/task/$TID" ]; then
      echo "$(date) pass $n: thread $TID (gain $GAIN) still alive after kill?!" >> $LOG
    else
      echo "$(date) pass $n: killed spinning thread $TID (gain $GAIN ticks), service pid=$P alive" >> $LOG
    fi
    n=$((n+1))
  done
  echo "$(date) ice_mtkquiet done" >> $LOG
) &
