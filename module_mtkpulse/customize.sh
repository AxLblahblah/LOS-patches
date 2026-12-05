SKIPUNZIP=0
ui_print "- ice mtkpulse v1.2 (stop-guard + spin taming + battery-aware duty)"
ui_print "- Usage: su -c 'kill -STOP \$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)'"
ui_print "- Screen off -> pulses drop to 40ms/5000ms (0.8% duty = battery saver)"
ui_print "- Tune: /data/adb/ice_mtkpulse.conf (ACTIVE_MS CYCLE_MS IDLE_MS"
ui_print "-        SCREEN_ACTIVE_MS SCREEN_CYCLE_MS TAME DISABLE) - no reboot"
ui_print "- Killswitch: echo DISABLE=1 > /data/adb/ice_mtkpulse.conf"
ui_print "- Log: /data/adb/ice_mtkpulse.log"
set_perm_recursive "$MODPATH/system" root root 0755 0644 2>/dev/null
set_perm "$MODPATH/service.sh" root root 0755
ui_print "- Rollback: disable in Kitsune, or touch /data/adb/modules/ice_mtkpulse/disable"
