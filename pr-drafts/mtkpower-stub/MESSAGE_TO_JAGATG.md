## mtkpower HAL busy-spins one core on ice (LOS 22.2) — proposed fix: switch to the 1.2 no-op stub

Hi! I'm running your LOS 22.2 build on a Redmi A1+ (ice) with root. Found and diagnosed the main lag source, and prepared a fix. (I can't open PRs from this session, so this issue + my fork branches carry everything — happy if you cherry-pick or pull from the forks.)

### Diagnosis
- `vendor.mediatek.hardware.mtkpower@1.0-service` burns ~96% of one core from boot, forever. Thread is `waitRsploop` (libpowerhal.so mini-symtab), syscall = `running`, no blocking fds.
- It's MIUI powerd glue: libpowerhal listens on abstract socket `@com.mediatek.powerhald` (`/proc/net/unix`: listening SOCK_STREAM, **zero clients** on LineageOS) and spins waiting for a peer that never comes.
- Killing it hard-freezes the system (framework binder clients block on the registered interface; screen-off ANR/watchdog). `persist.vendor.powerhal.enable=0` doesn't help.
- `compatibility_matrix.xml` declares mtkpower `optional="false"`, so it can't simply be dropped either.

### Proposed fix (blossom's approach)
Swap in the **LineageOS no-op stub** `vendor.mediatek.hardware.mtkpower@1.2-service.stub` already in `hardware/mediatek` (`hidl/mtkpower/1.2/default/`). It registers the same IMtkPower/IMtkPerf interfaces as no-ops, so VINTF matrix/manifest and `power-default.xml` stay untouched, and it forwards MTKPOWER_HINT_AUDIO_POWER to the AIDL HAL when present.

### Ready-made commits (1 commit per repo)
- Device tree, branch `vibe/mtkpower-stub-2e378a` on my fork: https://github.com/AxLblahblah/android_device_xiaomi_ice/commits/vibe/mtkpower-stub-2e378a
  - device.mk: add `vendor.mediatek.hardware.mtkpower@1.2-service.stub`
  - proprietary-files.txt: drop the 1.0 service binary + 2 rcs
  - sepolicy/vendor/file_contexts: label the stub `mtk_hal_power_exec`
  - Patch: https://github.com/AxLblahblah/LOS-patches/raw/main/pr-drafts/mtkpower-stub/0001-device-ice-Switch-power-HAL-to-the-mtkpower-1.2-no-op-stub.patch
- Blobs repo, same branch name: https://github.com/AxLblahblah/proprietary_android_device_xiaomi_ice/commits/vibe/mtkpower-stub-2e378a
  - ice-vendor.mk: drop only the 1.0 service binary + its 2 init rcs (interface libs @1.0/@1.1/@1.2 and `power-default.xml` kept)
  - Patch: https://github.com/AxLblahblah/LOS-patches/raw/main/pr-drafts/mtkpower-stub/0002-ice-Drop-the-spinning-mtkpower-1.0-HAL-blobs.patch

Both are single commits on top of `lineage-22.2`; `git am` should apply them cleanly.

Thanks for maintaining ice!
