SKIPUNZIP=0
ui_print "- ice mtkrestore v1.0 (restore the REAL mtkpower 1.0 HAL)"
ui_print "- Restores the power-boost engine Jag's stub build removed:"
ui_print "-   original 1.0-service binary + glue lib + 3 power XML tables"
ui_print "-   + PATCHED libpowerhal.so (10ms usleep in _waitRsploop ->"
ui_print "-    boosts return, NO 96% CPU spin)"
ui_print "- Runs in the original mtk_hal_power SELinux domain (type_transition)"
ui_print "- Stops the no-op stub so it cannot win the @1.2/default race"
ui_print "- Auto-disables ice_mtkpulse if installed (it would SIGSTOP us)"
ui_print "- Log: /data/adb/ice_mtkrestore.log"
set_perm_recursive "$MODPATH/system/vendor/bin" root root 0755 0755 2>/dev/null
set_perm_recursive "$MODPATH/system/vendor/lib" root root 0755 0644 2>/dev/null
set_perm_recursive "$MODPATH/system/vendor/etc" root root 0755 0644 2>/dev/null
set_perm "$MODPATH/service.sh" root root 0755
ui_print "- Rollback: disable module in Kitsune (plain file mounts - safe)"
ui_print "- Killswitch: /data/adb/ice_mtkrestore.conf -> DISABLE=1"
