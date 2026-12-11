# Architecture & Technical Deep-Dive

This document explains how the Hyundai/Kia Gen5W_L (`CE_E.EUR.S5W_L.001.001.260128`) boot pipeline works and exactly what each optimization tier modifies.

---

## Stock Gen5W_L Boot Pipeline

```text
Kernel + initramfs
  └─► /lib/systemd/esinit (PID 1 bash script)
        ├─► micom SPI validation + /tmp/* hardware flag files (20+ cat forks)
        ├─► weston + /usr/bin/early-background (boot splash, Surface ID 30000)
        ├─► /etc/cam_launch.sh (EarlyCamera for instant boot reverse gear)
        ├─► /etc/fde_test_v2.sh (sequential cryptsetup luksDump + luksOpen on p11 & p8)
        ├─► /etc/fsck_rw_partitions_v2_fde.sh (up to 6 sequential mount/umount/fsck.ext4 -fy loops)
        ├─► synchronous mmcblk0p2 iasPreload diff + sync + zram0 + ECNR DB scripts
        └─► exec /lib/systemd/systemd
              ├─► 8 systemd generators (/lib/systemd/system-generators/*)
              ├─► systemd-remount-fs (/bin/mount -a) + smack.service + smack-setup.service (~1.52s on car!)
              ├─► dbus + dlt + Dbuslaunch + micommanager + pas-daemon + 18 background daemons
              └─► ApplicationLauncher.service -> /app/bin/AppLauncher.sh -> /app/bin/AppLauncher 3
                    ├─► Group 0: ApplicationManager, UserProfileManager
                    ├─► Group 1: AppCamera, AppStandbyClock
                    ├─► Group 2: AppOSDManager, AppHomeScreen, AppDMClient
                    ├─► Group 3: AppNavi, AppGPS, AppProjection, NotificationManager
                    └─► Groups 4–7: 16 more Qt5 apps launched concurrently (remainLimit = 3)
```

### What Actually Gates Boot Completion?
1. `ApplicationManager` waits for `AppHomeScreen` to complete its first Wayland draw (`Add ready to draw display:1 app_id AppHomeScreen`).
2. 1 ms later, `ApplicationManager` sends MCU opcode `0x0191` (`SetETCAppBootComplete`, stage `0x04`) and switches display foreground to `AppHomeScreen`.
3. `weston` terminates `/usr/bin/early-background` (`early-background exiting`) and the live Home screen appears.
4. `0x0191` (`0x01`/`0x05`) fires once all launch groups finish.

---

## Tier 1: App & UI Layer (Zero Brick Risk)

### 1. Native `AppLauncher` Group Scheduling (`/rw_data/applaunch-config.json`)
Disassembly of stock `/app/bin/AppLauncher` (`ApplicationLoader::makeAppGroupLaunchList()`) shows it natively checks for `/rw_data/applaunch-config.json` via `QJsonDocument::fromJson()` before falling back to its compiled-in group table — **zero binary patches required**.

Furthermore, `argv[1]` of `/app/bin/AppLauncher <N>` (stock: `3`) sets `m_nRemainLimit`:
- For Groups `0` and `1`, `AppLauncher` waits until `remain == 0`.
- For Groups `>= 2`, it triggers Group `g+1` as soon as `remain <= argv[1]`.

Our [config/applaunch-config.json](../config/applaunch-config.json) + `AppLauncher 1`:
- **Group 0:** `ApplicationManager` only (allows Group 1 to start ~40ms sooner without waiting for `UserProfileManager` registration).
- **Group 1:** `AppHomeScreen`, `AppStandbyClock`, `UserProfileManager` (moves `AppHomeScreen` up from Group 2 to Group 1!).
- **Group 2:** `AppCamera`, `AppOSDManager`, `NotificationManager` (launches immediately after Home renders; hardware `EarlyCamera` still starts in `esinit` at ~1s for instant reverse gear).
- **Groups 3–6:** Radio, Media, Bluetooth, Navigation, TMS, Setup, EV/PHEV staggered cleanly with `remainLimit = 1`.
- **Group 7:** `AppProjection` placed last so Apple MFi / CarPlay initialization never blocks earlier groups.

### 2. Pausing Groups 2–7 Until Home's First Frame (`scripts/AppLauncher.sh`)
Even with `AppHomeScreen` in Group 1, `AppHomeScreen` calls `registrationAppMain()` ~0.5s after launch — **before** it finishes loading AssistantWindow plugins and compiling Home QML. In stock, that triggers `AppLauncher` to immediately launch Group 2, Group 3 (`AppEURadio`, `AppMediaPlayer`, `BluetoothHMI`), and Group 4 (`AppNavi`) right on top of `AppHomeScreen`.

