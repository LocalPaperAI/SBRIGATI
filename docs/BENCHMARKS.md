# Benchmarks & Offline Hardware DLT Analysis

> [!WARNING]
> **VM-Tested Only:** All A/B benchmarks below were measured inside a Gen5W_L QEMU/KVM virtual machine running an unmodified `CE_E.EUR.S5W_L.001.001.260128` rootfs. These optimizations have **not** yet been tested on a physical vehicle; Section 3 projections are estimates derived from offline IONIQ 6 hardware DLT traces.

## 1. Paired Back-to-Back A/B Benchmarks (VM)

All measurements were collected back-to-back (3 runs per configuration, identical host load `4.2–4.8`) against the unmodified `CE_E.EUR.S5W_L.001.001.260128` firmware rootfs with zero kernel, initramfs, or hypervisor changes.

Timestamps are taken from guest kernel `dmesg` and host-side MCU `0x0191` (`SetETCAppBootComplete`) trace logs with zero serial polling during boot.

### Power-Loss Boot (`PON_CONDITION=1` — dirty journal / hard power-off)

| Stage / Metric | Stock (3-run median) | Fastboot (3-run median) | Speedup | Delta |
|---|---:|---:|---:|---:|
| **Total `t=0` → Home Live (`early-background exit`)** | **7.728s** *(7.483 / 7.728 / 8.460)* | **3.474s** *(3.444 / 3.474 / 3.573)* | **2.22× (+122%)** | **-4.254s** |
| **Guest OS (`esinit` → Home Live)** | **6.754s** | **2.450s** | **2.76× (+176%)** | **-4.304s** |
| **MCU `0x0191 (04)` BootComplete Stage 1** | **7.249s** | **3.140s** | **2.31× (+131%)** | **-4.109s** |
| Kernel + initramfs *(untouched)* | 0.984s | 1.032s | 1.00× | — |
| FDE Unlock (`dur_fde`) | 0.141s | 0.105s | 1.34× | -0.036s |
| eMMC Check & Mount (`dur_fsck`) | 1.113s | 0.170s | **6.55×** | -0.943s |
| `systemd` → `AppLauncher` | 1.045s | 0.341s | **3.06×** | -0.704s |
| `AppLauncher` → Home Live | 4.212s | 1.758s | **2.40×** | -2.454s |
| Smack Denials | 0 | **0** | — | — |
| Failed Units (hw-absent in test bench) | 5 | **4** | — | -1 |

### Clean-Shutdown Boot (`PON_CONDITION=0` — normal sleep/shutdown)

| Stage / Metric | Stock (3-run median) | Fastboot (3-run median) | Speedup | Delta |
|---|---:|---:|---:|---:|
| **Total `t=0` → Home Live (`early-background exit`)** | **7.575s** *(7.175 / 7.575 / 7.793)* | **3.453s** *(3.408 / 3.453 / 3.566)* | **2.19× (+119%)** | **-4.122s** |
| **Guest OS (`esinit` → Home Live)** | **6.594s** | **2.453s** | **2.69× (+169%)** | **-4.141s** |
| **MCU `0x0191 (04)` BootComplete Stage 1** | **6.932s** | **3.047s** | **2.28× (+128%)** | **-3.885s** |
| Kernel + initramfs *(untouched)* | 1.002s | 1.016s | 1.00× | — |
| FDE Unlock (`dur_fde`) | 0.147s | 0.128s | 1.15× | -0.019s |
| eMMC Check & Mount (`dur_fsck`) | 0.440s | 0.185s | **2.38×** | -0.255s |
| `systemd` → `AppLauncher` | 0.999s | 0.360s | **2.78×** | -0.639s |
| `AppLauncher` → Home Live | 4.815s | 1.690s | **2.85×** | -3.125s |
| Smack Denials | 0 | **0** | — | — |
| Failed Units (hw-absent in test bench) | 5 | **4** | — | -1 |

---

## 2. Iterative Optimization Progression

