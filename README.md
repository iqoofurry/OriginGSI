# OriginGSI

**LineageOS 23.2 (Android 16) как userspace-контейнер на iQOO Z9 Turbo.**
Без перепрошивки, без изменения разделов и без затрагивания стоковых данных.

Проект запускает распакованный GSI-образ в отдельном mount namespace поверх
OriginOS: ядро и часть HAL остаются стоковыми, а framework, SurfaceFlinger,
zygote и приложения — гостевыми. Управление вынесено в Android-приложение
**OriginGSI** (Java + XML, без Gradle).

> English: a userspace LineageOS 23.2 GSI container for the iQOO Z9 Turbo
> (OriginOS 16 / Android 16), controlled by a small sideloaded APK. No stock
> partitions are modified.

---

## Возможности

- Загрузка LineageOS 23.2 до рабочего стола (SetupWizard → launcher).
- Гостевые `surfaceflinger`, `bootanimation`, `zygote64`, `system_server`.
- Тач, аппаратные кнопки, навигация, звук.
- Wi-Fi гостя и проводной ADB во время сессии.
- Выход из гостя: **Vol Up + Vol Down, удерживать 2 секунды**; после
  того как экран погаснет, кнопки можно отпустить.
- Health-watchdog: аварийный возврат при сбое загрузки, падении
  `system_server` или низком заряде.
- Скачивание GSI с SourceForge с докачкой, проверка sha256 архива,
  распаковка потоком, проверка образа и payload.
- Гостевая `/data` — разреженный ext4-образ `userdata.img` (логически
  16 ГиБ). Приложения и настройки гостя переживают выход и повторный запуск,
  а на диске образ занимает только фактически записанные блоки.
- Образ, payload и логи — в `/data/local/tmp/z9_stage`; кэш загрузки —
  в приватном каталоге приложения. Стоковые данные не изменяются.

Текущая версия APK: **1.7.8** (`versionCode 34`), пакет `com.iqoofurry.gsi`.

---

## Требования

| Что | Значение |
|---|---|
| Устройство | iQOO Z9 Turbo (PD2352 / V2352GA) |
| Прошивка | OriginOS 16 / Android 16 |
| Root | SukiSU / KernelSU (`u:r:ksu:s0`) |
| Архитектура | arm64 (GSI только 64-бит) |
| ADB | по проводу USB |
| Свободное место | от 10 ГиБ (образ ~2.7 ГиБ; гостевая `/data` растёт по мере установки) |
| Заряд | не ниже 10 %; для тяжёлых установок — выше 50 % |

Root в SukiSU временный и может теряться после перезагрузки — перед запуском
проверьте, что приложение получило `su`.

---

## Быстрый старт

### 1. Собрать APK

Нужен Android SDK с `build-tools/34.0.0` и `platforms/android-34`.

```sh
SDK=/path/to/android-sdk ./gsi/gsi-launcher/build_apk.sh
```

