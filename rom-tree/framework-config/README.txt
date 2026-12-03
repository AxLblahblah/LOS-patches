# Preferred integration (bakes config_biometric_sensors directly into
# framework-res at build time - no runtime RRO, no OMS, no idmap, no
# signature/policy surface at all):
#
#   In the device tree's device.mk (or BoardConfig.mk):
#     DEVICE_PACKAGE_OVERLAYS += device/xiaomi/snow/overlay
#   ...pointing at this directory (rename the path to match the forked tree's
#   layout; if the tree already has a device overlay dir, just add
#   res/values/arrays.xml from this folder into it).
#
# Fallback (if the jag tree builds framework overlays via runtime_resource_overlay
# modules instead, i.e. the auto-RRO mechanism) - keep the directory structure
# but use the sibling Android.bp/AndroidManifest.xml in rro/ instead.
#
# This directory ALSO carries res/values/bools.xml with
# config_useDevInputEventForAudioJack = true (wired 3.5mm headset detection).
# It rides along automatically with either integration path - no extra build
# config needed. Root cause verified from LOS 22.2 source:
# InputManagerService.notifySwitch() gates the jack-event delivery to
# WiredAccessoryManager on exactly this resource, and WiredAccessoryManager's
# extcon observer is dead code, so with the bool false (AOSP default, and
# the jag tree never sets it) no path can ever report a plugged headset.

