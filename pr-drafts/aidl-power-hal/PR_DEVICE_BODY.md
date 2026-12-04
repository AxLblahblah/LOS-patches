## Replace the permanently-spinning mtkpower HAL with the AOSP AIDL power HAL

### The bug

On ice, the only power HAL that runs is the stock MTK `vendor.mediatek.hardware.mtkpower@1.0-service`. Analysis of its `libpowerhal.so` (32-bit, from the dump) shows its `waitRsploop` worker busy-spins **forever at ~96% of one core** on this ROM:

- The lib runs MTK's "powerd slave" IPC server (`powerd_ipc_*`, `socketConnect`) and listens on abstract socket `@com.mediatek.powerhald` — a **server with no clients** on LineageOS (its MIUI-side peer, the `libpowerhalwrap` users, doesn't exist here)
- The spin is pure userspace, `syscall = running`, no perfmgr fds — it burns one of four cores + battery continuously
- `persist.vendor.powerhal.enable=0` does not stop it; killing the process **freezes the phone** (system_server binder waiters block on the dead-but-registered service and watchdog out; screen-off then never completes)

### The fix (2 commits, testable separately)

**Commit 1 — `ice: Add AOSP AIDL power HAL`** (safe, additive)
- Adds `android.hardware.power-service.example` (stock AOSP/LOS AIDL service, `IPower/default` v5, ships its own init rc + VINTF fragment)
- sepolicy `file_contexts` entry for the binary
- Note: the stale AIDL **v2** `vendor/etc/vintf/manifest/power-default.xml` blob fragment must go (see companion blobs PR), or it collides with the example service's own v5 fragment at the same path

**Commit 2 — `ice: Retire spinning mtkpower HAL`** (the actual CPU fix)
- `compatibility_matrix.xml`: `vendor.mediatek.hardware.mtkpower` `optional="false"` → `optional="true"`
- `manifest.xml`: drop the mtkpower 1.2 declaration
- `proprietary-files.txt`: stop shipping the service binary + its two init rcs + the stale fragment

With commit 2, `libpowerhal` never runs: no spin, ~25% of total CPU and the associated battery drain reclaimed. system_server is fully served by the AIDL HAL.

### Testing
- Built by the maintainers on the build server (this is untested on hardware; the example service is the same code other devices run)
- Commit 1 alone is zero-risk (additive). Commit 2 is the one to watch: if some vendor component hard-binds `IMtkPower`/`IMtkPerf`, watch `logcat` for binder failures after flashing — the `optional=true` matrix change means VINTF won't block boot, but a misbehaving client would show in logs

Companion blobs PR: see companion PR (branch `vibe/aidl-power-hal-2e378a` in proprietary_android_device_xiaomi_ice)
