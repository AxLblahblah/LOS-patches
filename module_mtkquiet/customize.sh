SKIPUNZIP=0
ui_print "- ice mtkquiet v1.0 (thread-kill, service stays alive)"
set_perm_recursive "$MODPATH/system" root root 0755 0644 2>/dev/null
set_perm "$MODPATH/service.sh" root root 0755
ui_print "- After reboot check: cat /data/adb/ice_mtkquiet.log"
ui_print "- Rollback: disable module in Kitsune (or touch /data/adb/modules/ice_mtkquiet/disable)"
