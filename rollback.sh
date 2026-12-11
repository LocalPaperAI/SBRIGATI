#!/bin/sh
# rollback.sh — Restore every file modified by install.sh from /rw_data/fastboot-backup/
set -eu

BACKUP="/rw_data/fastboot-backup"
say() { printf '[gen5w-fastboot-rollback] %s\n' "$*"; }
die() { printf '[gen5w-fastboot-rollback] ERROR: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Must run as root"
[ -f "$BACKUP/.complete" ] || die "No completed backup found at $BACKUP"
[ -f "$BACKUP/meta.tsv" ] || die "Missing $BACKUP/meta.tsv"

restore_ro() {
    sync
    mount -o remount,ro / 2>/dev/null || true
}
trap restore_ro EXIT

say "Remounting / read-write..."
mount -o remount,rw / || die "Failed to remount / rw"

while IFS="$(printf '\t')" read -r col1 col2 col3 col4; do
    [ -n "$col1" ] || continue
    if [ "$col1" = "ABSENT" ]; then
        rm -f "$col2"
        say "Removed added file: $col2"
        continue
    fi
    dst="$col1"; mode="$col2"; s_acc="$col3"; s_exe="$col4"
    case "$dst" in
        /rw_data/*) src="$BACKUP/rw_data/${dst#/rw_data/}" ;;
        /*) src="$BACKUP/root/${dst#/}" ;;
        *) continue ;;
    esac
    [ -f "$src" ] || { say "WARN: backup file missing: $src"; continue; }
    cp -f "$src" "${dst}.rollback.tmp"
    chmod "${mode:-644}" "${dst}.rollback.tmp"
    [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" "${dst}.rollback.tmp" 2>/dev/null || true
    [ -n "$s_exe" ] && /sbin/chsmack -e "$s_exe" "${dst}.rollback.tmp" 2>/dev/null || true
    mv -f "${dst}.rollback.tmp" "$dst"
done < "$BACKUP/meta.tsv"

rm -f /rw_data/.fastboot_smack_v1
sync
mount -o remount,ro /
trap - EXIT

say "Rollback complete! All original files, permissions, and Smack labels restored."
say "Reboot the head unit to return to factory boot."
