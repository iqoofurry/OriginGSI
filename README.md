# OriginGSI

**LineageOS 23.2 и Evolution X 12.4 как userspace-контейнеры на iQOO Z9 Turbo.**
Без перепрошивки, без изменения разделов и без затрагивания стоковых данных.

Проект запускает распакованный GSI-образ в отдельном mount namespace поверх
OriginOS: ядро и часть HAL остаются стоковыми, а framework, SurfaceFlinger,
zygote и приложения — гостевыми. В одном APK лежат три системы — LineageOS
23.2 Vanilla, LineageOS 23.2 GApps и Evolution X 12.4 (Android 17). Нужную
систему выбирают карточкой в приложении; у каждой свой образ и свои данные,
переключение не требует повторной распаковки. Управление вынесено в
Android-приложение **OriginGSI** (Java + XML, без Gradle).

> English: a userspace GSI container for the iQOO Z9 Turbo (OriginOS 16 /
> Android 16). The APK ships three pinned systems (LineageOS 23.2 Vanilla,
> LineageOS 23.2 GApps, Evolution X 12.4) with per-system images and userdata.
> No stock partitions are modified.

---

## Возможности

- Три системы на выбор: **LineageOS 23.2 Vanilla**, **LineageOS 23.2 GApps**
  и **Evolution X 12.4** (Android 17). Карточка системы — это и выбор, и
  кнопка «Скачать и подготовить».
- Загрузка до рабочего стола (SetupWizard → launcher) для каждой системы.
- Гостевые `surfaceflinger`, `bootanimation`, `zygote64`, `system_server`.
- Тач, аппаратные кнопки, навигация, звук.
- Wi-Fi гостя и проводной ADB во время сессии.
- Выход из гостя: **Vol Up + Vol Down, удерживать 2 секунды**; после
  того как экран погаснет, кнопки можно отпустить.
- Health-watchdog: аварийный возврат при сбое загрузки, падении
  `system_server` или низком заряде.
- Скачивание GSI с SourceForge или GitHub с докачкой, проверка sha256
  архива, распаковка потоком, проверка образа и payload. Архивы кэшируются
  по системе.
- Гостевая `/data` — разреженный ext4-образ: `userdata-lineage.img` общий
  для Vanilla и GApps, `userdata-evox.img` — отдельный для Evolution X.
  Приложения и настройки гостя переживают выход и повторный запуск, а на
  диске образ занимает только фактически записанные блоки.
- Настройки: занятое место по системам, размер гостевого образа
  (16 / 24 / 32 ГиБ), очистка данных, удаление образов, экспорт логов.
- Данные, payload и логи — в `/data/local/tmp/z9_stage`; кэш загрузки —
  в приватном каталоге приложения. Стоковые данные не изменяются.

Текущая версия APK: **2.0.2** (`versionCode 42`), пакет `com.iqoofurry.gsi`.

---

## Требования

| Что | Значение |
|---|---|
| Устройство | iQOO Z9 Turbo (PD2352 / V2352GA) |
| Прошивка | OriginOS 16 / Android 16 |
| Root | SukiSU / KernelSU (`u:r:ksu:s0`) |
| Архитектура | arm64 (GSI только 64-бит) |
| ADB | по проводу USB |
| Свободное место | от 14 ГиБ (образы ~2.7–3.4 ГиБ; гостевая `/data` растёт по мере установки) |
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

### 3. Выбрать и подготовить систему

1. Откройте **OriginGSI** и выдайте приложению root в SukiSU.
2. Пролистайте карусель и выберите карточку системы. Мини-табы
   **Vanilla / GApps / Evo X** переключают её одним нажатием.
3. Нажмите на карточке **«Скачать и подготовить»** — архив скачается,
   проверится по sha256, распакуется в `images/<id>/system.raw` и
   разложится payload в `/data/local/tmp/z9_stage`.
4. Повторите для другой системы, если нужна она. Скачанные образы
   хранятся одновременно и не мешают друг другу.

### 4. Запустить систему

Нажмите **«Запустить»** на выбранной карточке. Приложение свернётся,
экран перейдёт в гостевую систему. Перед запуском выбранная система
записывается в `active_system`, а нужный `userdata-*` — в `active_userdata`.

### 5. Выйти обратно в OriginOS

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
   └─ guest /data  →  loop-ext4
        $STAGE/userdata-lineage.img  (LineageOS, 16 ГиБ)
        $STAGE/userdata-evox.img     (Evolution X, 16 ГиБ)
