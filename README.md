# OriginGSI

**English** | **Русский:** [README.ru.md](README.ru.md)

**LineageOS 23.2 and Evolution X 12.4 as userspace containers on the iQOO Z9 Turbo.**
No flashing, no partition changes, and no stock data touched.

The project boots an unpacked GSI image in a separate mount namespace on top of
OriginOS: the kernel and some HALs stay stock, while the framework,
SurfaceFlinger, zygote, and apps are guest-side. A single APK ships three
systems — LineageOS 23.2 Vanilla, LineageOS 23.2 GApps, and Evolution X 12.4
(Android 17). You select the desired system with a card in the app; each one
has its own image and its own data, and switching does not require unpacking
again. Control is handled by the **OriginGSI** Android app (Java + XML, no
Gradle).

---

## Features

- Three systems to choose from: **LineageOS 23.2 Vanilla**, **LineageOS 23.2
  GApps**, and **Evolution X 12.4** (Android 17). The system card is both the
  selector and the “Download and prepare” button.
- Boots to the home screen (SetupWizard → launcher) for every system.
- Guest `surfaceflinger`, `bootanimation`, `zygote64`, `system_server`.
- Touch, hardware buttons, navigation, audio.
- Guest Wi-Fi and wired ADB during the session.
- Leaving the guest: **Vol Up + Vol Down, hold for 2 seconds**; once the
  screen goes dark, release the buttons.
- Health watchdog: emergency return on boot failure, `system_server` crash, or
  low battery.
- GSI downloads from SourceForge or GitHub with resume support, archive sha256
  verification, streaming unpacking, and image/payload verification. Archives
  are cached per system.
- Guest `/data` is a sparse ext4 image: `userdata-lineage.img` is shared by
  Vanilla and GApps, while `userdata-evox.img` is separate for Evolution X.
  Guest apps and settings survive exiting and relaunching, and the image only
  occupies blocks actually written on disk.
- Settings: used space by system, guest image size (16 / 24 / 32 GiB), data
  wipe, image removal, log export.
- Data, payloads, and logs live in `/data/local/tmp/z9_stage`; the download
  cache is in the app's private directory. Stock data is never modified.

Current APK version: **2.0.2** (`versionCode 42`), package `com.iqoofurry.gsi`.

---

## Requirements

| Item | Value |
|---|---|
| Device | iQOO Z9 Turbo (PD2352 / V2352GA) |
| Firmware | OriginOS 16 / Android 16 |
| Root | SukiSU / KernelSU (`u:r:ksu:s0`) |
| Architecture | arm64 (GSI is 64-bit only) |
| ADB | USB cable |
| Free space | from 14 GiB (images ~2.7–3.4 GiB; guest `/data` grows as apps are installed) |
| Battery | at least 10%; above 50% for heavy installs |

Root in SukiSU is temporary and may be lost after a reboot — before launching,
check that the app has been granted `su`.

---

## Quick start

### 1. Build the APK

Requires the Android SDK with `build-tools/34.0.0` and `platforms/android-34`.

```sh
SDK=/path/to/android-sdk ./gsi/gsi-launcher/build_apk.sh
```

