# ice_mtkpowerfix v2.0 — corrected libpowerhal `_waitRsploop` patch (OLD build)

Mounts a patched `vendor/lib/libpowerhal.so` over the original (md5-verified at
install, aborts on mismatch). Magisk applies the mount at post-fs-data, **before**
vendor HALs start, so the mtkpower service started by init loads the patched lib.

## v1 vs v2 — why v1 never worked

The v1 patch was misencoded (wrong register setup: `movs r4,#0; str r5,[r4]` =
NULL store; and the loop tail lost 2 bytes) and **was never field-validated** —
the 2026-12-05 field test on the stub build (mtkrestore v1.0) showed 96.8% CPU
with the v1 lib mounted, and analysis of the original function bytes confirmed
the corruption.

v2 fully decodes the original 30-byte `_waitRsploop`:

```
push {r4,r5,r7,lr}
mov  r5, r0
movs r0, #0
mov  r4, r1
str  r0, [r5]          ; *buf = 0
loop:
bl   <thunk 0x14f78>   ; NEW: usleep(10000)
mov  r0, r5
mov  r1, r4
blx  powerd_ipc_recvcmd ; re-encoded for the moved address
ldr  r0, [r5]
cmp  r0, #0
beq  loop
pop  {r4,r5,r7,pc}
```

plus a 10-byte thunk in a verified zero-filled code cave at va `0x14f78`:

```
movw r0, #0x2710   ; 10000
blx  usleep@plt    ; 0x2D5A0
bx   lr
```

Every branch is verified by decode-back (and the encoder reproduces the
original `blx recvcmd` bytes bit-for-bit before patching). Trade-off: the
`adds r0,#1 / beq exit` error-exit path was dropped to make room — on a
persistent recvcmd error the thread now sleeps in 10ms loops instead of
exiting (harmless; init kills the service on shutdown).

## Result if it works

- mtkpower service at ~0% CPU, **fully alive** — no `kill -STOP` needed,
  no mtkpulse needed, full boost functionality, best possible battery.
- Then: disable `ice_mtkpulse` (keep as fallback for a few days first).

## Install / verify / rollback

Kitsune → Install from storage → `ice_mtkpowerfix_v2.zip` → reboot.

```
adb shell su -c 'top -n 1 -H -b | grep mtkpower'   # expect ~0%, not 96%
adb shell su -c 'top -n 1 -b | grep mtkpower'
```

If CPU is still ~96% after reboot: re-enable mtkpulse (`rm /data/adb/modules/ice_mtkpulse/disable`)
and use the STOP workflow as before — nothing lost.

Rollback: disable module, reboot (service then loads the original lib).

**Only for the OLD (real-HAL) build.** On Jag's stub build the installer aborts
(`libpowerhal.so` absent) — use `ice_mtkrestore` there instead.
