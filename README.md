# S.B.R.I.G.A.T.I.

**S**peedy **B**oot **R**escue for **I**nfotainment **G**en5W **A**nnoyingly **T**aking **I**nfinity *(Italian: "Hurry up!")*

> [!WARNING]
> **Tested on VM ONLY — NOT yet tested on a physical car.**
> Every script, benchmark, and UI check in this repository was developed and verified exclusively inside a Gen5W_L QEMU/KVM virtual machine running an unmodified Hyundai IONIQ 6 EU firmware rootfs (`CE_E.EUR.S5W_L.001.001.260128`). Real-hardware numbers below are **estimates** derived from offline hardware DLT boot traces, not live vehicle tests. Proceed at your own risk — start with `--dry-run` and `--tier1` or `--safe`, and **do not** run `--full` unless you have hardware recovery options.

Reversible, guest-OS boot speed optimizations for Hyundai/Kia **Gen5W_L** head units (developed and fingerprinted against **Hyundai IONIQ 6 EU**, firmware `CE_E.EUR.S5W_L.001.001.260128`, `optUNECE=1`, `car_type=55`).

- **> 2.2× faster end-to-end boot** (and **2.7× faster guest OS boot**) measured in paired A/B benchmarks, projecting **~27.5s → ~7–10s** on real Apollo Lake hardware.
- **Zero OEM binary patches** — uses stock `AppLauncher`'s native `/rw_data/applaunch-config.json`, `systemd` ordering, QML async loaders, and boot-script parallelization.
- **Zero OEM copyrighted files in this repo** — `install.sh` live-patches your unit's existing files in place using pure POSIX `/bin/sh` + `awk` + `sed` (no Python needed on the head unit).
- **Zero regressions** — all 35+ OEM apps, `weston`, `EarlyCamera`, LUKS FDE, Smack (with SINON override), `ioniqapp`, wireless CarPlay (`om-iap2-boot`), all 12 eMMC mounts, and `1.2 GB` `zram0` swap remain intact.
- **100% atomic backup & one-command rollback** saved to `/rw_data/fastboot-backup/rollback.sh`.

---

## Why Stock Gen5W_L Boots Slowly (ELI5)

1. **Everything runs single-file at early boot:** The unit unlocks two LUKS encrypted partitions one after the other, runs sequential ext4 checks, and recursively walks 500+ log/data files in `smack_setup.sh` (~1.5s on the real car) before starting the UI.
2. **A 20-app traffic jam at the front door:** The moment `AppHomeScreen` starts loading, `AppLauncher` and `systemd` unleash `AppNavi`, Radio, Media, Bluetooth, `MediaBrowser`, `connman`, `CryptoService`, and 15+ daemons simultaneously on the car's 4-core Apollo Lake CPU — starving `AppHomeScreen` for **18+ seconds** on real hardware.
3. **Drawing off-screen pages & dead widgets first:** `QHMI_HomeScreenMain_Advanced.qml` synchronously instantiates all 4 menu pages (`displayMarginBeginning: 7680px`), jumps to page 2 at boot, and loads 6 AssistantWindow widgets that don't exist on EU IONIQ 6 (`CCSSportsWidget` alone is 946 KB and burns >135 ms per app).
4. **Qt5 V4 JIT disabled:** Stock `/app/bin/AppLauncher.sh` forces `QV4_FORCE_INTERPRETER=1` and `QV4_NO_SSA=1`, turning off Qt 5.4.1's JIT compiler.

---

## Safety Tiers (Choose Your Risk Level)

`install.sh` separates tweaks into three tiers. **`--safe` (Tier 1 + Tier 2) is the default** because it delivers ~90% of the real-car speedup while keeping PID 1 (`esinit`), LUKS FDE, `fsck`, `fstab`, SSH (`sinon.service`), and `watchdogd.service` 100% factory stock.

| Flag | Tiers Included | Real-Car Impact (from ~27.5s) | Brick Risk |
|---|---|---:|---|
| `--tier1` | **Tier 1 only** — `applaunch-config.json`, `AppLauncher.sh` (Qt JIT + Group 2–7 pause), DLT throttle, async Home QML, optional dead-plugin trim | **~13–16s saved** (~12–14s boot) | **Virtually zero** — never touches `systemd`, `esinit`, `FDE`, `fstab`, or SSH |
| `--safe` *(default)* | **Tier 1 + Tier 2** — adds cached `smack_setup.sh`, `fastboot-ui-ready.service` gate for 15 non-UI daemons, and 6 no-op generator stubs (`sinon` SSH & `watchdogd` stay ungated!) | **~16–18s saved** (~9.5–11s boot) | **Very low** — `esinit`/FDE/`fstab` untouched; SSH remains a guaranteed recovery lifeline |
| `--full --i-understand-risk` | **Tier 1 + Tier 2 + Tier 3** — replaces PID 1 `/lib/systemd/esinit`, parallel `fde_test_v2.sh` / `fsck_rw_partitions_v2_fde.sh`, `fstab_emmc_fde`, `Dbuslaunch.sh`, `weston_1920.ini` | **~18–20s saved** (~7.5–9s boot) | **Non-zero soft-brick risk** — modifying PID 1 `esinit` can hang before SSH if real hardware diverges |