Because `AppHomeScreen` talks to `AppLauncher` asynchronously on a worker thread (and `ApplicationManager` emits async D-Bus signals), `scripts/AppLauncher.sh` safely:
1. Waits up to `3.6s` for `AppHomeScreen`, `AppStandbyClock`, and `UserProfileManager` PIDs to exist.
2. Sends `SIGSTOP` to `AppLauncher`.
3. Polls `kill -0` on `early-background`'s PID every 30ms (zero `pidof` forks in the loop) until Home is live — with a hard **`6.6s` failsafe** for Apollo Lake.
4. Sends `SIGCONT` to `AppLauncher`, immediately launching Groups 2–7 with zero missed apps.

### 3. Qt 5.4.1 V4 JIT Compiler (`scripts/AppLauncher.sh`)
Stock `/app/bin/AppLauncher.sh` exports:
```bash
export QV4_FORCE_INTERPRETER=1
export QV4_NO_SSA=1
```
Removing both flags re-enables Qt 5.4.1's V4 JIT and SSA optimizer across `AppHomeScreen` and all QML apps with zero crashes observed.

### 4. Asynchronous Home QML & Widgets (`install.sh` live patches)
- **`QHMI_HomeScreenMain_Advanced.qml`** (both stock `/app/share/...` and `/rw_data/ioniqapp/qml/...` if installed):
  - Enables `asynchronous: (index !== 0 && AppHomeModel.currentHomeAdvancedPageIdx !== index)` on `itemLoader` (stock had this line commented out!).
  - Changes `displayMarginBeginning: homepage.width*(totalPagesNormalMode + 1)` (`7680px`, forcing synchronous creation of Pages 1–3 before Page 0 paints) to `0`.
  - Removes the initial `homepage.positionViewAtIndex(2, ListView.Beginning)` pre-jump.
- **`Screen_HomeScreen_Widget_Advanced.qml`**:
  - Adds `asynchronous: true` to `loadMap`, `load` (weather), `evLoader`, and `loaderAvwidget`.
- **`skip_confirm` QML (if `ioniqapp` is installed)**:
  - Reduces `ioniqAutoConfirmPoll` `interval` from `150ms` to `50ms` with tighter retry cadence (while preserving the 250ms settle guard and raising `ticks >= 34` to `ticks >= 90` = 4.5s so fallback never triggers prematurely).

### 5. Dead EU IONIQ 6 AssistantWindow Plugin Trim (Optional)
Every Qt5 UI app (`AppHomeScreen`, `AppCamera`, `AppEURadio`, `AppMediaPlayer`, `BluetoothHMI`, `AppAssistantWindow`) scans `/app/plugins/*/*.pluginspec`, `dlopen()`s every `.so`, and synchronously invokes `AW_REQUEST_LOAD_QML` at startup. On an EU IONIQ 6 BEV:
- `CCSSportsWidget` (`946 KB` — the largest plugin of all 24!) alone burned **136 ms+** in `aw_initWidget` plus `loadTmsService` failure retries, while not even existing on EU Bluelink.
- `DriverTalkWidget` (`222 KB` — 3-row SUV cabin intercom), `PHEVVehicleOSDWidget` (`154 KB` — PHEV-only), `WorldCupWidget` (`586 KB`), `OlympicsWidget` (`482 KB`), and `NModeAwWidget` (`266 KB`) are likewise inapplicable.

Truncating their `.pluginspec` files causes `PluginManager` to skip them cleanly. All 18 active plugins (`Navi`, `Media`, `Radio`, `BTAudio`, `Clock`, `Climate`, `Compass`, `CcsWeather`, `Weather`, `ElectricityUse`, `PHEVWidget`, `PHEVVehicleWidget`, `Call`, `CPCall`, `Calendar`, `VoiceMemo`, `VR`, `AVOff`) stay untouched. Pass `--keep-all-plugins` to disable this trim.

### 6. DLT Boot Log Throttling (`/rw_data/dlt/dlt.conf`)
Stock `ContextLogLevel = 4` writes 26,000+ log records to AES-encrypted `/log_data/dltlog` during the first 35s. Setting `ContextLogLevel = 2`, `ForceContextLogLevelAndTraceStatus = 1`, `LoggingMode = 0` halves encrypted boot I/O while retaining all error/fatal diagnostics.

---

## Tier 2: `systemd` UI Gate & Smack Cache (Very Low Risk)

