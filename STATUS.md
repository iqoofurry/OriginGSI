# STATUS — 2026-12-12

> Хранилище/EvoX: вся диагностика и планы фикса — в `STORAGE_EVOX.md`.
> Этот файл — про **вылет контейнера** (единственная задача сейчас).

Текущее состояние **нашего** форка LineageOS-контейнера (iQOO Z9 Turbo / OriginOS 16)
и ближайшие задачи. Upstream-репозиторий: <https://github.com/skb8/OriginGSI>.

---

## 1. Где мы сейчас

- Локальный репозиторий: `/home/vsx0m/Проекты/gsi`.
- Наш коммит/тег: `9437e97` / `v1.7.6` (versionCode 23), но манифест и
  `build_apk.sh` подняты до **1.7.8 / versionCode 34** — иначе не встаёт поверх
  upstream 1.8.10 (versionCode 32).
- На устройстве **наш APK 1.7.8** (versionCode 34, подпись .debug.keystore
  совпадает с прежней), sha256 последней сборки
  `1854139475ee665394e08a2af3a4042e85099b97f62a3f16a8b0a105e2e2d91e`.
  Payload в `/data/local/tmp/z9_stage` раскатан из APK
  (`30_takeover.sh` sha256 `f5fdd0e041c7ca76d84c85dabf31c3a0713f858385621c5912e2f7d8999174ce`,
  `50_return.sh` sha256 `4d640a012c52f229df473168c06c711ff64d1297445bb8ab52c601a36895654d`),
  образ — LineageOS 23.2 `7b9ba62e…` (профиль `lineage-23.2-20260524`, `userdata.img`).
- Клон upstream для сравнения: `/tmp/opencode/OriginGSI2` (commit `50218aa`).
- Пакет `com.iqoofurry.gsi`, имя **OriginGSI**, Java + XML без Gradle.
  Инструкция по сборке — `gsi/gsi-launcher/build_apk.sh`, результат в `dist/`.

### Проверка 12.12 (итог: вылет устранён)

- Сессия стартовала 16:35, гость загрузился (`boot completed after 40s`,
  `SurfaceFlingerAIDL` зарегистрирован).
- `vivo_daemon` переведён в `SIGSTOP` на время сессии (см. §2).
- **Сессия прожила 1228 с (~20.5 мин) и снята вручную через `50_return.sh`.**
  За всё время: `dmesg | grep -c "pmic_wdt_enable:0x03"` = **0**,
  `pet_watchdog`/`vfcs_kick_watchdog` идут, ребута нет, `ro.boot.bootreason`
  остался `reboot` от прошлой аварии.
- Возврат: host UI поднялся (system_server 814, zygote 757, SF 400),
  `vivo_daemon` разморожен (`SIGCONT`, state `S`), SELinux `Enforcing`. Это и
  есть подтверждающий прогон фикса.

### Незакоммиченные правки (эта итерация — только фикс вылета)

- `30_takeover.sh` — убран рестарт host `system_suspend` и dummy `/sys/power/state`
  (это была причина смерти гостя); gh-watchdog: `force 0`, никогда `1`;
  `vivo_daemon` → `SIGSTOP` на сессию (suppressor следит за перезапуском);
  suppressor вынесен в отдельный файл с самозавершением; `wdog_guard.sh` удалён.
- `50_return.sh` — снимает маркер `session_alive`, убрана возня с
  `system_suspend`/dummy, gh-watchdog не трогается, `vivo_daemon` получает
  `SIGCONT` только после подъёма host `system_server`.
- `40_inner.sh` — гейт готовности `SurfaceFlingerAIDL` перед стартом zygote.
- `health_watchdog.sh` — новый детект «сессия умерла» (SS и zygote гостя исчезли).
- `30_takeover.sh` — kmsg-логгер: единственный писатель (`pkill -f "cat /dev/kmsg"`
  перед стартом), старый лог уходит в `kmsg.prev.log`; logcat держим 2 часа
  вместо 30 минут.
- `20_prepare.sh`, `framework_patched.jar` — правки прошлых итераций (хранилище,
  отложено).

---

## 2. Причина вылета (найдена 12.12)

Симптом: через ~5–10 минут сессии гость умирает, экран чёрный, затем устройство
сбрасывается (`HARD_RESET/PMIC_WATCHDOG_S2` или `PS_HOLD`).

Цепочка:

1. `30_takeover.sh` гасил и поднимал **host** `android.system.suspend-service`,
   чтобы подсунуть ему dummy `/sys/power/state` (защита от suspend).
2. Гость и host делят один `servicemanager`. Гостевой `PowerManagerService`
   в конструкторе делает `acquire_wake_lock` → `waitForService("suspend_control")`.