Result: `gsi/gsi-launcher/dist/z9-gsi-launcher.apk`.
A ready-made APK is also available under
[Releases](https://github.com/iqoofurry/OriginGSI/releases).

### 2. Install on the phone

```sh
adb push gsi/gsi-launcher/dist/z9-gsi-launcher.apk /data/local/tmp/origin-gsi.apk
adb shell pm install -r -g --user 0 /data/local/tmp/origin-gsi.apk
```

If `adb install` fails on Incremental (`INSTALL_FAILED_MEDIA_UNAVAILABLE`),
use exactly the `adb push` + `pm install` sequence above.

### 3. Select and prepare a system

1. Open **OriginGSI** and grant the app root in SukiSU.
2. Scroll the carousel and select a system card. The mini-tabs
   **Vanilla / GApps / Evo X** switch it with a single tap.
3. Tap **“Download and prepare”** on the card — the archive is downloaded,
   verified against sha256, unpacked into `images/<id>/system.raw`, and the
   payload is deployed into `/data/local/tmp/z9_stage`.
4. Repeat for another system if you need it. Downloaded images are kept
   simultaneously and do not interfere with each other.

### 4. Launch the system

Tap **“Launch”** on the selected card. The app minimizes and the screen
switches to the guest system. Before launching, the selected system is
written to `active_system` and the required `userdata-*` to `active_userdata`.

### 5. Return to OriginOS

**Vol Up + Vol Down, 2 seconds.** As soon as the screen goes dark, release the
buttons: the return is already running and takes a few seconds. There is no
need to keep holding the buttons (holding too long may trigger a hardware
reset). Auto-return is off by default; the health watchdog triggers only on
failure. The return progress is written to
`/data/local/tmp/z9_stage/data/return.log`.

---

## How it works

```
OriginOS (host)
│
├─ host kernel / binder / servicemanager / vendor HAL   (shared)
├─ host vold / gatekeeperd / netd                       (shared)
├─ host UI                                             (stopped)
│
└─ unshare -m  →  chroot/pivot_root into $STAGE/rootfs
   ├─ guest keystore2  (own SP, own /data/misc/keystore)
   ├─ guest surfaceflinger
   ├─ guest bootanimation
   ├─ guest zygote64  →  system_server  →  apps
   └─ guest /data  →  loop-ext4
        $STAGE/userdata-lineage.img  (LineageOS, 16 GiB)
        $STAGE/userdata-evox.img     (Evolution X, 16 GiB)
```

Key rules:

- System images are stored separately: `$STAGE/images/<id>/system.raw`
  (`lineage-vanilla`, `lineage-gapps`, `evox`); the active one is selected by
  `$STAGE/active_system`.
- The GSI image (`system.raw`) is mounted **read-only** via loop.
- Guest `/data` is a separate ext4 image in the stage, mounted via loop
  **read-write**. Host `/data` and host logs are untouched; on exit the image
  is unmounted, and on the next launch it is `e2fsck`-checked and remounted.
- LineageOS Vanilla and GApps share `userdata-lineage.img`; Evolution X uses
  its own `userdata-evox.img`. When switching systems, the other system's data
  remains on disk.
- The framework/zygote patch set comes from the active system's profile:
  `$STAGE/profiles/lineage` or `$STAGE/profiles/evox`.
- Host UI is stopped for the duration of the session, then brought back up.
- Networking: host and guest share one `netd`, so host networks are cleared
  before the guest starts, and guest networks are cleared after returning.

Container scripts live in `gsi/gsi-launcher/assets/scripts/`; they are packaged
into the APK and deployed to `/data/local/tmp/z9_stage` during preparation.

---

## Repository structure

```
.
├── README.md
├── README.ru.md
├── .gitignore
└── gsi/gsi-launcher/            # OriginGSI: APK launcher
    ├── src/                     # Java sources
    ├── res/                     # layouts, strings, drawables
    ├── assets/scripts/          # container scripts (payload)
    ├── assets/payload/          # payload binaries (lineage, xgsi, evox)
    ├── assets/7zz               # 7z unpacker (arm64)
    ├── assets/gsi.json          # pinned parameters of the three systems
    ├── assets/payload.list      # sha256 of payload files
    ├── payload.map              # map “destination / source / permissions”
    ├── AndroidManifest.xml
    ├── build_apk.sh             # build without Gradle
    └── dist/
        ├── z9-gsi-launcher.apk
        └── z9-gsi-launcher.apk.sha256
```

---

## Pinned images

All parameters (URL, size, sha256 of archive and image) are hardcoded in the
APK and generated into `assets/gsi.json`. A size or sha256 mismatch blocks
launch; the image cannot be substituted without releasing a new APK.

### LineageOS 23.2 Vanilla

| Parameter | Value |
|---|---|
| GSI | LineageOS 23.2, Vanilla, EXT4 |
| Version | `20260524` |
| Source | SourceForge, MisterZtr |
| Archive sha256 | `4eba20225472917923c4ba6f2367ba99babcd4c847b03ddd97c315745c54c2da` |
| Archive size | `922022276` |
| Image sha256 | `7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff` |
| Image size | `2733260800` |
| Guest data | `userdata-lineage.img` |

### LineageOS 23.2 GApps

| Parameter | Value |
|---|---|
| GSI | LineageOS 23.2, GApps (MindTheGapps), EXT4 |
| Version | `20260524` |
| Source | SourceForge, MisterZtr |
| Archive sha256 | `22b3c069445cc3d54819361a1636f7b27ff455dc547f300b868cecddb1b2e22d` |
| Archive size | `1167859370` |
| Image sha256 | `321ff2fc3a498109bec94a38b515f3c709cc1534320c897cddb587f6aa4303d4` |
| Image size | `3446353920` |
| Guest data | `userdata-lineage.img` (shared with Vanilla) |

### Evolution X 12.4

| Parameter | Value |
|---|---|
| GSI | Evolution X 12.4, Vanilla, ARM64-AB, EXT4 |
| Version | `20261201` |
| Source | GitHub, Doze-off/EvoX_treble |
| Archive sha256 | `897cd88fcf1aed1d91f0c0210ffc883e429076fa876637a9ad9aaf4ccea9705e` |
| Archive size | `1030358452` (`.img.xz`) |
| Image sha256 | `e5a0b0c167e3bcbfda2b184a837ac5549145e24661cc87d36a487dee3fcc7993` |
| Image size | `3352383488` |
| Guest data | `userdata-evox.img` (separate) |
| Profile | `profiles/evox`: SDK 37, `classpath.exports`, `boot.properties` |

Evolution X is Android 17, so it uses a separate XGSI `zygote_exec`, its own
`framework_patched.jar`/`services_patched.jar`, and `boot.properties`
(`ro.config.isolated_compilation_enabled=false`,
`persist.sysui.disableBlur=true`). The profile is considered experimental.

---

## Limitations

- **Not for daily use.** This is an experimental container.
- **Evolution X is experimental.** Android 17 (SDK 37) requires a separate
  `zygote_exec` and patch profile; framework/APEX incompatibilities are still
  being tested on the device. If EvoX does not boot, switch back to LineageOS
  using the card — LineageOS data stays in place.
- **64-bit only.** 32-bit APKs (`armeabi-v7a`) cannot be installed or run:
  the container only has `zygote64`.
- **Shared vendor HALs, `gatekeeperd`, and `vold`.** The guest now has its own
  `keystore2` (`data/misc/keystore` inside `userdata-*.img`), but `gatekeeperd`
  and the TEE gatekeeper are shared with the host. Therefore do not set a
  PIN/pattern or enroll a fingerprint in the guest system: this may overwrite
  host state.
- **Camera is intentionally disabled:** the host `cameraserver` crashes the
  guest `system_server`.
- **Wi-Fi and DNS** work, but netId conflicts between host and guest are
  possible; restarting `netd` fixes them (already automated).
- **ADB in the guest is separate.** Emulated storage is mounted at
  `/storage/emulated/0` (and `/storage/self/primary`), so `/sdcard` in the
  guest session is accessible; installing apps:
  `adb push app.apk /data/local/tmp/` → `pm install -r --user 0 ...`.
- **Google Play cannot install apps.** Tapping “Install” in Play finishes with
  code `1047` (“Free up space”) even though there is enough free space: Play
  crashes before creating the install session and downloading. Installing via
  `adb`/`pm install` works. The root cause is still under investigation (see
  `STATUS.md`).
- **Low battery.** At 10–20% under load, a hardware power-off is possible.
  Charge the phone before testing.
- **Reboot on return (fixed in 1.7.4).** In 1.7.3 `50_return.sh` looked for
  guest processes by the substring `z9_stage` in `mountinfo`. But
  `20_prepare.sh` mounts the rootfs and payload loops in the host namespace,
  so that string was present in **every** host process: return found ~965
  “guest” PIDs and killed host `vold`, after which init ran
  `reboot_on_failure reboot,vold-failed`. In 1.7.4 the guest is identified by
  the process root (`/proc/<pid>/root` inside rootfs / device / loop-root),
  and host processes do not match the filter. The firmware still retains
  `reboot_on_failure` for `vold`, but now nothing touches it.
- **Hardware reset on long idle (not fully understood).** In the 1.7.6 test,
  after ~6–10 minutes of idle in the GSI the device once went into hard reset
  (`vivoboot.bootreason=...PS_HOLD`). At the same time `kmsg` has no panic or
  watchdog trigger, `pet_watchdog` ran until the last second, dropbox has no
  `SYSTEM_RESTART`, and `gh-watchdog` is enabled (`disable=0`). So according
  to the logs this is neither `reboot_on_failure` nor a disabled watchdog; the
  cause is at the platform level. `60_logs.sh` collects `watchdog_diag.log`
  for further diagnostics. Until this is clarified, do not leave the GSI
  unattended for long periods.
- **Root is lost after reboot** (a SukiSU quirk).
- **Upgrading to 1.9.x:** the layout changed to `images/<id>/system.raw` and
  `userdata-lineage.img`; the payload installer automatically migrates the old
  `system.raw` and `userdata.img`. Guest data from 1.6.x is still not migrated.
  The old `/data/local/tmp/z9_stage/data` directory remains on disk until
  removed manually.
- **Unlocking without a password (1.7.3+).** The guest has its own
  `keystore2`: during a session the host instance is stopped, and the guest
  starts its own `/system/bin/keystore2` with its database in
  `userdata-*.img`. Therefore `user 0` creates its own synthetic password and
  protector key on this device — the OriginOS password is not needed, and the
  specific phone's seed and keys are no longer used. This works because guest
  `/data` is a plain ext4 image, not real FBE. Apps that need Android Keystore
  get a separate guest namespace; host keys from the GSI are unreachable. As
  before, do not set a lock screen/PIN or fingerprint in the GSI:
  `gatekeeperd` and the TEE are shared with the host.
- The bootanimation fix in 1.6.8 (`service.bootanim.exit` and forced panel
  brightness) is still being tested on the device.

---

## Roadmap

- **2.0.2** (`versionCode 42`) — fixed Evolution X 12.4 booting to the home
  screen. Root cause of the crash: the guest Android 17 `system_server` died
  with `SIGABRT` in `SensorService` (`assertion "bad access: a wrong tag"`)
  because the vendor sensors HAL is declared as AIDL V2 while the guest
  `libsensorservice.so` is built for V3. EvoX now ships a patched copy of its
  own `libsensorservice.so` (tag checks in `convertToSensorEvent` replaced
  with NOPs, as in the Lineage profile). Additionally: EvoX's
  `services_patched.jar` was updated to the tested upstream variant; in
  `50_return.sh` guest processes are identified by the root device of
  `/proc/<pid>/root` (not by `/postinstall`), property restoration and a clean
  host `surfaceflinger` restart were added, host `zygote` is restarted again
  if needed, and guest `logcat`/dropbox are copied; log export no longer
  copies huge `kmsg`/`logcat` files in full and does not hit the timeout. The
  LineageOS profile was not changed.
- **2.0.1** (`versionCode 41`) — fixed Evolution X unpacking
  (“image unpacking failed (code 10)”). The cached archive in the app's cache
  is always named `gsi-evox.7z` even though it is `.img.xz` inside; the script
  detected the format by extension and passed the filename to 7zz, while the
  xz stream silently returned 0 bytes with exit code 0 — the size did not
  match the pin. Now the format is detected by magic bytes
  (`fd 37 7a 58 5a 00`), plus there is a retry without the filename.
  LineageOS is unaffected.
- **2.0** (`versionCode 40`) — major storage and network update.
  `StorageManager` in the guest `services.jar` now exposes synthetic volumes
  `emulated;0` and `private` (`getVolumeList` and `getVolumes`):
  `sm list-volumes all` shows mounted volumes, screenshots,
  `content://media/external_primary`, file picking, and downloads to
  “Downloads” work. Guest app networking was fixed: `netfix` fills both `netd`
  BPF maps (`uid_permission_map` and `uid_owner_map`) for uid ≥ 10000, and a
  keeper refreshes them every 15 s — DNS and downloads work in all apps, not
  just the browser. The storage patch was also built for Evolution X
  (preserving its previous `services.jar` modifications), and the payload was
  split by `lineage`/`evox` profiles so each system gets its own set. UI:
  animations and micro-interactions, removed extra toasts, polished the main
  screen. Known limitation: Google Play still shows “Free up space” (code
  1047) when installing — APKs can be installed via `adb`/`pm install`.
- **1.9.0** (`versionCode 35`) — new UI based on `дизайн.md`: a carousel of
  system cards with mini-tabs, preparation telemetry right on the card, a
  session terminal, and a settings screen. Added a third system to the APK —
  **Evolution X 12.4** (Android 17) with a pinned archive from GitHub, a
  separate `userdata-evox.img`, and a `profiles/evox` patch profile.
  LineageOS Vanilla and GApps share `userdata-lineage.img`. The layout moved
  to `images/<id>/system.raw` with automatic migration from the old layout.
  Each system's downloads are cached separately.
- **1.8.0** — two hardcoded variants in one APK: **Vanilla** and **GApps
  (MindTheGapps)**.
- **1.7.8** — fixed device reset after ~6 minutes of session. Cause —
  `vivo_daemon` (HangVivo): when host `system_server` disappears it arms the
  PMIC watchdog (`vivo_wdt_monitor_start:0x03|300` +
  `pmic_wdt_enable:0x03|300`, loop `120/100 ×3`), and `init`-disable no longer
  helps. During a session the daemon is put into `SIGSTOP`, a suppressor
  watches for restarts, and `50_return.sh` sends `SIGCONT` only after host
  `system_server` is back up. `gh-watchdog` on the other hand is kept enabled
  (`disable=0`): upstream `echo 1` stops petting and itself leads to
  `PMIC_WATCHDOG_S2`. The separate `wdog_guard.sh` was removed. Verified:
  20.5 minutes of session, zero watchdog triggers, clean return.
- **1.7.7** — interim build (`versionCode 33`): the same `vivo_daemon` fix,
  plus investigation notes in `STATUS.md`.
- **1.7.6** — fixed emulated storage: when there is no primary volume,
  `StorageManager` adds a synthetic `external_primary` (`emulated;0` →
  `/storage/emulated/0`), so `MediaProvider` finds the volume (`scan_volume`
  no longer throws `Volume external_primary not found`), and screenshots and
  downloads work. Also `/storage/emulated/0`, `/storage/self/primary`, and
  `/mnt/user/0/emulated` are mounted in the container. Watchdog is no longer
  disabled: `gh-watchdog/disable` is forced to `0`, `pet_watchdog` is
  checked, and diagnostics were added to `60_logs.sh`.
- **1.7.4** — fixed return: guest processes are identified by root, not by the
  `z9_stage` string in `mountinfo`. In 1.7.3 the filter matched host processes
  and killed host `vold` → reboot (`vold-failed`). Plus detailed logging of
  every killed guest PID.
- **1.7.3** — universal unlocking: the guest starts its own `keystore2` and
  creates its own SP on any Z9 Turbo, without the OriginOS password and
  without being tied to a specific device's keys.
- **1.7.2** — reliable exit via Vol Up + Vol Down: host surfaceflinger comes
  back immediately after the guest stops (the screen does not stay black), the
  panel is kept on, gh-watchdog is not re-enabled until reboot, and
  `return.log` was added.
- **1.7.1** — working launch with isolated `/data` on a sparse ext4 image
  `userdata.img`: passwordless seed synthetic password, GSI unlocks without
  the OriginOS password.
- **1.7.0** — first release with sparse `userdata.img`.

---

## Manual launch without the APK

If the APK is unavailable but you have root, ADB, and an already deployed
payload:

```sh
adb shell mkdir -p /data/local/tmp/z9_stage/images/lineage-vanilla
adb push LineageOS-23.2-20260524-VANILLA-EXT4-GSI.7z /data/local/tmp/z9_stage/vanilla.7z
```

```sh
su -c '
  cd /data/local/tmp/z9_stage
  mkdir -p images/lineage-vanilla
  LD_LIBRARY_PATH=$PWD/lib ./7zz e -so vanilla.7z \
    LineageOS-23.2-20260524-VANILLA-EXT4-GSI.img > images/lineage-vanilla/system.raw.part
  echo "7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff  images/lineage-vanilla/system.raw.part" | sha256sum -c -
  mv -f images/lineage-vanilla/system.raw.part images/lineage-vanilla/system.raw
  chcon u:object_r:apex_data_file:s0 images/lineage-vanilla/system.raw
  echo 7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff > images/lineage-vanilla/.image_verified
  printf "lineage-vanilla\n" > active_system
  printf "userdata-lineage\n" > active_userdata
  rm -f vanilla.7z
'
```

```sh
su -c 'sh /data/local/tmp/z9_stage/20_prepare.sh'
su -c 'sh /data/local/tmp/z9_stage/start_bg.sh'
```

For Evolution X manually: put `.img.xz` into the stage, unpack
`LD_LIBRARY_PATH=$PWD/lib ./7zz e -so archive.img.xz > images/evox/system.raw.part`,
rename to `images/evox/system.raw`, verify sha256
`e5a0b0c167e3bcbfda2b184a837ac5549145e24661cc87d36a487dee3fcc7993`,
write it to `images/evox/.image_verified`, and put `evox` in `active_system`
and `userdata-evox` in `active_userdata`.

Return:

```sh
su -c 'sh /data/local/tmp/z9_stage/50_return.sh'
```

---

## Security

The project does not modify stock partitions, but it works with root and mounts
images under `/data`. Back up important data before experimenting. The author
is not responsible for possible data loss, bootloader lock, or other
consequences.

Do not publish device serial numbers, ADB keys, or personal data in issues and
logs.

---

## Credits

- Userspace approach and volume-chord idea — **hollowroot (NeFaniZzz)**.
- Base script structure — adapted from **OneLineage**.
- Implementation for iQOO Z9 Turbo — **iqoofurry**.
- GSI — **MisterZtr** (SourceForge).
- EvoX launch — skb8
- Evolution X GSI — **Doze-off / EvoX_treble** (GitHub).
- LineageOS — the **LineageOS** team.
