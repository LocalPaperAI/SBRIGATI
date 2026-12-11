#!/bin/sh
# Tier 2: Fast SMACK setup for Gen5W_L (works with BOTH stock esinit and Tier 3 fastboot esinit).
# - Runs full recursive /rw_data + /log_data labeling ONCE, then writes /rw_data/.fastboot_smack_v1.
# - On subsequent boots, skips the 45 recursive tree walks (~1.5s on Apollo Lake) while still
#   applying transient /dev & /media/usb labels and preserving the SINON permissive override.

if [ -f /etc/smackhi ]; then
    CHECK_UNECE1=$(cat /sys/module/micom/parameters/optUNECE 2>/dev/null)
    [ "$CHECK_UNECE1" = "0" ] && echo "1" > /sys/fs/smackfs/bringup-switch 2>/dev/null
    exit 5
fi

apply_dev_labels() {
    [ -e /dev/i2c-1 ] && /sbin/chsmack -L -a "System::i2c-1" /dev/i2c-1 2>/dev/null
    [ -e /dev/ttyIAP20 ] && /sbin/chsmack -L -a "System::iap20" /dev/ttyIAP20 2>/dev/null
    [ -e /dev/mfd-iap2 ] && /sbin/chsmack -L -a "System::iap20" /dev/mfd-iap2 2>/dev/null
    [ -e /dev/i2c-0 ] && /sbin/chsmack -L -a "System::rvmsvmcamera" /dev/i2c-0 2>/dev/null
    [ -e /dev/i2c-5 ] && /sbin/chsmack -L -a "System::rvmsvmcamera" /dev/i2c-5 2>/dev/null
    [ -e /dev/i2c-6 ] && /sbin/chsmack -L -a "System::indoorcamera" /dev/i2c-6 2>/dev/null
    [ -e /dev/ttyS1 ] && /sbin/chsmack -L -a "System::micominterface" /dev/ttyS1 2>/dev/null
    [ -e /dev/ttyS0 ] && /sbin/chsmack -L -a "System::bluetooth" /dev/ttyS0 2>/dev/null
    [ -e /dev/ttyGPS ] && /sbin/chsmack -L -a "System::GPS" /dev/ttyGPS 2>/dev/null
    [ -e /dev/spidevDMB ] && /sbin/chsmack -L -a "System::euradio" /dev/spidevDMB 2>/dev/null
    [ -e /media/usb ] && /sbin/chsmack -t -a "App::usbautomount" /media/usb 2>/dev/null
    [ -e /tmp/resolv.conf ] && /sbin/chsmack -a "App::connman" /tmp/resolv.conf 2>/dev/null
}

apply_bringup_override() {
    # Preserve SINON SMACK permissive override (required for SSH, IONIQ Control, wireless CarPlay bridge)
    [ -e /sys/fs/smackfs/bringup-switch ] && echo "1" > /sys/fs/smackfs/bringup-switch 2>/dev/null || true
    [ -e /smack/bringup-switch ] && echo "1" > /smack/bringup-switch 2>/dev/null || true
}

STAMP="/rw_data/.fastboot_smack_v1"
if [ -f "$STAMP" ]; then
    if [ ! -f /run/.fastboot_smack_done ]; then
        apply_dev_labels
        apply_bringup_override
    fi
    echo "finish check_label_final" > /dev/kmsg
    exit 0
fi

echo "start dir_labeling" > /dev/kmsg
apply_dev_labels

dir_label_if_needed() {
    [ -e "$1" ] || return 0
    cur=$(attr -Sq -g SMACK64 "$1" 2>/dev/null)
    if [ "$cur" = "$2" ]; then
        if [ ! -d "$1" ] || [ "$(attr -Sq -g SMACK64TRANSMUTE "$1" 2>/dev/null)" = "TRUE" ]; then
            return 0
        fi
    fi
    /sbin/chsmack -L -ra "$2" "$1" 2>/dev/null
    [ -d "$1" ] && /sbin/chsmack -L -rt "$1" 2>/dev/null
}

for pair in \
    "/rw_data/app_data/common/thumbup:Data::commonthumbup" \
    "/rw_data/app_data/common/SVM:Data::commonsvm" \
    "/rw_data/app_data/common/AppPhev:Data::commonphev" \
    "/rw_data/app_data/provisionInformation.dat:Data::provisioninfo" \
    "/rw_data/app_data/provisionInformation.dat.bak:Data::tms" \
    "/rw_data/app_data/provisionTable.dat:Data::tms" \
    "/rw_data/app_data/Mofgen2:Data::tms" \
    "/rw_data/app_data/Remote:Data::tms" \
    "/rw_data/app_data/TmsGIS:Data::tms" \
    "/rw_data/app_data/TmsValetMode:Data::tms" \
    "/rw_data/app_data/TmsMCS:Data::tms" \
    "/rw_data/app_data/TmsVRM:Data::tms" \
    "/rw_data/app_data/TmsVcrmApp:Data::tms" \
    "/rw_data/app_data/AppMediaPlayer:Data::mediaplayer" \
    "/rw_data/usr_data:Data::mediaplayer" \
    "/rw_data/app_data/UsmUserProfile:Data::usmuserprofile" \
    "/rw_data/app_data/vbt:Data::bluetooth" \
    "/rw_data/navi_data:Data::navi" \
    "/rw_data/app_data/AppEURadio:Data::euradio" \
    "/log_data/vcrm:Log::dlt_vcrm" \
    "/rw_data/var/core:Log::dlt" \
    "/log_data/kernel:Log::dlt" \
    "/log_data/telematics:Log::dlt_vcrm" \
    "/log_data/TroubleShoot:Log::dlt" \
    "/log_data/connection:Log::dlt" \
    "/log_data/dltlog:Log::dlt_vcrm" \
    "/log_data/ramoops:Log::dlt" \
    "/log_data/standarddlt:Log::dlt" \
    "/log_data/idtc:Log::idtc" \
    "/log_data/CaptureImage:Log::engineermode" \
    "/log_data/log:Log::engineermode" \
    "/log_data/DTCResult:Log::engineermode" \
    "/log_data/mof:Log::tms" \
    "/log_data/backtrace:Log::backtrace" \
    "/log_data/AppUpgrade:Log::upgrade" \
    "/log_data/BT:Log::bluetooth" \
    "/log_data/navi_log:Log::navi" \
    "/log_data/AppMPAutoTest:Log::mpautotest" \
    "/log_data/micommanager_userspace:Log::micommanager"; do
    dir_label_if_needed "${pair%%:*}" "${pair#*:}"
done

if [ -d /update ]; then
    mkdir -p /update/usb/bin 2>/dev/null || true
    for ub in /update/usb/bin/AppUpgrade /update/usb/bin/AppScomoUpgrade; do
        [ -f "$ub" ] || touch "$ub" 2>/dev/null || true
        /sbin/chsmack -e "App::upgrade" "$ub" 2>/dev/null || true
    done
fi

: > "$STAMP" 2>/dev/null || true

echo "start check_label_final" > /dev/kmsg
apply_bringup_override
echo "finish check_label_final" > /dev/kmsg