3. Сервис в этот момент не зарегистрирован → гость **навсегда** зависает в
   `nativeAcquireSuspendBlocker`.
4. Через 60 с гостевой Watchdog убивает `system_server`, zygote выходит:
   `*** WATCHDOG KILLING SYSTEM PROCESS ... GOODBYE!` → `Exit zygote because
   system server ... has terminated`.
5. Suppressor продолжает держать host `zygote`/`surfaceflinger` выключенными →
   UI не возвращается → через несколько минут железо сбрасывает устройство.

Прямое доказательство — гостевой ANR `anr_2026-12-10-17-14-33-058`
(сессия 17:12, сброс в 17:18):

```
"main" prio=5 tid=1 Native
  native: #05 ... libbinder.so (CppBackendShim::waitForService+580)
  native: #06 ... libbinder_ndk.so (AServiceManager_waitForService+92)
  native: #07 ... libhardware_legacy.so (getSystemSuspendServiceOnce)
  native: #08 ... libhardware_legacy.so (acquire_wake_lock+1224)
  native: #09 ... libandroid_servers.so (nativeAcquireSuspendBlocker+64)
  at ...power.PowerManagerService.nativeAcquireSuspendBlocker(Native method)
  at ...PowerManagerService$SuspendBlockerImpl.acquire
  at ...PowerManagerService.<init>
  at ...SystemServer.startBootstrapServices
```

### Вторая причина того же исхода: гонка «SF ещё не готов»

В логе 10.12 18:51–18:52 видно второй сценарий: гостевой `SurfaceFlinger`
умер сразу после старта, `system_server` 60 с ждал `SurfaceFlingerAIDL` /
`nativeGetCompositionDataspaces`, и его убил Watchdog:

```
18:51:23  init: Unable to set property "ctl.interface_start" to "aidl/SurfaceFlingerAIDL"
18:51:24+ system_server: Waited one second for SurfaceFlingerAIDL   (× ~40)
18:52:29  Watchdog: *** WATCHDOG KILLING SYSTEM PROCESS: Blocked in handler
          on main thread (main) for 60s
          at android.view.SurfaceControl.nativeGetCompositionDataspaces(Native Method)
          at ...DisplayManagerService.<init>
18:52:29  *** GOODBYE!
```

`takeover.log` той сессии прямо показывает: `SurfaceFlinger: ALIVE` →
`Launching guest Zygote & SystemServer` → `Killed`. То есть проверка «жив»
проходила, а к моменту старта SS SF уже не было.

### Главная причина сброса устройства: PMIC-watchdog от `vivo_daemon`

Даже когда гость жив, устройство сбрасывалось через ~6 минут. Причина — не
gh-watchdog, а **vivo HangVivo**:

1. Мы штатно гасим **host** `system_server` (он не нужен, гость занимает его
   место). `vivo_daemon` (ppid 1, `init.svc.vivo_daemon=running`) считает это
   зависанием.
2. Через ~2.5 мин он запускает `sh`, и в `dmesg` появляется цепочка:
   ```
   wdog: [<pid>|sh] vivo_wdt_monitor_start:0x03|300
   wdog: [<pid>|sh] pmic_wdt_enable:0x03|300
   wdog: [<pid>|sh] qcom_pon_wd_set_system_magic: 0x03
   wdog: [<pid>|sh] qcom_pon_wd_enable: 1
   wdog: [<pid>|sh] pmic_wdt_pet_timer_start: 120/100, cycle 3
   ```
3. `init` почти сразу вызывает `vivo_wdt_monitor_stop` / `pmic_wdt_disable /
   qcom_pon_wd_enable 0`, но таймер всё равно стреляет: сброс ровно через
   ~350–360 с после взвода. В `persist.sys.boot.reason.history` это
   `PMIC_WATCHDOG_S2` (или пустой `vivoboot.bootreason` + `ro.boot.bootreason=reboot`).

Проверено трижды: взводы 14:54, 15:49, 16:22 — каждый раз сброс через ~6 мин.
`gh-watchdog` при этом был **включён** (`disable=0`), `pet_watchdog` шёл.
То есть gh-watchdog и PMIC-watchdog — разные сущности, и выключение первого
(как делает upstream `skb8/OriginGSI` 1.8.10, `echo 1 > .../disable`) только
ухудшает картину. Наш `9437e97` (1.7.6) с `disable=0` был прав.

