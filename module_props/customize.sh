SKIPUNZIP=0
ui_print "- ice Props Tweak v1.0"
ui_print "- overrides: ro.logd.size, tel_log_ctrl"
set_perm_recursive "$MODPATH" root root 0755 0644
