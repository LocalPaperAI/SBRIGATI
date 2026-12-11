#!/bin/sh
# install.sh — Live-patching, checksum-safe, 100%-reversible Gen5W_L Fastboot installer
# Target: Hyundai IONIQ 6 / Gen5W_L (CE_E.EUR.S5W_L.001.001.260128, optUNECE=1)
#
# Modes:
#   --tier1                    App & UI layer only (zero brick risk; no systemd/esinit changes)
#   --safe          (default)  Tier 1 + Tier 2 (keeps esinit, FDE, fsck, fstab, sinon SSH & watchdogd stock)
#   --full --i-understand-risk Tier 1 + Tier 2 + Tier 3 (replaces PID 1 esinit/FDE/fsck/fstab; soft-brick risk!)
#
# Options:
#   --dry-run                  Preview every change without modifying any files
#   --keep-all-plugins         Leave the 6 EU-inapplicable AssistantWindow .pluginspec files intact
#   --force                    Bypass firmware AppLauncher SHA-256 fingerprint check
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
BACKUP="/rw_data/fastboot-backup"
EXPECTED_APPLAUNCHER_SHA256="c8d6d56bc254ad0731e81f40bd83aa9b3be6b49bcbd8efb291157a06c4a84268"

MODE="safe"
DRY_RUN=0
FORCE=0
KEEP_PLUGINS=0
ACK_RISK=0

for arg in "$@"; do
    case "$arg" in
        --tier1) MODE="tier1" ;;
        --safe) MODE="safe" ;;
        --full) MODE="full" ;;
        --i-understand-risk) ACK_RISK=1 ;;
        --dry-run) DRY_RUN=1 ;;
        --keep-all-plugins) KEEP_PLUGINS=1 ;;
        --force) FORCE=1 ;;
        -h|--help)
            sed -n '2,14p' "$0"
            exit 0
            ;;
        *) echo "Unknown option: $arg" >&2; exit 2 ;;
    esac
done

say() { printf '[gen5w-fastboot] %s\n' "$*"; }
die() { printf '[gen5w-fastboot] ERROR: %s\n' "$*" >&2; exit 1; }

if [ "$MODE" = "full" ] && [ "$ACK_RISK" -ne 1 ] && [ "$DRY_RUN" -ne 1 ]; then
    die "--full modifies PID 1 (/lib/systemd/esinit), LUKS unlock, and fstab (soft-brick risk if real-hardware behavior differs). Re-run with: --full --i-understand-risk (or use default --safe mode)."
fi

[ "$(id -u)" -eq 0 ] || die "Must run as root"
[ "$(uname -m)" = "x86_64" ] || die "Unexpected architecture: $(uname -m)"
[ -x /app/bin/AppLauncher ] || die "/app/bin/AppLauncher not found (not a Gen5W_L unit?)"
[ -d /rw_data ] || die "/rw_data is not mounted"
[ -f "$SCRIPT_DIR/config/applaunch-config.json" ] || die "Missing config/applaunch-config.json"
[ -f "$SCRIPT_DIR/scripts/patch_unit.awk" ] || die "Missing scripts/patch_unit.awk"

ACTUAL_SHA=$(sha256sum /app/bin/AppLauncher | awk '{print $1}')
if [ "$ACTUAL_SHA" != "$EXPECTED_APPLAUNCHER_SHA256" ]; then
    if [ "$FORCE" -eq 1 ]; then
        say "WARNING: AppLauncher SHA256 differs ($ACTUAL_SHA), continuing due to --force"
    else
        die "Firmware mismatch! Expected AppLauncher SHA256 $EXPECTED_APPLAUNCHER_SHA256 (CE_E.EUR.S5W_L.001.001.260128), got $ACTUAL_SHA. Pass --force only if you verified compatibility."
    fi
else
    say "Firmware verified: CE_E.EUR.S5W_L.001.001.260128"
fi

say "Selected mode: $MODE (dry_run=$DRY_RUN, keep_all_plugins=$KEEP_PLUGINS)"

# ---------------------------------------------------------------------------
# Backup & atomic install helpers
# ---------------------------------------------------------------------------
DO_BACKUP=0
if [ "$DRY_RUN" -eq 0 ]; then
    if [ ! -f "$BACKUP/.complete" ]; then
        DO_BACKUP=1
        mkdir -p "$BACKUP/root" "$BACKUP/rw_data"
        : > "$BACKUP/meta.tsv"
        say "Creating pristine one-time backup in $BACKUP ..."
    else
        say "Existing factory backup found in $BACKUP (preserving untouched)"
    fi
