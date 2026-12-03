SKIPUNZIP=0
ui_print "- ice Fixpack v3.12"
ui_print "- mtkpower stub + vtservice stop + DRM restore + zram rescue + fingerprint HAL"
set_perm_recursive "$MODPATH" root root 0755 0644
set_perm "$MODPATH/service.sh" root root 0755
N=0
for L in 1.0 1.1 1.2 1.3 1.4 libprotobuf-cpp-lite-3.9.1; do
  case $L in
    libprotobuf*) F="$MODPATH/system/vendor/lib/$L.so" ;;
    *)            F="$MODPATH/system/vendor/lib/android.hardware.drm@$L.so" ;;
  esac
  if [ -f "$F" ]; then
    set_perm "$F" root root 0644
    N=$((N+1))
  fi
done
if [ "$N" = "6" ]; then
  ui_print "- DRM libs: all 6 present"
else
  ui_print "! WARNING: only $N/6 DRM libs in zip - widevine fix incomplete"
fi
set_perm "$MODPATH/system/vendor/bin/hw/android.hardware.biometrics.fingerprint@2.1-service" root root 0755 u:object_r:hal_fingerprint_default_exec:s0
# fpexts_hal: stock vendor_file_contexts labels this exact binary
# u:object_r:hal_fingerprint_default_exec:s0; the ROM build lost the context
# (vendor_file), so init refused to start it. Ship our copy + relabel it.
set_perm "$MODPATH/system/vendor/bin/hw/vendor.silead.hardware.fingerprintext@1.0-service" root root 0755 u:object_r:hal_fingerprint_default_exec:s0
set_perm "$MODPATH/post-fs-data.sh" root root 0755
# mtkpower stub: init exec's this INSTEAD of the real mtkpower HAL (magic
# mount replace + post-fs-data relabel + sepolicy.rule grants). Inert sleep
# loop - no IMtkPower service, no perfmgr boosts, no CPU burn.
if [ -f "$MODPATH/system/vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service" ]; then
  set_perm "$MODPATH/system/vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service" root root 0755 u:object_r:mtk_hal_power_exec:s0
  ui_print "- mtkpower: real HAL replaced by inert stub (revert: rm the stub in /data/adb/modules/ice_fixpack + reboot)"
fi
if [ -f "$MODPATH/system/vendor/overlay/fp_overlay.apk" ]; then
  ui_print "- fingerprint overlay shipped preinstalled at /vendor/overlay (idmap2 preinstalled policy)"
else
  ui_print "! WARNING: fp_overlay.apk missing - fingerprint needs manual setup"
fi