**Фикс:** на всю сессию `vivo_daemon` переводится в `SIGSTOP` (не `kill` —
init не перезапускает живой процесс). Suppressor раз в 10 с проверяет, не
поднялся ли демон заново, и снова его останавливает. `50_return.sh` делает
`SIGCONT` **только после того, как host `system_server` уже жив** (иначе
HangVivo снова взведёт таймер).

### Почему стабильный EvoX в это не попал

EvoX-сессия 11.12 16:22–17:16 прожила 54 минуты и вернулась по Vol-chord.
Её `run.log` начинается с `gh-watchdog disabled for session`, и в нём нет
ни одного упоминания `system_suspend`/`nostate` — то есть на тех скриптах
host-сервис suspend не перезапускался и host `system_server`/HangVivo не
провоцировались так, как у нас. Наш форк 1.7.6 (`30_takeover.sh`,
md5 `84fc7ea9…`) выполнял перезапуск `system_suspend` — это сходится с ANR
выше: первая причина смерти гостя привязана именно к нему.

### Что проверено экспериментально (12.12, на живом ядре)

| Проверка | Результат |
|---|---|
| Причина сброса | `vivo_daemon` → `sh` → `vivo_wdt_monitor_start:0x03|300`; сброс ~360 с |
| Взводы в рабочих 14 ч (`kmsg.prev.log`) | 1 взвод (при старте сессии), `vivo_wdt_monitor_start_kernel_alarm` 44 395 раз от `android.system.suspend-service` — это штатный петтинг, сброса не было |
| `vivo_daemon` в `SIGSTOP` | 20.5 мин сессии, `pmic_wdt_enable:0x03` = 0, ребута нет |
| `gh-watchdog disable=0` на сессии | `pet_watchdog`/`vfcs_kick_watchdog` идут, сам по себе сброса не даёт |
| `echo 1 > gh-watchdog/.../disable` | останавливает петтинг → через ~360 с `PMIC_WATCHDOG_S2` (это и есть ошибка upstream) |
| `echo 0 > /sys/kernel/kme/wdt/enable_monitor` | в сессии rc=1 (не пишется), штатный disable делает init |
| `pet_watchdog` в упавшей сессии | 61 вызов (мало), `vfcs_kick_watchdog` 41; в рабочей — 1291/много |
| `/proc/last_kmsg`, `pstore`, `logdump` | пусто — прошлый крах ядра недоступен |

Вывод: **выключать gh-watchdog нельзя** (upstream 1.8.10 ошибается), а
причину сброса надо гасить в `vivo_daemon`. Отдельный сторож записи в
`enable_monitor` (`wdog_guard.sh`) не нужен — удалён.

### Что ещё отмечено (не причина, но рядом)

- Guest dropbox (`userdata.img`, ro в `/data/local/tmp/ud_ro`) содержит только
  `system_app_crash` (SystemUI: `Volume external_primary not found`) и NPE в
  `org.lineageos.audiofx`; `SYSTEM_RESTART` — без причины. Причины ребута там нет.
- Host `init` падал `SIGABRT` с `cannot setexeccon('u:r:qti-testscripts:s0')`
  (`tombstone_13`, 11.12 16:23) — следствие патча SELinux в прошлых версиях;
  сейчас политика не патчится, только `setenforce 0`.
- `logcat.log*` в stage — от 07.12 и 10.12, `kmsg.log` начинается 11.12 11:11.
  Логов именно упавшей сессии 11.12 нет: гость свой `logd` поднять не может
  (`/dev/socket/logd` принадлежит host), Java-зонды в guest ns падают `SIGABRT`.

---

## 3. Что исправлено в скриптах (только вылет)

### `30_takeover.sh`

- **Убран** блок «Host-side блокировка suspend»: больше нет `ctl.stop/start
  system_suspend`, нет bind dummy на `/sys/power/state`, нет маркеров
  `suspend_fs_bound` / `suspend_host_restarted`.
  Вместо этого: если `suspend_control` уже есть — не трогаем; если нет —
  поднимаем один раз и ждём регистрацию **до** старта гостя.
- **gh-watchdog**: `force 0` на сессию, никаких записей `1`. Комментарии
  приведены к политике «НЕ ВЫКЛЮЧАТЬ» (upstream `echo 1` — причина сброса).
  `50_return.sh` значение не меняет.
- **`vivo_daemon` → `SIGSTOP`** на всё время сессии (и в основном пути, и в
  цикле ожидания `/postinstall`), pid пишется в `data/vivo_daemon_stopped.pid`.
  Без этого HangVivo через ~2.5 мин взводит PMIC-watchdog → сброс через ~360 с.