```

Ключевые правила:

- Образы систем лежат раздельно: `$STAGE/images/<id>/system.raw`
  (`lineage-vanilla`, `lineage-gapps`, `evox`); активный выбирает
  `$STAGE/active_system`.
- GSI-образ (`system.raw`) монтируется **read-only** через loop.
- Гостевая `/data` — отдельный ext4-образ в stage, смонтированный через
  loop **read-write**. Host `/data` и host-логи не трогаются; при выходе
  образ отмонтируется, при следующем запуске — `e2fsck` и повторное
  монтирование.
- LineageOS Vanilla и GApps делят `userdata-lineage.img`; Evolution X
  работает со своим `userdata-evox.img`. При смене системы данные другой
  системы остаются на диске.
- Набор патчей framework/zygote берётся из профиля активной системы:
  `$STAGE/profiles/lineage` или `$STAGE/profiles/evox`.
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
    ├── assets/payload/          # бинарники payload (lineage, xgsi, evox)
    ├── assets/7zz               # распаковщик 7z (arm64)
    ├── assets/gsi.json          # закреплённые параметры трёх систем
    ├── assets/payload.list      # sha256 файлов payload
    ├── payload.map              # карта «куда / откуда / права»
    ├── AndroidManifest.xml
    ├── build_apk.sh             # сборка без Gradle
    └── dist/
        ├── z9-gsi-launcher.apk
        └── z9-gsi-launcher.apk.sha256
```

---

## Закреплённые образы

Все параметры (URL, размер, sha256 архива и образа) зашиты в APK и
генерируются в `assets/gsi.json`. Несовпадение размера или sha256
блокирует запуск; подменить образ без выпуска нового APK нельзя.

### LineageOS 23.2 Vanilla

| Параметр | Значение |
|---|---|
| GSI | LineageOS 23.2, Vanilla, EXT4 |
| Версия | `20260524` |
| Источник | SourceForge, MisterZtr |
| Архив sha256 | `4eba20225472917923c4ba6f2367ba99babcd4c847b03ddd97c315745c54c2da` |
| Размер архива | `922022276` |
| Образ sha256 | `7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff` |
| Размер образа | `2733260800` |
| Гостевые данные | `userdata-lineage.img` |

### LineageOS 23.2 GApps

| Параметр | Значение |
|---|---|
| GSI | LineageOS 23.2, GApps (MindTheGapps), EXT4 |
| Версия | `20260524` |
| Источник | SourceForge, MisterZtr |
| Архив sha256 | `22b3c069445cc3d54819361a1636f7b27ff455dc547f300b868cecddb1b2e22d` |
| Размер архива | `1167859370` |
| Образ sha256 | `321ff2fc3a498109bec94a38b515f3c709cc1534320c897cddb587f6aa4303d4` |
| Размер образа | `3446353920` |
| Гостевые данные | `userdata-lineage.img` (общие с Vanilla) |

### Evolution X 12.4

| Параметр | Значение |
|---|---|
| GSI | Evolution X 12.4, Vanilla, ARM64-AB, EXT4 |
| Версия | `20261201` |
| Источник | GitHub, Doze-off/EvoX_treble |
| Архив sha256 | `897cd88fcf1aed1d91f0c0210ffc883e429076fa876637a9ad9aaf4ccea9705e` |
| Размер архива | `1030358452` (`.img.xz`) |
| Образ sha256 | `e5a0b0c167e3bcbfda2b184a837ac5549145e24661cc87d36a487dee3fcc7993` |
| Размер образа | `3352383488` |
| Гостевые данные | `userdata-evox.img` (отдельные) |
| Профиль | `profiles/evox`: SDK 37, `classpath.exports`, `boot.properties` |

Evolution X — Android 17, поэтому для него используется отдельный
`zygote_exec` XGSI, собственный `framework_patched.jar`/`services_patched.jar`
и `boot.properties` (`ro.config.isolated_compilation_enabled=false`,
`persist.sysui.disableBlur=true`). Профиль считается экспериментальным.

---

## Ограничения

- **Не для повседневного использования.** Это экспериментальный контейнер.
- **Evolution X — экспериментально.** Android 17 (SDK 37) требует
  отдельного `zygote_exec` и профиля патчей; возможны несовместимости
  framework/APEX, которые ещё проверяются на устройстве. Если EvoX не
  стартует, вернитесь на LineageOS карточкой — данные LineageOS останутся
  на месте.
- **64-бит only.** 32-битные APK (`armeabi-v7a`) не устанавливаются и не
  запускаются: в контейнере только `zygote64`.
- **Общие vendor HAL, `gatekeeperd` и `vold`.** `keystore2` у гостя теперь
  свой (`data/misc/keystore` внутри `userdata-*.img`), но `gatekeeperd` и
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
- **Google Play не устанавливает приложения.** Нажатие «Установить» в Play
  завершается кодом `1047` («Освободите место»), хотя свободного места
  достаточно: Play падает до создания install-сессии и загрузки. Установка
  через `adb`/`pm install` работает. Причина ещё выясняется (см. `STATUS.md`).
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
- **Обновление до 1.9.x:** раскладка сменилась на
  `images/<id>/system.raw` и `userdata-lineage.img`; установщик payload
  автоматически переносит старые `system.raw` и `userdata.img`. Данные
  гостя из 1.6.x по-прежнему не переносятся. Старый каталог
  `/data/local/tmp/z9_stage/data` остаётся на диске до ручной очистки.
