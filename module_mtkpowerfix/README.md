# ice mtkpower spin fix (module-side binary patch)

`libpowerhal.so` (the lib inside `vendor.mediatek.hardware.mtkpower@1.0-service`)
busy-spins one core at ~96%: its `_waitRsploop` function tight-loops on
`powerd_ipc_recvcmd` (MIUI powerd IPC, no peer on LineageOS).

This module replaces `/vendor/lib/libpowerhal.so` (magic-mount, same path/label)
with a copy where `_waitRsploop` now does `usleep(10ms)` between polls.
The service binary, rc, SELinux domain and HIDL interfaces are untouched,
so nothing that killed/killed-by-freeze applies: camera keeps working,
screen off/on works, interfaces stay registered.

Install-time safety: `customize.sh` md5-checks the on-device blob
(`44653c04b5b8b59742b3fc4b5c4bec99`) and aborts on mismatch.

Rollback: disable the module (Kitsune app) or
`touch /data/adb/modules/ice_mtkpowerfix/disable` in recovery, reboot.
