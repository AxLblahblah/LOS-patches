# ice mtkpulse v1.1 - make `kill -STOP` on mtkpower safe

Watches for the service in state `T` (stopped) and pulses it: SIGCONT for
ACTIVE_MS, SIGSTOP for the rest of CYCLE_MS. Queued binder calls complete
within one cycle - no freeze, no screen-off hang, no watchdog reboot.

v1.1 additions:
- Spin-thread taming: one-time per boot, renices the spinning thread to 19
  and pins it to cpu3 (only that TID - binder threads stay normal priority),
  so awake windows don't cause jank. Disable with TAME=0.
- Hot-reload: /data/adb/ice_mtkpulse.conf is re-sourced every cycle.
  Change values, save, applied within one cycle. No reboot.

## Tuning ladder (burn = ACTIVE_MS/CYCLE_MS)

| ACTIVE_MS | CYCLE_MS | burn | worst power-hint wait |
|-----------|----------|------|-----------------------|
| 100 | 1000 | 10% | 1s   (v1.0 default) |
| 50  | 1000 | 5%  | 1s   |
| 40  | 1500 | 2.7%| 1.5s (recommended sweet spot) |
| 30  | 2000 | 1.5%| 2s   (screen-off may feel slow) |

Measure real burn:
  P=$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)
  A=$(awk '{print $14+$15}' /proc/$P/stat); sleep 60
  B=$(awk '{print $14+$15}' /proc/$P/stat); echo "duty: $(( (B-A) / 60 ))%"

The better permanent fix remains module_mtkpowerfix (libpowerhal sleep-poll
patch: ~0% burn, zero latency, no scripts). Do NOT kill -9 the service.