| Version | Key Changes | Total (`t=0` → Home) | Guest (`esinit` → Home) | MCU `0191_04` |
|---|---|---:|---:|---:|
| Stock (Power-Loss) | Unmodified `CE_E.EUR.S5W_L.001.001.260128` | 7.728s | 6.754s | 7.249s |
| v1 | Qt5 V4 JIT + basic parallel `esinit` + `applaunch-config.json` | 5.987s | 4.824s | 5.822s |
| v3 | Clean systemd gating + async `QHMI_HomeScreenMain_Advanced.qml` + DLT level 2 | 4.841s | 3.837s | 4.470s |
| v4 | Zero-fork `fastboot-ui-ready.service` + `AppLauncher` Group 2–7 pause + `skip_confirm` 50ms | 3.965s | 2.946s | 3.627s |
| v5 | Pipelined FDE/mount + early session D-Bus + generator stubs + async sub-widgets | 3.806s | 2.764s | 3.427s |
| **v6 (Final)** | `ionice -c 3` on `/log_data` & prewarm + `AppCamera` in Group 2 + 6 dead EU plugins trimmed + SINON `bringup-switch=1` | **3.453s–3.474s** | **2.450s–2.453s** | **3.047s–3.140s** |

---

## 3. Real Hyundai IONIQ 6 Hardware DLT Analysis

Extracted from actual IONIQ 6 Apollo Lake offline DLT logs (`dlt_offlinetrace.0000640976..985`, stock boot):

| Real-Car Milestone (Stock) | Timestamp | Duration | Eliminated / Reduced By |
|---|---:|---:|---|
| `Start esinit...` | `0.352s` | — | — |
| FDE unlock (`p11` + `p8` sequential) | `0.773s → 0.963s` | `0.190s` | Tier 3 parallel FDE (`~0.10s`) |
| `fsck_rw_partitions_v2_fde.sh` | `0.963s → 2.028s` | `1.065s` | Tier 3 journal-aware mount (`~0.15s`) |
| `systemd` start → `smack_setup.sh` | `2.084s → 3.043s` | `0.959s` | Tier 2 generator stubs + critical-path ordering |
| **`smack_setup.sh` (45 recursive walks)** | `3.043s → 4.562s` | **`1.519s`** | **Tier 2 persistent stamp (`~0.01s`)** |
| `ApplicationLauncher` start | `4.769s` | `0.207s` | — |
| `AppHomeScreen` launched (stock Group 2) | `9.117s` | `4.348s` | Tier 1 Group 1 promotion (`~1.2s`) |
| **`AppHomeScreen` ready to draw (`0191_04`)** | **`27.458s`** | **`18.341s`** | **Tier 1+2 CPU isolation + V4 JIT + async QML + plugin trim (`~3.5–5.0s`)** |

### Real-Car Projection by Tier
- **Stock:** `27.46s`
- **Tier 1 (`--tier1`):** `~12–14s` (**~2.0×–2.3× faster**)
- **Tier 1 + Tier 2 (`--safe`, default):** `~9.5–11s` (**~2.5×–2.9× faster**)
- **Tier 1 + Tier 2 + Tier 3 (`--full`):** `~7.5–9s` (**~3.0×–3.6× faster**)

---

## 4. Regression & Health Verification Checklist

Verified after final build:
- **Boot health (`60s` window):** `0` Smack denials, `0` micom timeouts, `0` crashes, `0` reset requests.
- **Process parity:** All 35 OEM apps + `weston` + `ioniqappd` + `ioniqtermd` running cleanly after settle.
- **Storage & memory:** All 12 eMMC partitions mounted (`/`, `/rw_data`, `/log_data`, `/Data/mnt-wt`, `/Data/mnt-c`, `/Data/mnt-backup`, `/navi`, `/navi2`, `/vr`, `/update`, `/voicememo`, `/space`) + `1,257,468 KiB /dev/zram0` swap active.
- **Visual & interactive UI:** Verified Home Page 0 (clock, EV 3D widget, AV widget), swipe to Menu Pages 1–2 (async page load + `IONIQ Control` & `Terminal` tiles), `IONIQ Control` live online backend (`127.0.0.1:8787`), and hardware keys (`SETUP`, `RADIO`, `HOME`).
