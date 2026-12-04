SKIPUNZIP=0
ui_print "- ice mtkpulse v1.1 (stop-guard + spin taming + hot-reload config)"
ui_print "- Usage: su -c 'kill -STOP \$(pidof vendor.mediatek.hardware.mtkpower@1.0-service)'"
ui_print "- Tune CPU: /data/adb/ice_mtkpulse.conf  (ACTIVE_MS=100 CYCLE_MS=1000 TAME=1)"
ui_print "-   edit + save applies within one cycle, no reboot"
ui_print "- Burn = ACTIVE_MS/CYCLE_MS. 40ms/1500ms = ~2.7%"
ui_print "- Log: /data/adb/ice_mtkpulse.log"
set_perm_recursive "$MODPATH/system" root root 0755 0644 2>/dev/null
set_perm "$MODPATH/service.sh" root root 0755
ui_print "- Rollback: disable in Kitsune, or touch /data/adb/modules/ice_mtkpulse/disable"
