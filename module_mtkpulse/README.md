# ice mtkpulse - make `kill -STOP` on mtkpower safe

SIGSTOP freezes the whole service (all threads incl. binder). Framework and
camera clients that call IMtkPower then block until the process runs again -
long enough block = watchdog soft reboot (the crash you saw).

This module watches for the service in state `T` (stopped) and pulses it:
SIGCONT for ACTIVE_MS, SIGSTOP for the rest of CYCLE_MS. Queued binder calls
complete within one cycle, so nothing hangs. The spinning thread only runs
during the pulse window: ~96% -> ~10% of one core (ACTIVE_MS/CYCLE_MS duty).

Tuning via /data/adb/ice_mtkpulse.conf:
  ACTIVE_MS=100   # awake window per pulse
  CYCLE_MS=1000   # full cycle length

Tradeoffs vs module_mtkpowerfix (libpowerhal sleep-poll patch):
- pulse: ~10% core burn, up to CYCLE_MS latency on power hints (tiny jank)
- patch: ~0% burn, no latency, no scripts needed
The patch is the better permanent fix; this module exists for the manual
kill -STOP workflow. Do NOT kill -9 the service - that always freezes.
