SKIPUNZIP=0
ui_print "- ice Fixpack v1.4"
ui_print "- mtkpower quarantine + vtservice stop + DRM restore + zram rescue"
set_perm_recursive "$MODPATH" root root 0755 0644
set_perm "$MODPATH/service.sh" root root 0755
N=0
for L in 1.0 1.1 1.2 1.3 1.4; do
  F="$MODPATH/system/vendor/lib/android.hardware.drm@$L.so"
  if [ -f "$F" ]; then
    set_perm "$F" root root 0644
    N=$((N+1))
  fi
done
if [ "$N" = "5" ]; then
  ui_print "- DRM interface libs: all 5 present"
else
  ui_print "! WARNING: only $N/5 DRM libs in zip - widevine fix incomplete"
fi