fi

backup_target() {
    dst="$1"
    [ "$DO_BACKUP" -eq 1 ] || return 0
    if [ ! -f "$dst" ]; then
        printf 'ABSENT\t%s\n' "$dst" >> "$BACKUP/meta.tsv"
        return 0
    fi
    case "$dst" in
        /rw_data/*) bdst="$BACKUP/rw_data/${dst#/rw_data/}" ;;
        /*) bdst="$BACKUP/root/${dst#/}" ;;
        *) return 0 ;;
    esac
    # Avoid duplicating backup entries if a file is touched twice
    if [ ! -f "$bdst" ]; then
        mkdir -p "$(dirname "$bdst")"
        cp -p "$dst" "$bdst"
        mode=$(stat -c '%a' "$dst" 2>/dev/null || echo 644)
        s_acc=$(attr -Sq -g SMACK64 "$dst" 2>/dev/null || echo "_")
        s_exe=$(attr -Sq -g SMACK64EXEC "$dst" 2>/dev/null || echo "")
        printf '%s\t%s\t%s\t%s\n' "$dst" "$mode" "$s_acc" "$s_exe" >> "$BACKUP/meta.tsv"
    fi
}

install_file() {
    src="$1"; dst="$2"; mode="$3"; desc="$4"
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  [INSTALL] %-72s (%s)\n' "$dst" "$desc"
        return 0
    fi
    backup_target "$dst"
    s_acc="_"; s_exe=""
    if [ -f "$dst" ]; then
        s_acc=$(attr -Sq -g SMACK64 "$dst" 2>/dev/null || echo "_")
        s_exe=$(attr -Sq -g SMACK64EXEC "$dst" 2>/dev/null || echo "")
    fi
    mkdir -p "$(dirname "$dst")"
    cp -f "$src" "${dst}.fastboot.tmp"
    chmod "$mode" "${dst}.fastboot.tmp"
    [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" "${dst}.fastboot.tmp" 2>/dev/null || true
    [ -n "$s_exe" ] && /sbin/chsmack -e "$s_exe" "${dst}.fastboot.tmp" 2>/dev/null || true
    mv -f "${dst}.fastboot.tmp" "$dst"
}

write_text_file() {
    dst="$1"; mode="$2"; desc="$3"; content="$4"
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  [WRITE]   %-72s (%s)\n' "$dst" "$desc"
        return 0
    fi
    backup_target "$dst"
    s_acc="_"; s_exe=""
    if [ -f "$dst" ]; then
        s_acc=$(attr -Sq -g SMACK64 "$dst" 2>/dev/null || echo "_")
        s_exe=$(attr -Sq -g SMACK64EXEC "$dst" 2>/dev/null || echo "")
    fi
    mkdir -p "$(dirname "$dst")"
    printf '%s' "$content" > "${dst}.fastboot.tmp"
    chmod "$mode" "${dst}.fastboot.tmp"
    [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" "${dst}.fastboot.tmp" 2>/dev/null || true
    [ -n "$s_exe" ] && /sbin/chsmack -e "$s_exe" "${dst}.fastboot.tmp" 2>/dev/null || true
    mv -f "${dst}.fastboot.tmp" "$dst"
}

patch_unit_file() {
    unit="$1"; shift
    [ -f "$unit" ] || return 0
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  [PATCH]   %-72s (%s)\n' "$unit" "systemd unit"
        return 0
    fi
    backup_target "$unit"
    s_acc=$(attr -Sq -g SMACK64 "$unit" 2>/dev/null || echo "_")
    s_exe=$(attr -Sq -g SMACK64EXEC "$unit" 2>/dev/null || echo "")
    mode=$(stat -c '%a' "$unit" 2>/dev/null || echo 644)
    awk "$@" -f "$SCRIPT_DIR/scripts/patch_unit.awk" "$unit" > "${unit}.fastboot.tmp"
    chmod "$mode" "${unit}.fastboot.tmp"
    [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" "${unit}.fastboot.tmp" 2>/dev/null || true
    [ -n "$s_exe" ] && /sbin/chsmack -e "$s_exe" "${unit}.fastboot.tmp" 2>/dev/null || true
    mv -f "${unit}.fastboot.tmp" "$unit"
}

patch_home_qml() {
    qfile="$1"
    [ -f "$qfile" ] || return 0
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  [PATCH]   %-72s (async off-screen Home pages)\n' "$qfile"
        return 0
    fi
    backup_target "$qfile"
    s_acc=$(attr -Sq -g SMACK64 "$qfile" 2>/dev/null || echo "_")
    mode=$(stat -c '%a' "$qfile" 2>/dev/null || echo 644)
    sed \
        -e 's#//                asynchronous: AppHomeModel.currentHomeAdvancedPageIdx == index || index == 0 ? false : true;#                asynchronous: (index !== 0 \&\& AppHomeModel.currentHomeAdvancedPageIdx !== index)#' \
        -e 's#displayMarginBeginning: homepage.width\*(totalPagesNormalMode + 1)#displayMarginBeginning: 0#' \
        -e 's#homepage.positionViewAtIndex(2,ListView.Beginning)#// fastboot: avoid eager page-2 instantiation at boot#' \
        "$qfile" > "${qfile}.fastboot.tmp"
    chmod "$mode" "${qfile}.fastboot.tmp"
    [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" "${qfile}.fastboot.tmp" 2>/dev/null || true
    mv -f "${qfile}.fastboot.tmp" "$qfile"
}

patch_widget_qml() {
    qfile="$1"
    [ -f "$qfile" ] || return 0
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  [PATCH]   %-72s (async Home sub-widgets)\n' "$qfile"
        return 0
    fi
    backup_target "$qfile"
    s_acc=$(attr -Sq -g SMACK64 "$qfile" 2>/dev/null || echo "_")
    mode=$(stat -c '%a' "$qfile" 2>/dev/null || echo 644)
    awk '
        { print }
        /^[ \t]*id: (loadMap|load|evLoader|loaderAvwidget)[ \t]*$/ {
            if (!seen[$0]++) {
                match($0, /^[ \t]*/)
                print substr($0, 1, RLENGTH) "asynchronous: true"
            }
        }
    ' "$qfile" > "${qfile}.fastboot.tmp"
    chmod "$mode" "${qfile}.fastboot.tmp"
    [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" "${qfile}.fastboot.tmp" 2>/dev/null || true
    mv -f "${qfile}.fastboot.tmp" "$qfile"
}