- **Suppressor** вынесен в `$STAGE/data/suppressor.sh`:
  - выходит сразу, если исчез маркер `$STAGE/data/session_alive`;
  - раз в 10 с проверяет, что гостевой mount-ns (`/postinstall`) ещё жив;
  - `50_return.sh` снимает маркер в самом начале, поэтому suppressor гарантированно
    замолкает до того, как начнётся подъём host UI.
- Чистка старых suppressor'ов: `pkill -9 -f "[s]uppressor.sh"` + старый шаблон.
- `wdog_guard.sh` удалён из payload (21 файл) — сторож записи в
  `enable_monitor` не нужен и мог сбивать штатный disable от init.

### `40_inner.sh`

- Перед `exec /data/zygote_exec` ждём `service check SurfaceFlingerAIDL`
  (до 30 с). Если SF умер во время ожидания — не запускаем SS «в пустоту»,
  а пишем в лог `sf_stderr.log` (иначе получаем ровно тот Watchdog-килл).

### `50_return.sh`

- В начале снимается `$STAGE/data/session_alive` (suppressor замолкает).
- Убраны восстановление dummy и рестарт `system_suspend`; осталась только
  уборка следов прошлых версий (`suspend_fs_bound`).
- gh-watchdog только логируется, значение не меняется.
- `vivo_daemon` возвращается из `SIGSTOP` (`SIGCONT`) **только если host
  `system_server` уже поднялся**; если нет — демон остаётся остановленным
  (безопаснее, чем гарантированный сброс через ~6 мин).

### `health_watchdog.sh`

- Новый пункт: если `boot_completed=1`, но гостевой `system_server` исчез и
  контейнерный mount-ns (`/postinstall`) пропал на 45 с (`LOST_TIMEOUT`),
  сессия считается мёртвой → `session_reason` + `50_return.sh`. Раньше в этом
  случае устройство висело с чёрным экраном до аппаратного сброса.
  Гость определяется по `mountinfo`, а не по `pidof`: у host тоже есть
  `zygote`/`system_server`.

Синтаксис всех четырёх скриптов проверен: `sh -n` → OK.

---

## 4. Что делать дальше

Сделано в этой итерации:

1. ~~Собрать APK и поставить поверх 1.8.10~~ → собран 1.7.8 / versionCode 34,
   установлен, payload раскатан, образ LineageOS импортирован.
2. ~~Запустить сессию~~ → запущена, гость загрузился, оба прежних фикса
   (`SurfaceFlingerAIDL`-гейт, `system_suspend` не трогаем) на месте.
3. ~~Найти причину сброса~~ → `vivo_daemon`/HangVivo взводит PMIC-watchdog;
   `gh-watchdog` не трогаем (`disable=0`). `wdog_guard.sh` удалён.
4. ~~Подтвердить фикс прогоном~~ → сессия 20.5 мин, `pmic_wdt_enable:0x03` = 0,
   ребута нет, возврат штатный.

Осталось:

5. Прогнать сессию 30–60+ мин (критическое окно — 10–15 мин) без ручного
   возврата, убедиться, что suppressor не держит `vivo_daemon` вечно и что
   после `SIGCONT` на возврате нет отложенного взвода.
6. Если сброс вернётся — смотреть `dmesg | grep "wdog: "` (кто взводит),
   `data/watchdog.log` (`REASON`), `takeover.log`, `sf_stderr.log`.
7. Закоммитить изменения (список — в конце `STATUS.md`/истории git) и
   обновить README при необходимости.
8. Хранилище/скриншоты и EvoX — после фикса вылета, по `STORAGE_EVOX.md`.

Известный побочный эффект запуска (не вылет): при первом старте после долгого
простоя `suppressor` гасит host `zygote`/`surfaceflinger`, из-за чего ADB-shell
на мгновение показывает `Killed` — сессия при этом продолжается.

---

## 5. Памятка по устройству

- ADB только по проводу, serial `10CF68125T002JT`, root `u:r:ksu:s0`.
- Ничего не писать вне `/data/local/tmp`; гостевая `/data` — отдельный
  `userdata.img`, host `/data` не затрагивается.
- **Не** задавать в GSI локскрин/PIN/отпечаток: `gatekeeperd` и TEE общие с host.
- **Не** патчить загруженную SELinux-политику: только `setenforce 0` (откат в
  `50_return.sh`). Иначе `init` падает на `qti-testscripts`.
- Аварийный выход: Vol Up + Vol Down (2 с). Авто-возврат по умолчанию выключен.
- `adb reboot`, запуск сессии и любые действия с host UI — только с разрешения.
- `/data` почти полон (16 ГБ свободно из 223 ГБ). `kmsg.log` теперь пишется
  одним процессом и старый откладывается в `kmsg.prev.log`.