See [docs/SAFETY_AND_RECOVERY.md](docs/SAFETY_AND_RECOVERY.md) before running `--full`.

---

## Quick Start (Rooted Head Unit via SSH)

```bash
# 1. Copy the repository to the head unit
scp -P 2222 -r SBRIGATI sinon@<car-ip>:/tmp/

# 2. SSH in as root and preview every single change first (--dry-run writes nothing)
ssh -p 2222 sinon@<car-ip>
sudo -i   # if not already root
/tmp/SBRIGATI/install.sh --dry-run

# 3. Install recommended --safe mode (Tier 1 + Tier 2)
/tmp/SBRIGATI/install.sh

# Optional flags:
#   --tier1                (UI/App layer only, zero systemd edits)
#   --keep-all-plugins     (keep all 24 AssistantWindow .pluginspec files intact)
#   --full --i-understand-risk  (advanced: include Tier 3 parallel esinit/FDE/fstab)

reboot
```

> **First boot note:** On the **1st reboot**, `smack_setup.sh` runs once to verify `/rw_data` and `/log_data` Smack labels and writes `/rw_data/.fastboot_smack_v1`. Full fastboot speed activates from the **2nd reboot onward**.

### One-Command Rollback to Factory Stock

Always roll back before installing an official Hyundai USB firmware/map update:

```bash
/rw_data/fastboot-backup/rollback.sh
reboot
```

---

## Summary of Measured Gains (VM Only)

Paired back-to-back A/B benchmarks measured in a Gen5W_L QEMU/KVM VM (3-run medians, full Tier 1–3 suite, untouched kernel/initramfs — **not yet verified on a physical car**):

| Metric | Stock (Power-Loss) | Fastboot | Speedup | Stock (Clean) | Fastboot | Speedup |
|---|---:|---:|---:|---:|---:|---:|
| **Total `t=0` → Home Live** | 7.728s | **3.474s** | **2.22× (+122%)** | 7.575s | **3.453s** | **2.19× (+119%)** |
| **Guest OS (`esinit` → Home)** | 6.754s | **2.450s** | **2.76× (+176%)** | 6.594s | **2.453s** | **2.69× (+169%)** |
| **MCU `0x0191 (04)` Home Ready** | 7.249s | **3.140s** | **2.31× (+131%)** | 6.932s | **3.047s** | **2.28× (+128%)** |
| Smack Denials | 0 | **0** | — | 0 | **0** | — |

---

## Repository Layout

```text
SBRIGATI/
├── install.sh                         # POSIX /bin/sh live-patching installer (--tier1 | --safe | --full)
├── rollback.sh                        # 100% atomic restore from /rw_data/fastboot-backup/
├── config/
│   ├── applaunch-config.json          # Native AppLauncher group schedule (Groups 0–7)
│   ├── fastboot-ui-ready.service      # Zero-fork UI-ready gate unit (10s failsafe)
│   └── fstab_emmc_fde                 # Tier 3 fstab (noauto for esinit-mounted partitions)
├── scripts/
│   ├── AppLauncher.sh                 # Tier 1: Qt5 V4 JIT + Group 2–7 pause gate (6.6s failsafe)
│   ├── smack_setup.sh                 # Tier 2: Cached Smack setup preserving SINON override
│   ├── patch_unit.awk                 # Pure POSIX awk systemd unit patcher
│   ├── esinit                         # Tier 3: Parallel PID 1 early-boot script
│   ├── fde_test_v2.sh                 # Tier 3: Parallel LUKS unlock with safe fallback
│   ├── fsck_rw_partitions_v2_fde.sh   # Tier 3: Parallel journal-aware ext4 mount + fsck fallback
│   └── Dbuslaunch.sh                  # Tier 3: Skip duplicate session D-Bus if started by esinit
└── docs/
    ├── ARCHITECTURE.md                # Deep-dive into every optimization & firmware mechanism
    ├── BENCHMARKS.md                  # Full paired A/B VM numbers & offline IONIQ 6 DLT analysis
    └── SAFETY_AND_RECOVERY.md         # Risk matrix, Smack xattrs, rollback & Hyundai OTA guide
```

---

## License

Licensed under the **GNU General Public License v3.0 (GPL-3.0)** — see [LICENSE](LICENSE). Provided **as-is**, without warranty of any kind.