restore_ro() {
    sync
    mount -o remount,ro / 2>/dev/null || true
}

if [ "$DRY_RUN" -eq 0 ]; then
    trap restore_ro EXIT
    say "Remounting / read-write..."
    mount -o remount,rw / || die "Failed to remount / rw"
fi

# ===========================================================================
# TIER 1: App & UI Layer (Zero Brick Risk)
# ===========================================================================
say "=== Tier 1: App & UI Layer ==="

install_file "$SCRIPT_DIR/config/applaunch-config.json" /rw_data/applaunch-config.json 644 "native AppLauncher groups"
install_file "$SCRIPT_DIR/scripts/AppLauncher.sh" /app/bin/AppLauncher.sh 755 "Qt5 V4 JIT + Group 2-7 pause gate"

# Throttle DLT boot log flood (ContextLogLevel = 2)
if [ -f /rw_data/dlt/dlt.conf ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  [PATCH]   %-72s (ContextLogLevel=2, LoggingMode=0)\n' "/rw_data/dlt/dlt.conf"
    else
        backup_target /rw_data/dlt/dlt.conf
        s_acc=$(attr -Sq -g SMACK64 /rw_data/dlt/dlt.conf 2>/dev/null || echo "_")
        sed \
            -e 's/^ContextLogLevel[ \t]*=.*/ContextLogLevel = 2/' \
            -e 's/^ForceContextLogLevelAndTraceStatus[ \t]*=.*/ForceContextLogLevelAndTraceStatus = 1/' \
            -e 's/^LoggingMode[ \t]*=.*/LoggingMode = 0/' \
            /rw_data/dlt/dlt.conf > /rw_data/dlt/dlt.conf.fastboot.tmp
        chmod 644 /rw_data/dlt/dlt.conf.fastboot.tmp
        [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" /rw_data/dlt/dlt.conf.fastboot.tmp 2>/dev/null || true
        mv -f /rw_data/dlt/dlt.conf.fastboot.tmp /rw_data/dlt/dlt.conf
    fi
fi

# Async Home QML + sub-widgets (stock + ioniqapp if present)
patch_home_qml /app/share/AppHomeScreen/qml_eco3.0/HomeScreen/QHMI_HomeScreenMain_Advanced.qml
patch_home_qml /rw_data/ioniqapp/qml/QHMI_HomeScreenMain_Advanced.qml
patch_widget_qml /app/share/AppHomeScreen/qml_eco3.0/HomeScreen/Screen_HomeScreen_Widget_Advanced.qml

# Faster skip_confirm retry cadence if ioniqapp QML is installed
for _cf in \
    /rw_data/ioniqapp/qml/Screen_AppStandbyClock_Confirm_Profile.qml \
    /rw_data/ioniqapp/qml/Screen_AppStandbyClock_Confirm.qml; do
    [ -f "$_cf" ] || continue
    if [ "$DRY_RUN" -eq 1 ]; then
        printf '  [PATCH]   %-72s (50ms skip_confirm cadence)\n' "$_cf"
    else
        backup_target "$_cf"
        s_acc=$(attr -Sq -g SMACK64 "$_cf" 2>/dev/null || echo "_")
        sed \
            -e 's/interval: 150/interval: 50/g' \
            -e 's/ticks === 10 || ticks === 16 || ticks === 22 || ticks === 30/(ticks >= 7 \&\& ticks % 2 === 0)/g' \
            -e 's/ticks >= 34/ticks >= 90/g' \
            "$_cf" > "${_cf}.fastboot.tmp"
        chmod 644 "${_cf}.fastboot.tmp"
        [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" "${_cf}.fastboot.tmp" 2>/dev/null || true
        mv -f "${_cf}.fastboot.tmp" "$_cf"
    fi
done

# Optional EU IONIQ 6 dead-plugin trim
if [ "$KEEP_PLUGINS" -eq 0 ]; then
    for dp in \
        /app/plugins/CCSSportsWidget/CCSSportsWidget.pluginspec \
        /app/plugins/DriverTalkWidget/DriverTalkWidget.pluginspec \
        /app/plugins/PHEVVehicleOSDWidget/PHEVVehicleOSDWidget.pluginspec \
        /app/plugins/WorldCupWidget/WorldCupWidget.pluginspec \
        /app/plugins/OlympicsWidget/OlympicsWidget.pluginspec \
        /app/plugins/NModeAwWidget/NModeAwWidget.pluginspec; do
        [ -f "$dp" ] && write_text_file "$dp" 644 "disable inapplicable EU plugin" ""
    done
fi

# ===========================================================================
# TIER 2: systemd UI Gate & Smack Cache (Very Low Risk; sinon SSH & watchdogd UNGATED!)
# ===========================================================================
if [ "$MODE" = "safe" ] || [ "$MODE" = "full" ]; then
    say "=== Tier 2: systemd UI Gate & Smack Cache ==="

    install_file "$SCRIPT_DIR/scripts/smack_setup.sh" /etc/smack_setup.sh 700 "cached Smack setup + SINON override"
    install_file "$SCRIPT_DIR/config/fastboot-ui-ready.service" /etc/systemd/system/fastboot-ui-ready.service 644 "zero-fork UI ready gate"

    # Critical-path units (safe with BOTH stock esinit and Tier 3 esinit)
    patch_unit_file /lib/systemd/system/smack.mount -v default_deps_no=1
    patch_unit_file /lib/systemd/system/dbus.socket -v default_deps_no=1
    patch_unit_file /lib/systemd/system/dbus.service -v default_deps_no=1 -v set_after="dbus.socket" -v nice="-10"
    patch_unit_file /lib/systemd/system/pas-daemon.service -v default_deps_no=1 -v set_after="dbus.service" -v nice="-10"
    patch_unit_file /lib/systemd/system/AudioManager.service -v add_after="ApplicationLauncher.service" -v nice="5"

    if [ "$MODE" = "safe" ]; then
        # With stock esinit, keep smack.service -> smack-setup.service -> micom -> AppLauncher order
        patch_unit_file /lib/systemd/system/dlt.service -v default_deps_no=1 -v set_after="__CLEAR__" -v nice="15"
        patch_unit_file /lib/systemd/system/smack.service -v default_deps_no=1 -v set_after="smack.mount"
        patch_unit_file /lib/systemd/system/smack-setup.service -v default_deps_no=1 -v set_after="smack.service"
        patch_unit_file /lib/systemd/system/Dbuslaunch.service -v default_deps_no=1 -v set_after="__CLEAR__" -v nice="-10"
        patch_unit_file /lib/systemd/system/dbus-com.lge.car.micom.service \
            -v default_deps_no=1 -v set_after="dbus.service smack-setup.service" -v nice="-10"
        patch_unit_file /lib/systemd/system/ApplicationLauncher.service \
            -v default_deps_no=1 -v set_after="Dbuslaunch.service dbus-com.lge.car.micom.service" -v nice="-10"
    fi

    # Defer 15 non-UI background daemons behind fastboot-ui-ready.service
    # NOTE: sinon.service (SSH lifeline) and watchdogd.service (MCU watchdog) are deliberately NOT gated!
    patch_unit_file /lib/systemd/system/carplay_iAP2.service \
        -v remove_before="ApplicationLauncher.service" \
        -v add_after="fastboot-ui-ready.service" -v add_wants="fastboot-ui-ready.service" -v nice="15"
    patch_unit_file /lib/systemd/system/CryptoService.service \
        -v remove_before="ApplicationLauncher.service" \
        -v add_after="fastboot-ui-ready.service" -v add_wants="fastboot-ui-ready.service" -v nice="15"
    patch_unit_file /lib/systemd/system/busybox-syslog.service \
        -v remove_exec_post="/etc/hkmc_sysinfo.sh" \
        -v add_after="fastboot-ui-ready.service" -v add_wants="fastboot-ui-ready.service" -v nice="15"
    patch_unit_file /lib/systemd/system/busybox-klogd.service \
        -v remove_exec_pre="sleep" \
        -v add_after="fastboot-ui-ready.service" -v add_wants="fastboot-ui-ready.service" -v nice="15"
    patch_unit_file /lib/systemd/system/vbtd.service \
        -v add_after="fastboot-ui-ready.service" -v add_wants="fastboot-ui-ready.service" -v nice="10"

    for svc in \
        dlt-system.service \
        connman.service \
        iptables-manager.service \
        MediaBrowser.service \
        credman.service \
        mediamanager.service \
        nua.service \
        mof.service \
        usb-automount.service \
        carplay_mdnsd.service \
        auditd.service; do
        patch_unit_file "/lib/systemd/system/$svc" \
            -v add_after="fastboot-ui-ready.service" -v add_wants="fastboot-ui-ready.service" -v nice="15"
    done

    # Neutralize 6 unused no-op systemd generators (keep fstab + sysv intact!)
    for gen in \
        systemd-dbus1-generator \
        systemd-debug-generator \
        systemd-gpt-auto-generator \
        systemd-hibernate-resume-generator \
        systemd-rc-local-generator \
        systemd-system-update-generator; do
        gp="/lib/systemd/system-generators/$gen"
        [ -f "$gp" ] && write_text_file "$gp" 755 "no-op unused generator" "$(printf '#!/bin/sh\nexit 0\n')"
    done
fi

# ===========================================================================
# TIER 3: Early Boot PID 1 esinit + Parallel FDE/Mount (ADVANCED — opt-in --full)
# ===========================================================================
if [ "$MODE" = "full" ]; then
    say "=== Tier 3 (ADVANCED): Parallel esinit + FDE + Mounts ==="

    install_file "$SCRIPT_DIR/scripts/esinit" /lib/systemd/esinit 755 "parallel PID 1 esinit"
    install_file "$SCRIPT_DIR/scripts/fde_test_v2.sh" /etc/fde_test_v2.sh 755 "parallel LUKS unlock"
    install_file "$SCRIPT_DIR/scripts/fsck_rw_partitions_v2_fde.sh" /etc/fsck_rw_partitions_v2_fde.sh 755 "parallel journal-aware ext4 mount"
    install_file "$SCRIPT_DIR/config/fstab_emmc_fde" /etc/fstab_emmc_fde 644 "noauto for esinit-mounted partitions"
    install_file "$SCRIPT_DIR/scripts/Dbuslaunch.sh" /app/bin/Dbuslaunch.sh 755 "skip duplicate session D-Bus"

    # Silence nonexistent weston-keyboard respawn spam
    if [ -f /etc/xdg/weston/weston_1920.ini ] && ! grep -q '^\[input-method\]' /etc/xdg/weston/weston_1920.ini 2>/dev/null; then
        if [ "$DRY_RUN" -eq 1 ]; then
            printf '  [PATCH]   %-72s (disable weston-keyboard respawn)\n' "/etc/xdg/weston/weston_1920.ini"
        else
            backup_target /etc/xdg/weston/weston_1920.ini
            s_acc=$(attr -Sq -g SMACK64 /etc/xdg/weston/weston_1920.ini 2>/dev/null || echo "_")
            cp -f /etc/xdg/weston/weston_1920.ini /etc/xdg/weston/weston_1920.ini.fastboot.tmp
            printf '\n[input-method]\npath=\n' >> /etc/xdg/weston/weston_1920.ini.fastboot.tmp
            chmod 644 /etc/xdg/weston/weston_1920.ini.fastboot.tmp
            [ -n "$s_acc" ] && /sbin/chsmack -a "$s_acc" /etc/xdg/weston/weston_1920.ini.fastboot.tmp 2>/dev/null || true
            mv -f /etc/xdg/weston/weston_1920.ini.fastboot.tmp /etc/xdg/weston/weston_1920.ini
        fi
    fi

    # Tier 3 systemd critical-path skips (backed by Tier 3 esinit)
    patch_unit_file /lib/systemd/system/systemd-remount-fs.service -v remove_exec_pre="/bin/mount -a"
    patch_unit_file /lib/systemd/system/smack.service \
        -v default_deps_no=1 -v set_after="smack.mount" -v condition_path="!/run/.fastboot_smack_done"
    patch_unit_file /lib/systemd/system/smack-setup.service \
        -v default_deps_no=1 -v set_after="smack.service" -v condition_path="!/run/.fastboot_smack_all_done"
    patch_unit_file /lib/systemd/system/Dbuslaunch.service \
        -v default_deps_no=1 -v set_after="__CLEAR__" -v condition_path="!/tmp/session_appmgr.env" -v nice="-10"
    patch_unit_file /lib/systemd/system/dlt.service \
        -v default_deps_no=1 -v set_after="__CLEAR__" -v nice="15" \
        -v add_exec_pre="/bin/sh -c 'i=0; while [ ! -d /log_data/dltlog ] && [ \$i -lt 50 ]; do sleep 0.02; i=\$((i+1)); done; exit 0'"
    patch_unit_file /lib/systemd/system/dbus-com.lge.car.micom.service \
        -v default_deps_no=1 -v set_after="dbus.service" -v nice="-10"
    patch_unit_file /lib/systemd/system/ApplicationLauncher.service \
        -v default_deps_no=1 -v set_after="Dbuslaunch.service dbus-com.lge.car.micom.service" -v nice="-10"

    # In Tier 3, esinit already bind-mounts ioniqapp QML in ~8ms so ioniqappd/ioniqtermd can wait until Home renders
    if [ -f /etc/systemd/system/ioniqapp.service ]; then
        patch_unit_file /etc/systemd/system/ioniqapp.service \
            -v remove_before="ApplicationLauncher.service" \
            -v add_after="fastboot-ui-ready.service" -v add_wants="fastboot-ui-ready.service"
    fi
fi

# ---------------------------------------------------------------------------
# Finalize
# ---------------------------------------------------------------------------
if [ "$DRY_RUN" -eq 1 ]; then
    say "DRY RUN complete. Zero files were modified."
    exit 0
fi

# Force one-time Smack directory check on first reboot (creates /rw_data/.fastboot_smack_v1)
rm -f /rw_data/.fastboot_smack_v1

if [ "$DO_BACKUP" -eq 1 ]; then
    cp -f "$SCRIPT_DIR/rollback.sh" "$BACKUP/rollback.sh"
    chmod 755 "$BACKUP/rollback.sh"
    date -u '+%Y-%m-%dT%H:%M:%SZ' > "$BACKUP/.complete"
fi

sync
mount -o remount,ro /
trap - EXIT

say "Done! Mode '$MODE' installed cleanly and / remounted read-only."
say "One-command rollback saved at: $BACKUP/rollback.sh"
say "Reboot to apply (on 1st boot Smack verifies labels once; full speed from 2nd boot onward)."
