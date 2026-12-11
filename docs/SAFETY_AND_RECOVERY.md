# Safety, Risk Analysis & Recovery Guide

> [!WARNING]
> **Tested on VM ONLY — NOT yet tested on a physical car.**
> All testing was performed inside a Gen5W_L virtual machine. While every file change is guest-OS-only and designed to match the real unit, physical vehicle hardware (eMMC timing, Micom watchdog, `spi_validation`, `EarlyCamera`, kernel modules) can behave differently. Test at your own risk.

Modifying a car infotainment unit requires care — Gen5W_L does **not** have A/B rootfs fallback slots on `/dev/mmcblk0p3`. This guide documents every risk and the safeguards built into `install.sh` and `rollback.sh`.

---

## 1. Brick Risk by Tier

### Tier 1 (`--tier1`) — Virtually Zero Brick Risk
- Touches only `/rw_data/applaunch-config.json`, `/rw_data/dlt/dlt.conf`, `/app/bin/AppLauncher.sh`, Home QML files, and optional `.pluginspec` files.
- **Failure mode:** Even if `AppLauncher` or `AppHomeScreen` crashed completely, Linux, `esinit`, `systemd`, networking, and `sinon` SSH (`:2222`) still boot untouched, so you can immediately SSH in and run `/rw_data/fastboot-backup/rollback.sh`.

### Tier 2 (`--safe`, Recommended Default) — Very Low Risk
- Adds `scripts/smack_setup.sh`, `config/fastboot-ui-ready.service`, systemd unit patches, and 6 no-op generator stubs.
- **Does NOT touch** `/lib/systemd/esinit`, `/etc/fde_test_v2.sh`, `/etc/fsck_rw_partitions_v2_fde.sh`, `/etc/fstab_emmc_fde`, `/etc/systemd/system/sinon.service`, `/lib/systemd/system/watchdogd.service`, `/etc/systemd/system/ioniqapp.service`, or `/etc/systemd/system/om-iap2-boot.service`.
- **Safety guarantees:**
  - `sinon.service` (SSH) is **ungated**, keeping SSH accessible as a recovery lifeline even if UI apps fail.
  - `watchdogd.service` is **ungated** so physical Micom MCU heartbeat timing is unchanged.
  - `fastboot-ui-ready.service` has a hard **10-second failsafe** (`330 × 0.03s`, `TimeoutStartSec=15`), guaranteeing every gated daemon still starts even if `early-background` never exits.
  - `scripts/smack_setup.sh` preserves the SINON `bringup-switch=1` permissive override and applies all transient `/dev/*` Smack labels on every boot.

### Tier 3 (`--full --i-understand-risk`) — Real Soft-Brick Risk
- Replaces PID 1 (`/lib/systemd/esinit`), LUKS unlock (`/etc/fde_test_v2.sh`), encrypted mount script (`/etc/fsck_rw_partitions_v2_fde.sh`), and `/etc/fstab_emmc_fde`.
- **Why it carries risk:** Any unhandled failure inside PID 1 (`esinit`) before `exec /lib/systemd/systemd` can freeze the unit on the boot splash **before SSH starts**. Real-hardware differences (e.g., eMMC controller timing, `spi_validation` delays, or `modprobe` ordering for physical hardware) cannot be 100% reproduced without hardware testing.
- **Recommendation:** Deploy **`--safe`** first. It already delivers ~90% of the real-car speedup (~27.5s → ~10s) with virtually no brick risk. Only consider `--full` if you are comfortable with hardware recovery (UART/eMMC) or have thoroughly verified your exact hardware unit.

---

## 2. Built-In Installer Safeguards

1. **Firmware fingerprint check:** `install.sh` hashes `/app/bin/AppLauncher` and refuses to run unless it matches `CE_E.EUR.S5W_L.001.001.260128` (`c8d6d56bc254ad0731e81f40bd83aa9b3be6b49bcbd8efb291157a06c4a84268`) — override only with `--force`.
2. **Dry-run preview:** `install.sh --dry-run` prints every file that would be installed or patched without remounting `/` or modifying anything.
3. **Pristine one-time backup:** Originals are copied to `/rw_data/fastboot-backup/` along with `meta.tsv` recording exact octal permissions (`stat -c '%a'`), `SMACK64`, and `SMACK64EXEC` xattrs. Re-running `install.sh` never overwrites an existing `.complete` backup.
4. **Atomic replacement + Smack preservation:** Every file is written to `*.fastboot.tmp`, given its permissions and original Smack labels (`chsmack -a` / `-e`), and atomically moved into place (`mv -f`).
5. **Guaranteed read-only remount:** An `EXIT` trap runs `sync && mount -o remount,ro /` even if an error occurs mid-run.
6. **Hardware EarlyCamera preserved:** `/etc/cam_launch.sh` (`EarlyCamera`) is never delayed, keeping instant boot-time rear-view camera operation intact.
7. **Wireless CarPlay (`om-iap2-boot.service`) preserved:** `install.sh` never touches `om-iap2-boot.service`.

---

## 3. Official Hyundai USB Firmware / Map Updates

Official Hyundai Gen5W_L updates validate system partition integrity on `/`. Before running an official USB update:

```bash
# 1. Restore all factory files cleanly
/rw_data/fastboot-backup/rollback.sh
reboot

# 2. Perform the official Hyundai USB update normally
```

After updating to a new firmware release, verify `AppLauncher` and unit/QML compatibility before re-applying fastboot tweaks.

---

## 4. Rollback Procedure

```bash
ssh -p 2222 sinon@<car-ip>
sudo -i
/rw_data/fastboot-backup/rollback.sh
reboot
```

`rollback.sh` restores every original file in `/` and `/rw_data/` with its original mode and Smack xattrs, removes any newly added files (`applaunch-config.json`, `fastboot-ui-ready.service`, `.fastboot_smack_v1`), syncs, and remounts `/` read-only.