Результат: `gsi/gsi-launcher/dist/z9-gsi-launcher.apk`.
Готовый APK также лежит в
[Releases](https://github.com/iqoofurry/OriginGSI/releases).

### 2. Установить на телефон

```sh
adb push gsi/gsi-launcher/dist/z9-gsi-launcher.apk /data/local/tmp/origin-gsi.apk
adb shell pm install -r -g --user 0 /data/local/tmp/origin-gsi.apk
```

Если `adb install` падает на Incremental (`INSTALL_FAILED_MEDIA_UNAVAILABLE`),
используйте именно связку `adb push` + `pm install`, как выше.

### 3. Подготовить GSI

1. Откройте **OriginGSI** и выдайте приложению root в SukiSU.
2. Нажмите **«Скачать и подготовить»** — архив скачается с SourceForge,
   проверится по sha256, распакуется и разложится в
   `/data/local/tmp/z9_stage`.
3. Нажмите **«Запустить LineageOS»**. Приложение свернётся, экран перейдёт
   в гостевую систему.

### 4. Выйти обратно в OriginOS

**Vol Up + Vol Down, 2 секунды.** Как только экран погаснет — отпустите
кнопки: возврат уже запущен и занимает несколько секунд. Держать кнопки
дальше не нужно (долгое удержание может привести к аппаратному сбросу).
Авто-возврат по умолчанию выключен; health-watchdog срабатывает только при
сбое. Ход возврата пишется в `/data/local/tmp/z9_stage/data/return.log`.

---

## Как это работает

```
OriginOS (host)
│
├─ host kernel / binder / servicemanager / vendor HAL   (общие)
├─ host vold / gatekeeperd / netd                       (общие)
├─ host UI                                             (останавливается)
│
└─ unshare -m  →  chroot/pivot_root в $STAGE/rootfs
   ├─ guest keystore2  (свой SP, свой /data/misc/keystore)
   ├─ guest surfaceflinger
   ├─ guest bootanimation
   ├─ guest zygote64  →  system_server  →  приложения
   └─ guest /data  →  loop-ext4  $STAGE/userdata.img  (sparse, 16 ГиБ)
```

Ключевые правила:

- GSI-образ (`system.raw`) монтируется **read-only** через loop.
- Гостевая `/data` — отдельный ext4-образ в stage, смонтированный через
  loop **read-write**. Host `/data` и host-логи не трогаются; при выходе
  образ отмонтируется, при следующем запуске — `e2fsck` и повторное
  монтирование.
- Host UI останавливается на время сессии, затем поднимается обратно.
- Сеть: host и гость используют один `netd`, поэтому перед стартом гостя
  сети host очищаются, а после возврата — сети гостя.

Скрипты контейнера лежат в
`gsi/gsi-launcher/assets/scripts/`; они же попадают в APK и раскладываются
в `/data/local/tmp/z9_stage` при подготовке.

---

## Структура репозитория

```
.
├── README.md
├── .gitignore
└── gsi/gsi-launcher/            # OriginGSI: APK-лаунчер
    ├── src/                     # Java-исходники
    ├── res/                     # layout, strings, drawables
    ├── assets/scripts/          # скрипты контейнера (payload)
    ├── assets/payload/          # бинарники payload
    ├── assets/7zz               # распаковщик 7z (arm64)
    ├── assets/gsi.json          # закреплённые параметры GSI
    ├── assets/payload.list      # sha256 файлов payload
    ├── payload.map              # карта «куда / откуда / права»
    ├── AndroidManifest.xml
    ├── build_apk.sh             # сборка без Gradle
    └── dist/
        ├── z9-gsi-launcher.apk
        └── z9-gsi-launcher.apk.sha256
```

---

## Закреплённый образ

| Параметр | Значение |
|---|---|
| GSI | LineageOS 23.2, Vanilla, EXT4 |
| Версия | `20260524` |
| Источник | SourceForge, MisterZtr |
| Архив sha256 | `4eba20225472917923c4ba6f2367ba99babcd4c847b03ddd97c315745c54c2da` |
| Размер архива | `922022276` |
| Образ sha256 | `7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff` |
| Размер образа | `2733260800` |

Любое несовпадение размера или sha256 блокирует запуск. Подменить образ
без выпуска нового APK нельзя.

---

## Ограничения

- **Не для повседневного использования.** Это экспериментальный контейнер.
- **64-бит only.** 32-битные APK (`armeabi-v7a`) не устанавливаются и не
  запускаются: в контейнере только `zygote64`.
- **Общие vendor HAL, `gatekeeperd` и `vold`.** `keystore2` у гостя теперь
  свой (`data/misc/keystore` внутри `userdata.img`), но `gatekeeperd` и
  TEE-gatekeeper общие с host. Поэтому в гостевой системе не задавайте
  PIN/графический ключ и не записывайте отпечаток: это может затереть
  состояние host.
- **Камера намеренно отключена:** host `cameraserver` роняет гостевой
  `system_server`.
- **Wi-Fi и DNS** работают, но возможны конфликты netId между host и
  гостем; лечится перезапуском `netd` (уже автоматизировано).
- **ADB в госте — отдельный.** Эмулированное хранилище монтируется в
  `/storage/emulated/0` (и `/storage/self/primary`), поэтому `/sdcard` в
  гостевой сессии доступен; установка приложений:
  `adb push app.apk /data/local/tmp/` → `pm install -r --user 0 ...`.
- **Низкий заряд.** На 10–20 % под нагрузкой возможен аппаратный сброс
  питания. Заряжайте телефон перед тестами.
- **Ребут при возврате (исправлено в 1.7.4).** В 1.7.3 `50_return.sh`
  искал гостевые процессы по подстроке `z9_stage` в `mountinfo`. Но
  `20_prepare.sh` монтирует rootfs и payload-loop'ы в host-namespace,
  поэтому эта строка была у **каждого** host-процесса: возврат находил
  ~965 «гостевых» PID и убивал host `vold`, после чего init выполнял
  `reboot_on_failure reboot,vold-failed`. В 1.7.4 гость определяется по
  корню процесса (`/proc/<pid>/root` внутри rootfs / device / loop-root),
  host-процессы под фильтр не попадают. На прошивке по-прежнему остаётся
  `reboot_on_failure` у `vold`, но теперь его никто не трогает.
- **Аппаратный сброс при долгом простое (до конца не выяснен).** В тесте
  1.7.6 после ~6–10 минут простоя в GSI устройство один раз ушло в hard
  reset (`vivoboot.bootreason=...PS_HOLD`). При этом в `kmsg` нет паники и
  срабатывания watchdog, `pet_watchdog` шёл до последней секунды, в dropbox
  нет `SYSTEM_RESTART`, `gh-watchdog` включён (`disable=0`). То есть по
  логам это не `reboot_on_failure` и не отключённый watchdog; причина на
  уровне платформы. `60_logs.sh` собирает `watchdog_diag.log` для
  дальнейшей диагностики. До выяснения не оставляйте GSI надолго без
  действий.
- **Root теряется после перезагрузки** (особенность SukiSU).
- **Обновление до 1.7.x:** гостевая `/data` переезжает в `userdata.img`;
  данные гостя из 1.6.x автоматически не переносятся. Старый каталог
  `/data/local/tmp/z9_stage/data` остаётся на диске до ручной очистки.
- **Разблокировка без пароля (1.7.3+).** У гостя собственный `keystore2`:
  на время сессии host-экземпляр останавливается, а гость поднимает свой
  `/system/bin/keystore2` с базой в `userdata.img`. Поэтому `user 0` сам
  создаёт synthetic password и ключ-протектор на этом аппарате — пароль
  OriginOS не нужен, seed и ключи конкретного телефона больше не
  используются. Это возможно потому, что гостевой `/data` — обычный
  ext4-образ, а не настоящий FBE. Приложения, которым нужен Android
  Keystore, получают отдельный гостевой namespace; ключи host из GSI
  недоступны. По-прежнему не задавайте локскрин/PIN и отпечаток в GSI:
  `gatekeeperd` и TEE общие с host.
- Исправление bootanimation в 1.6.8 (`service.bootanim.exit` и принудительная
  яркость панели) ещё проверяется на устройстве.

---

## Дорожная карта

- **1.7.8** (текущая) — устранён сброс устройства через ~6 минут сессии.
  Причина — `vivo_daemon` (HangVivo): при пропаже host `system_server` он
  взводит PMIC-watchdog (`vivo_wdt_monitor_start:0x03|300` +
  `pmic_wdt_enable:0x03|300`, пет `120/100 ×3`), и `init`-disable уже не
  спасает. На сессию демон переводится в `SIGSTOP`, suppressor следит за
  перезапуском, `50_return.sh` делает `SIGCONT` только после подъёма host
  `system_server`. `gh-watchdog` наоборот держится включённым (`disable=0`):
  upstream `echo 1` останавливает петтинг и сам приводит к
  `PMIC_WATCHDOG_S2`. Отдельный `wdog_guard.sh` удалён. Проверено: 20.5 мин
  сессии, ни одного взвода watchdog, возврат штатный.
- **1.7.7** — промежуточная сборка (`versionCode 33`): тот же фикс
  `vivo_daemon`, плюс документация разбора в `STATUS.md`.
- **1.7.6** — починено эмулированное хранилище: `StorageManager`
  при отсутствии primary-тома добавляет синтетический `external_primary`
  (`emulated;0` → `/storage/emulated/0`), поэтому `MediaProvider` находит
  том (`scan_volume` больше не бросает `Volume external_primary not found`),
  работают скриншоты и загрузки. Плюс `/storage/emulated/0`,
  `/storage/self/primary` и `/mnt/user/0/emulated` монтируются в контейнере.
  Watchdog больше не отключается: `gh-watchdog/disable` принудительно `0`,
  `pet_watchdog` проверяется; добавлена диагностика в `60_logs.sh`.
- **1.7.4** — исправлен возврат: гостевые процессы определяются
  по корню, а не по строке `z9_stage` в `mountinfo`. В 1.7.3 фильтр
  совпадал с host-процессами и убивал host `vold` → перезагрузка
  (`vold-failed`). Плюс подробный лог каждого убитого гостевого PID.
- **1.7.3** — универсальная разблокировка: гость поднимает
  собственный `keystore2` и создаёт свой SP на любом Z9 Turbo, без пароля
  OriginOS и без привязки к ключам конкретного аппарата.
- **1.7.2** — надёжный выход по Vol Up + Vol Down: host
  surfaceflinger поднимается сразу после остановки гостя (экран не остаётся
  чёрным), панель удерживается включённой, gh-watchdog не включается обратно
  до перезагрузки, добавлен `return.log`.
- **1.7.1** — рабочий запуск с изолированной `/data` на разреженном
  ext4-образе `userdata.img`: passwordless seed synthetic password, GSI
  разблокируется без пароля OriginOS.
- **1.7.0** — первый выпуск со sparse `userdata.img`.
- **1.8.0** — два жёстко закреплённых варианта в одном APK:
  **Vanilla** и **GApps (MindTheGapps)**.

---

## Ручной запуск без APK

Если APK недоступен, но есть root, ADB и уже разложенный payload:

```sh
adb shell mkdir -p /data/local/tmp/z9_stage
adb push LineageOS-23.2-20260524-VANILLA-EXT4-GSI.7z /data/local/tmp/z9_stage/vanilla.7z
```

```sh
su -c '
  cd /data/local/tmp/z9_stage
  LD_LIBRARY_PATH=$PWD/lib ./7zz e -so vanilla.7z \
    LineageOS-23.2-20260524-VANILLA-EXT4-GSI.img > system.raw.part
  echo "7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff  system.raw.part" | sha256sum -c -
  mv -f system.raw.part system.raw
  chcon u:object_r:apex_data_file:s0 system.raw
  echo 7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff > .image_verified
'
```

```sh
su -c 'sh /data/local/tmp/z9_stage/20_prepare.sh'
su -c 'sh /data/local/tmp/z9_stage/start_bg.sh'
```

Возврат:

```sh
su -c 'sh /data/local/tmp/z9_stage/50_return.sh'
```

---

## Безопасность

Проект не изменяет стоковые разделы, но работает с root и монтирует образы
в `/data`. Перед экспериментами сделайте резервную копию важных данных.
Автор не несёт ответственности за возможную потерю данных, блокировку
загрузчика или другие последствия.

Не публикуйте в issue и логах серийные номера устройства, ADB-ключи и
персональные данные.

---

## Credits

- Идея userspace-подхода и volume-chord — **hollowroot (NeFaniZzz)**.
- Базовая структура скриптов — адаптация **OneLineage**.
- Реализация под iQOO Z9 Turbo — **iqoofurry**.
- GSI — **MisterZtr** (SourceForge).
- LineageOS — команда **LineageOS**.
