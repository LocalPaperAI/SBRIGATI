#!/bin/sh
# Tier 3: Fast parallel journal-aware mount of /rw_data and /log_data.
# Full fsck.ext4 -fy runs automatically if a mount ever fails.

mount_or_recover() {
    dev="$1"; mnt="$2"; opts="$3"; rfile="$4"; bsuper="$5"
    mount -t ext4 -o "$opts" "$dev" "$mnt" >/dev/null 2>&1 && return 0
    echo "[eMMC] mount failed on $dev -> fsck.ext4 -fy" > /dev/kmsg
    /sbin/fsck.ext4 -fy "$dev" > "/tmp/fs_log/$(basename "$dev").log" 2>&1
    rc=$?
    if [ "$rc" != "0" ] && [ "$rc" != "1" ] && [ "$rc" != "2" ]; then
        /sbin/fsck.ext4 -b "$bsuper" -fy "$dev" >> "/tmp/fs_log/$(basename "$dev").log" 2>&1
        rc=$?
    fi
    if [ "$rc" != "0" ] && [ "$rc" != "1" ] && [ "$rc" != "2" ]; then
        /etc/fsck_rw_partition_format.sh "$dev" "ext4" "-E nodiscard -j" "$rfile" "$rc"
    fi
    mount -t ext4 -o "$opts" "$dev" "$mnt" >/dev/null 2>&1
}

mount_or_recover /dev/mapper/rw_data_enc /rw_data "rw,noatime,journal_checksum" "mango-rwdata.tar.gz" "32768" &
p1=$!
mount_or_recover /dev/mapper/log_data_enc /log_data "rw,noatime,journal_checksum" "none" "8193" &
p2=$!
wait "$p1"; wait "$p2"

if [ ! -d /rw_data/app_data ]; then
    echo "[eMMC] /rw_data/app_data missing -> extracting mango-rwdata.tar.gz" > /dev/kmsg
    if [ -f /etc/mango-rwdata.tar.gz ]; then
        tar xf /etc/mango-rwdata.tar.gz -C /rw_data >/dev/null 2>&1
        sync
    fi
fi

echo "*** Last Shutdown 0 (fast-journal)" > /tmp/fs_log/fsck.log
exit 0