- **Разблокировка без пароля (1.7.3+).** У гостя собственный `keystore2`:
  на время сессии host-экземпляр останавливается, а гость поднимает свой
  `/system/bin/keystore2` с базой в `userdata-*.img`. Поэтому `user 0` сам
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

- **2.0.2** (`versionCode 42`) — исправлен запуск Evolution X 12.4 до
  рабочего стола. Причина падения: гостевой Android 17 `system_server`
  падал с `SIGABRT` в `SensorService` (`assertion "bad access: a wrong
  tag"`), потому что вендорный sensors HAL объявлен как AIDL V2, а
  гостевая `libsensorservice.so` собрана под V3. Для EvoX теперь
  поставляется пропатченная копия его собственной `libsensorservice.so`
  (проверки тега в `convertToSensorEvent` заменены на NOP, как в
  Lineage-профиле). Дополнительно: `services_patched.jar` EvoX обновлён
  до протестированного upstream-варианта; в `50_return.sh` гостевые
  процессы определяются по device корня `/proc/<pid>/root` (а не по
  `/postinstall`), добавлены восстановление свойств и чистый перезапуск
  host `surfaceflinger`, повторный запуск host `zygote`, копирование
  гостевого `logcat`/dropbox; экспорт логов больше не копирует огромные
  `kmsg`/`logcat` целиком и не упирается в таймаут. Профиль LineageOS
  не изменён.
- **2.0.1** (`versionCode 41`) — исправлена распаковка Evolution X
  («распаковка образа не удалась (код 10)»). Архив в кэше приложения всегда
  называется `gsi-evox.7z`, хотя внутри `.img.xz`; скрипт определял формат
  по расширению и передавал 7zz имя файла, а xz-поток в ответ молча отдавал
  0 байт с кодом 0 — размер не совпадал с пином. Теперь формат определяется
  по magic-байтам (`fd 37 7a 58 5a 00`), плюс есть повторная попытка без
  имени файла. LineageOS не затронут.
- **2.0** (`versionCode 40`) — большое обновление хранилища и
  сети. `StorageManager` в гостевом `services.jar` теперь отдаёт
  синтетические тома `emulated;0` и `private` (`getVolumeList` и
  `getVolumes`): `sm list-volumes all` показывает смонтированные тома,
  работают скриншоты, `content://media/external_primary`, выбор файлов и
  скачивание в «Загрузки». Исправлена сеть гостевых приложений: `netfix`
  заполняет оба BPF-набора `netd` (`uid_permission_map` и `uid_owner_map`)
  для uid ≥ 10000, keeper обновляет их раз в 15 с — DNS и загрузки
  работают во всех приложениях, а не только в браузере. Патч хранилища
  собран и для Evolution X (с сохранением его прежних модификаций
  `services.jar`), payload разделён по профилям `lineage`/`evox`, поэтому
  каждая система получает свой набор. UI: анимации и микровзаимодействия,
  убраны лишние toast, отполирован главный экран. Известное ограничение:
  Google Play всё ещё показывает «Освободите место» (код 1047) при
  установке — APK ставятся через `adb`/`pm install`.
- **1.9.0** (`versionCode 35`) — новый UI по `дизайн.md`:
  карусель карточек систем с мини-табами, телеметрия подготовки прямо на
  карточке, терминал сессии, экран настроек. В APK добавлена третья
  система — **Evolution X 12.4** (Android 17) с закреплённым архивом с
  GitHub, отдельным `userdata-evox.img` и профилем патчей `profiles/evox`.
  LineageOS Vanilla и GApps делят `userdata-lineage.img`. Раскладка
  переведена на `images/<id>/system.raw` с автоматической миграцией
  старого layout. Скачивание каждой системы кэшируется отдельно.
- **1.8.0** — два жёстко закреплённых варианта в одном APK:
  **Vanilla** и **GApps (MindTheGapps)**.
- **1.7.8** — устранён сброс устройства через ~6 минут сессии.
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

---

## Ручной запуск без APK

Если APK недоступен, но есть root, ADB и уже разложенный payload:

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

Для Evolution X вручную: положите `.img.xz` в stage, распакуйте
`LD_LIBRARY_PATH=$PWD/lib ./7zz e -so archive.img.xz > images/evox/system.raw.part`,
переименуйте в `images/evox/system.raw`, сверьте sha256
`e5a0b0c167e3bcbfda2b184a837ac5549145e24661cc87d36a487dee3fcc7993`,
запишите его в `images/evox/.image_verified`, а в `active_system` —
`evox`, в `active_userdata` — `userdata-evox`.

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
- Запуск EvoX — skb8
- Evolution X GSI — **Doze-off / EvoX_treble** (GitHub).
- LineageOS — команда **LineageOS**.
