SKIPUNZIP=0
ui_print "- ice mtkpower spin fix v2.0 (corrected _waitRsploop patch)"

TARGET=/vendor/lib/libpowerhal.so
EXPECT=44653c04b5b8b59742b3fc4b5c4bec99
if [ ! -f "$TARGET" ]; then
  abort "! $TARGET not found - not the expected ROM?"
fi
GOT=$(md5sum "$TARGET" | cut -d' ' -f1)
ui_print "- on-device md5: $GOT"
if [ "$GOT" != "$EXPECT" ]; then
  abort "! libpowerhal.so md5 mismatch - this patch is built for md5 $EXPECT. Aborting for safety."
fi
ui_print "- md5 matches, installing v2 patched lib (loop head BL to 10ms usleep thunk)"
set_perm_recursive "$MODPATH/system" root root 0755 0644
ui_print "- Reboot to apply. Verify with: top  (mtkpower service should sit at ~0%)"
