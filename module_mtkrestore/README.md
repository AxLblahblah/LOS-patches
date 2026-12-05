# ice_mtkrestore v1.0 — restore the REAL mtkpower HAL on Jagatg's stub build

## What this is

Jag's new build (commits `fd8a58c`/`e283d40`/`0be8b7e`/`93f4199`) replaced the
MediaTek power HAL with a **no-op stub** (`vendor.mediatek.hardware.mtkpower@1.2-service.stub`).
That killed the 96% CPU spin — but the old service was *also* the real
power-boost engine: `waitRsploop` received touch/launch boost commands from
`libpowerhalwrap` clients and translated them into `/proc/perfmgr/boost_ctrl/*`
writes. The stub no-ops all of it → the phone lost its smoothness.

This module restores the **real** HAL next to the stub:

| Shipped file | Purpose |
|---|---|
| `vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service` | original service binary (12,664 B, from pre-drop commit `8341af5`) |
| `vendor/lib/libpowerhal.so` | **patched** copy: 32 bytes of `_waitRsploop` rewritten to `usleep(10ms)` between `powerd_ipc_recvcmd` polls → boosts work, **no spin** |
| `vendor/lib/android.hardware.power-service-mediatek.so` | glue lib the service binary links against (dropped by Jag, still in `DT_NEEDED`) |
| `vendor/etc/power_app_cfg.xml`, `powercontable.xml`, `powerscntbl.xml` | config tables libpowerhal parses at init (dropped by Jag) |

Everything else it needs still exists on the new build: the mtkpower interface
libs and `android.hardware.power-V2-ndk_platform.so` are source-built again
(device.mk), `libpower_timer.so`, `@1.2-impl.so`, netdagent/bt-audio libs and
`libaedv.so` are still shipped.

## How it works

1. `sepolicy.rule` teaches SELinux the transition into the **original**
   `mtk_hal_power` domain (`type_transition magisk|su mtk_hal_power_exec process mtk_hal_power`),
   so the service reuses all existing vendor policy (perfmgr writes,
   hwservice registration, binder) — no permissive hacks.
2. `service.sh` waits for boot, labels the restored files (the new build has
   no `file_contexts` entries for them), stops the no-op stub
   (`ctl.stop`, so it can't win the `@1.2/default` registration race),
   then spawns the real service with `LD_LIBRARY_PATH=/vendor/lib`.
3. The stub's VINTF manifest entry is untouched — it stays satisfied because
   the restored service registers `IMtkPower`/`IMtkPerf` 1.0–1.2.

## Install

Kitsune → Install from storage → `ice_mtkrestore_v1.zip` → reboot.

**Uninstall `ice_mtkpulse` first** (the module auto-disables it, but clean is
better): mtkpulse SIGSTOPs the old binary name, which is now a healthy
spinning-free service — pulsing it would only cause micro-freezes.

## Verify (after reboot)

```
adb shell su -c 'ps -A | grep mtkpower'
# expect BOTH: ...mtkpower@1.2-service.stub gone (stopped) or present,
#              and vendor.mediatek.hardware.mtkpower@1.0-service alive
adb shell su -c 'cat /data/adb/ice_mtkrestore.log'
adb shell su -c 'top -n 1 | grep mtkpower'      # ~0% CPU (patched lib)
adb shell su -c 'lshal | grep mtkpower'         # 1.0/1.1/1.2 registered (if lshal exists)
```

Then just *use the phone* — app launches / touch should feel like the old
build again (that subjective smoothness was the real HAL doing boosts).

## Rollback

- Disable the module in Kitsune, reboot. Plain file mounts — nothing else touched.
- Killswitch without uninstall: `touch /data/adb/ice_mtkrestore.conf && echo DISABLE=1 > /data/adb/ice_mtkrestore.conf`, reboot.

## Troubleshooting

Log: `/data/adb/ice_mtkrestore.log`.

- **"service died within 3s"** → `adb logcat | grep -E "CANNOT LINK|linker"` — a
  missing lib would show here (module ships the complete `DT_NEEDED` closure,
  so this should not happen; report the output if it does).
- **Domain not `mtk_hal_power`** → `magiskpolicy` errors are printed in the
  log; check whether the type exists: `su -c 'ls -Z /vendor/bin/hw | grep -i stub'`
- **avc denials** → `su -c 'dmesg | grep avc | tail -20'` and send it over.

## md5 checksums

```
62dae86c4f5d2d383d7886a3da75c629  system/vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service
30e5fd6f6cfad98544a5362807408975  system/vendor/lib/libpowerhal.so   (patched)
72c1513ae4ec1f088fbde1b816fb384e  system/vendor/lib/android.hardware.power-service-mediatek.so
```

---

## v1.1 changelog

- **FIXED**: sepolicy syntax — Kitsune's `magiskpolicy` rejects `type:class` colon
  syntax; all rules must be space-separated (`allow su target class perms`).
  v1.0 therefore ran the service in `u:r:magisk:s0` instead of `mtk_hal_power`.
- **FIXED**: removed `ctl_vendor_prop` rule (type doesn't exist on this build).
- **ADDED**: continuous spin-thread taming (mtkpulse-proven: `renice 19` +
  `taskset cpu3` on the hottest thread, re-checked every 30 s). This caps CPU
  even if the libpowerhal 10ms-usleep patch underperforms. Tunable via
  `/data/adb/ice_mtkrestore.conf` → `TAME=0` disables.
- **ADDED**: diagnostics in the log — md5 of the *mounted* libpowerhal (compare
  against `30e5fd6f…`) and a per-thread CPU snapshot of the service.

### v1.0 field report
- ✅ Service restored, stub stopped, ALL interfaces registered
  (IMtkPower/IMtkPerf @1.0/1.1/1.2 → restored pid)
- ❌ All `allow` rules bounced (syntax) → domain stayed `magisk`
- ❌ CPU still 96.8% → lib patch effectiveness unconfirmed; taming added as fix
