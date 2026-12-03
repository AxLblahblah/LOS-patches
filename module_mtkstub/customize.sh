SKIPUNZIP=0
ui_print "- ice mtkpower stub v1.0"
ui_print "- replacing mtkpower service with no-op ELF"
set_perm_recursive "$MODPATH" root root 0755 0644
set_perm "$MODPATH/system/vendor/bin/hw/vendor.mediatek.hardware.mtkpower@1.0-service" root root 0755
