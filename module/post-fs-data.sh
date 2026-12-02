#!/system/bin/sh
# ice Fixpack v1.9 - post-fs-data: fix selinux labels of module-shipped
# binaries/libs before init starts the services (magic mount labels new
# /vendor files as system_file, which breaks the HAL domain transition)
LOG=/data/local/tmp/ice_fixpack.log
echo "$(date) fixpack post-fs-data start" >> $LOG

FP=/vendor/bin/hw/android.hardware.biometrics.fingerprint@2.1-service
if [ -f "$FP" ]; then
  chcon u:object_r:hal_fingerprint_default_exec:s0 "$FP" 2>> $LOG \
    && echo "$(date) fp service relabeled" >> $LOG \
    || echo "$(date) fp service relabel FAILED" >> $LOG
else
  echo "$(date) fp service binary missing" >> $LOG
fi
