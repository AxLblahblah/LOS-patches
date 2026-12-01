SKIPUNZIP=0
ui_print "- ice Fixpack v1.0"
ui_print "- mtkpower quarantine + vtservice stop + DRM restore + zram rescue"
set_perm_recursive "$MODPATH" root root 0755 0644
set_perm "$MODPATH/service.sh" root root 0755
if [ -f "$MODPATH/system/vendor/lib/android.hardware.drm@1.0.so" ]; then
  set_perm "$MODPATH/system/vendor/lib/android.hardware.drm@1.0.so" root root 0644
else
  ui_print "! WARNING: DRM lib missing in zip - widevine fix inactive"
fi
