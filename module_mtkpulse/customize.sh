SKIPUNZIP=0
ui_print "- ice mtkpulse v1.0 (stop-guard for manual kill -STOP)"
ui_print "- Workflow: su -c 'kill -STOP \$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)'"
ui_print "- The module pulses it awake so the phone never freezes while stopped."
ui_print "- Optional config: /data/adb/ice_mtkpulse.conf  (ACTIVE_MS=100 CYCLE_MS=1000)"
ui_print "- Log: /data/adb/ice_mtkpulse.log"
set_perm_recursive "$MODPATH/system" root root 0755 0644 2>/dev/null
set_perm "$MODPATH/service.sh" root root 0755
ui_print "- Rollback: disable in Kitsune, or touch /data/adb/modules/ice_mtkpulse/disable"