### 1. Cached `smack_setup.sh` (`scripts/smack_setup.sh`)
Stock `/etc/smack_setup.sh` runs 45 sequential recursive `chsmack -L -ra` / `-rt` walks over `/rw_data/*` and `/log_data/dltlog` (500+ files = **1.52s** on the real car's eMMC every single boot!).
- Because ext4 xattrs persist across reboots (and directories carry `SMACK64TRANSMUTE=TRUE`), `scripts/smack_setup.sh` runs full verification once and writes `/rw_data/.fastboot_smack_v1`.
- On subsequent boots, it only applies transient `/dev/*` and `/media/usb` labels (~15ms with stock `esinit`, or 0ms with Tier 3 `esinit`) and writes `1 > /sys/fs/smackfs/bringup-switch` (preserving SINON's rooted permissive override!).

### 2. Single Zero-Fork UI Gate (`config/fastboot-ui-ready.service`)
Instead of attaching polling `ExecStartPre=` loops to every daemon (which would spawn dozens of `/bin/pidof` forks/sec and risk Smack/timeout issues), a single `Type=oneshot` unit waits on `kill -0` of `early-background`'s PID (10s hard failsafe) and releases 15 non-UI background daemons the instant Home renders:
- `MediaBrowser`, `mediamanager`, `CryptoService`, `connman`, `iptables-manager`, `vbtd`, `nua`, `mof`, `credman`, `dlt-system`, `busybox-syslog` (also drops `hkmc_sysinfo.sh` 100-fork storm), `busybox-klogd` (drops hardcoded `sleep 1`), `auditd`, `usb-automount`, `carplay_iAP2`, `carplay_mdnsd`.
- **`sinon.service` (SSH) and `watchdogd.service` (MCU watchdog) are deliberately NOT gated** so recovery SSH and watchdog health are never delayed.

### 3. Critical-Path `systemd` Pruning & Generator Cleanup
- Gives `dbus`, `micommanager`, `pas-daemon`, `Dbuslaunch`, and `ApplicationLauncher` `DefaultDependencies=no` and `Nice=-10`, removing `ApplicationLauncher`'s unnecessary `After=pas-daemon.service` wait (only `AppHomeScreen` calls `PersistentManager` ~500ms later).
- Replaces 6 unused no-op ELF generators in `/lib/systemd/system-generators/` (`dbus1`, `debug`, `gpt-auto`, `hibernate-resume`, `rc-local`, `system-update`) with 2-line `exit 0` stubs, saving ~45ms in VM (~150ms on Apollo Lake) before systemd parses units. `systemd-fstab-generator` and `systemd-sysv-generator` remain untouched.

---

## Tier 3: Parallel `esinit` + FDE + Mounts (Advanced / `--full`)

Only installed when `--full --i-understand-risk` is passed:
1. **Pipelined per-partition FDE + mount:** Starts `cryptsetup luksOpen` + ext4 journal mount independently for `/rw_data` (`mmcblk0p11`) and `/log_data` (`mmcblk0p8`, at `ionice -c 3 nice +10`). `esinit` only waits on `/rw_data` (falling back to `fsck.ext4 -fy` if a mount ever fails); `/log_data` finishes mounting asynchronously well before `dlt.service` starts.
2. **Maximum early parallelism:** Launches `weston` (`nice -10`), `EarlyCamera`, `/navi` + `/Data/mnt-wt` mounts, `smackctl apply` + device labels + `/smack/bringup-switch=1`, and `dbus-daemon --session` (after populating `/tmp/passwd`) concurrently while LUKS unlocks.
3. **Idle page-cache pre-warming:** Right before `exec /lib/systemd/systemd`, reads core Qt5 binaries (`/app/bin/AppLauncher`, `ApplicationManager`, `AppHomeScreen`, `AppStandbyClock`, `UserProfileManager`) at `ionice -c 3 nice -n 19` while single-threaded `systemd` parses unit files.
4. **Deferred secondary partitions & housekeeping:** Mounts `/vr`, `/update`, `/voicememo`, `/Data/mnt-backup`, `/navi2`, `/space`, configures `1.2 GB /dev/zram0` swap, and runs `setup_ecnr_*` / `modprobe` / `tune2fs -i 1` immediately after `early-background` exits.
5. **Fast `ioniqapp` QML staging:** Copies and bind-mounts `/rw_data/ioniqapp/qml/*` to `/run/ioniqapp/qml/` in ~8ms inside `esinit` and defers `ioniqappd`/`ioniqtermd` daemons behind `fastboot-ui-ready.service`.
6. **Zero-duplicate `systemd` units:** Marks `esinit`-mounted partitions `noauto` in `/etc/fstab_emmc_fde`, skips `systemd-remount-fs` `/bin/mount -a`, skips `smack.service` / `smack-setup.service` / `Dbuslaunch.service` via `ConditionPathExists`, and silences `weston-keyboard` respawn spam in `weston_1920.ini`.
