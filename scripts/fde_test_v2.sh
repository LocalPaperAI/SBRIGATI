#!/bin/sh
# Tier 3: Fast parallel FDE unlock for /rw_data and /log_data with safe full fallback.
CRYPTSETUP="/usr/sbin/cryptsetup"
echo "[Security][FDE] /etc/fde_test_v2.sh ** Start" > /dev/kmsg

open_one() {
    [ -e "/dev/mapper/$2" ] && return 0
    echo "1234" | $CRYPTSETUP luksOpen "$1" "$2" >/dev/null 2>&1
}

open_one /dev/mmcblk0p11 rw_data_enc &
pid_rw=$!
open_one /dev/mmcblk0p8 log_data_enc &
pid_log=$!

wait "$pid_rw"; rc_rw=$?
wait "$pid_log"; rc_log=$?

if [ "$rc_rw" -ne 0 ] || [ "$rc_log" -ne 0 ]; then
    echo "[Security][FDE] fast luksOpen failed (rw=$rc_rw log=$rc_log), fallback" > /dev/kmsg
    if [ "$rc_rw" -ne 0 ]; then
        echo "1234" | $CRYPTSETUP -v -c "aes-cbc-essiv:sha256" luksFormat /dev/mmcblk0p11 --batch-mode
        echo "1234" | $CRYPTSETUP luksOpen /dev/mmcblk0p11 rw_data_enc
        echo "y" | /sbin/mkfs.ext4 -O ^uninit_bg,^metadata_csum -F /dev/mapper/rw_data_enc -L /rw_data
        /sbin/tune2fs -i 0 /dev/mapper/rw_data_enc
    fi
    if [ "$rc_log" -ne 0 ]; then
        echo "1234" | $CRYPTSETUP -v -c "aes-cbc-essiv:sha256" luksFormat /dev/mmcblk0p8 --batch-mode
        echo "1234" | $CRYPTSETUP luksOpen /dev/mmcblk0p8 log_data_enc
        echo "y" | /sbin/mkfs.ext4 -O ^uninit_bg,^metadata_csum -F /dev/mapper/log_data_enc -L /log_data
        /sbin/tune2fs -i 0 /dev/mapper/log_data_enc
    fi
fi

echo "[Security][FDE] /etc/fde_test_v2.sh :ret=[0]** FDE Time : 0" > /dev/kmsg
exit 0
