# Хранилище в EvoX-контейнере: что выяснено и как чинить

> Состояние на 12.12.2026. Устройство `10CF68125T002JT` (iQOO Z9 Turbo,
> OriginOS 16, SDK 36), гость — Evolution X 12.4 (Android 17, SDK 37),
> профиль `evox-12.4-20261201`.
> Документ фиксирует **диагностику** (сессии 11–12.12) и **варианты фикса**.
> Ничего из предложенного ниже в EvoX ещё не проверено на устройстве.

---

## 1. Симптом

Скриншоты и любая запись через MediaStore падают, потому что в гостевом
`system_server` нет ни одного тома хранилища, в частности `external_primary`.

Цепочка вызовов:

```
MediaStore.getExternalVolumeNames(ctx) / insert(content://media/external_primary/...)
  └─ StorageManager.getStorageVolumes()            (клиент, framework.jar)
       └─ IStorageManager.getVolumeList(...)        (binder)
            └─ StorageManagerService.getVolumeList  (сервер, services.jar)
                 └─ mVolumes / mMounts               ← ПУСТО
```

Наблюдённые факты (внутри mnt-ns гостя, `nsenter -t <system_server> -m -- ...`):

| проверка | результат |
|---|---|
| `cmd storage users` | `Can't find service: storage` |
| `dumpsys mount` | `Volumes:` пусто, `Primary storage UUID: null` |
| `sm list-volumes all` | только `private mounted null` |
| `content query content://media/external_primary/images/media` | `IllegalArgumentException: Volume external_primary not found` |
| `/storage/emulated/0` в ns гостя | отсутствует |
| `raw screencap -p ...` | работает (файл пишется напрямую) |
| `/storage/emulated/0` в ns MediaProvider | тома тоже нет |

## 2. Причина

1. **`vold` в системе один — host-овый** (pid 1420, `--blkid_context=...`),
   он виден и в ns гостя с тем же pid. Отдельного гостевого `vold` нет:
   в ns гостя `/dev/socket/vold` отсутствует, в `/dev/socket` только
   `lmkd`, `logd`, `logdw`, `mdns`, `property_service`, `usap_pool_primary`,
   `zygote`.
2. Гость и хост делят **один servicemanager** (`servicemanager` pid 897,
   `hwservicemanager` 898, `vndservicemanager` 899). Поэтому гостевой
   `StorageManagerService` либо вообще не получает сервис `storage`
   (его регистрирует host `system_server` только когда host UI жив, а в
   контейнере host system_server остановлен), либо получает, но **не
   получает callback'ов от vold** — vold уведомляет только тот
   `StorageManagerService`, который подписался при своём старте.
3. Итог: `mVolumes`/`mMounts` в гостевом `StorageManagerService` пустые
   навсегда, `VolumeCache` в MediaProvider нечем наполнить → `external_primary`
   не существует, хотя `/data/media/0` физически доступен.

Следствие: любые «локальные» костыли (bind `/data/media/0` →
`/storage/emulated/0` в нужных ns) дают только файловый доступ, но **не
создают том** в MediaStore, поэтому запись через MediaStore/скриншот
SystemUI всё равно не работает.

---

## 3. Почему не сработал клиентский патч `framework.jar`

Патч v5 (`StorageManager.getStorageVolumes()` + `getPrimaryStorageVolume()`,
синтетический `emulated;0`) был собран и **реально смонтирован** в гостя:
sha256 `8ca4fe36…`, md5 `ca75b5c9…`, `classes3.dex` 8 576 364 байт против
8 447 272 в оригинале, строка `emulated;0` в dex присутствует. Эффекта нет.

Почему:

- В `/proc/<system_server>/maps` `framework.jar` отображён **одним
  отрезком 16 КБ** (`r--s 00fdd000 ... /system/framework/framework.jar`),
  а классы грузятся из precompiled boot image:
  `/memfd:/system/framework/arm64/boot-framework.art`,
  `/memfd:/system/framework/arm64/boot-framework.oat`,
  `/system/framework/boot-framework.vdex` (всё это — `.art/.oat/.vdex`
  из rootfs, открытые и затем распакованные в memfd).
- То есть правки **любого** из 6 dex в `framework.jar` не видны, пока
  boot-образ framework валиден: класс `android.os.storage.StorageManager`
  уже скомпилирован в образе, и ART его из dex не перечитывает.
- Дополнительно: у MediaProvider **свой mnt-ns** (`mnt:[4026535206]`),
  у SurfaceFlinger и storage-keeper'а — `mnt:[4026532394]`, у
  `system_server` — `mnt:[4026534951]`. Поэтому `storage_loop.sh`
  (pid 8661) и `app_storage_loop.sh` (pid 9182) монтируют в **чужой**
  namespace и на `StorageManagerService`/MediaProvider не влияют вообще.

### Что технически проверено

- bind-mount **пустого файла** поверх
  `/system/framework/arm64/boot-framework.art`,
  `.../boot-framework.oat`, `/system/framework/boot-framework.vdex`
  **внутри ns гостя** — разрешён, `rc=0`, `umount` тоже `rc=0`
  (rootfs смонтирован ro loop47, но bind поверх него работает).
  Значит «маскировка» boot-образа возможна.
- Проверить, что после маскировки ART начнёт читать dex из jar, **не
  удалось**: любой запуск `app_process64` в ns гостя (даже `--help`,
  без CLASSPATH, с полным env и через `guest_classpath.sh 37`) падает
  `SIGABRT`, `exit=134`, без tombstone и без логов.

---

## 4. Почему не сработал upstream-фикс `sm mount "emulated;0"`

Upstream 1.8.x после готовности UI выполняет в ns `system_server`:

```sh
nsenter -t $PID -m /system/bin/sm mount "emulated;0"
```

В EvoX это **бесполезно**: в гостевом ns `sm list-volumes all` остаётся
`private mounted null`, `dumpsys mount` — пустой. Причина та же: `sm` —
это тонкая обёртка над binder-вызовом к `StorageManagerService`, а дальше
запрос уходит host-овому `vold` (единственному), который либо не знает
про гость, либо монтирует `emulated` в host-ns, а не в ns гостя; callback
о новом томе до гостевого сервиса не доходит. Т.е. upstream-фикс работает
на их профилях (Lineage/XGSI), но не на EvoX-профиле.

---

## 5. Состояние `services.jar` и `services.odex`

- Upstream-овский `services_patched.jar` для EvoX (sha `1c8a2ab9…`) —
  **не наш storage-патч**: содержит `EvolutionSystemExService`,
  строки `emulated;0` нет, `classes3.dex` побайтово равен стоковому
  (`3fa2174…`), изменены только `classes.dex`/`classes2.dex`.
- `StorageManagerService` лежит в **`classes.dex`** `services.jar`
  (baksmali ~14 835 строк, файл
  `com/android/server/StorageManagerService.smali`):
  - `getVolumeList(ILjava/lang/String;I)[Landroid/os/storage/StorageVolume;`
    начинается ~строка 5768, `return-object v0` — 6658,
    `.end method` — 6687;
  - строка `const-string/jumbo v17, "stub_primary"` — 6616
    (внутренняя логика «заглушки» primary, можно опереться).
- В образе EvoX **есть** precompiled
  `/system/framework/oat/arm64/services.odex` (4 346 072 байт),
  `services.vdex` (337 032), `services.art`.
  **Не подтверждено**, использует ли их гость. По опыту Lineage
  (`PROGRESS.md` §6) ART грузит `classes.dex` из odex, игнорируя jar,
  поэтому для правок `classes.dex` odex нужно убрать из образа.
  Недостаточно проверено: `strings` по выгруженным odex/vdex дал 0 даже
  для контрольных строк — метод проверки невалиден, надо смотреть
  `/proc/<system_server>/maps` (`services.odex`, `services.art`,
  `services.vdex`, `memfd:/system/framework/oat/...`).

---

## 6. План фикса: серверный патч в `services.jar` (основной)

Идея: не заставлять vold уведомлять гостя, а **синтезировать** primary-том
прямо в `StorageManagerService.getVolumeList()`, если реальный список пуст.

1. Достать `classes.dex` из оригинального EvoX `services.jar`, сделать
   baksmali (`-a 34`, smali 3.x; api 37 не поддерживается).
2. В `StorageManagerService.getVolumeList(...)` перед `return-object v0`
   (строка ~6658) вставить проверку длины массива и, если 0, собрать
   массив из одного `StorageVolume`:

   ```smali
   # if-nez(длина) -> собрать синтетический primary
   array-length v1, v0
   if-nez v1, :skip_synth

   new-instance v0, Landroid/os/storage/StorageVolume;
   new-instance v2, Ljava/io/File;
   const-string v3, "/storage/emulated/0"
   invoke-direct {v2, v3}, Ljava/io/File;-><init>(Ljava/lang/String;)V
   # (String volumeId, File path, String description, UserHandle owner, String state)
   const-string v3, "emulated;0"
   const-string v4, "Internal storage"
   invoke-static {p1}, Landroid/os/UserHandle;->of(I)Landroid/os/UserHandle;   # p1 = userId
   move-result-object v5
   const-string v6, "mounted"
   invoke-direct/range {v0 .. v6}, Landroid/os/storage/StorageVolume;-><init>(Ljava/lang/String;Ljava/io/File;Ljava/lang/String;Landroid/os/UserHandle;Ljava/lang/String;)V
   # setPrimary(true), setEmulated(true)
   # … затем new-array v0, v1, [Landroid/os/storage/StorageVolume; + aput-object
   :skip_synth
   return-object v0
   ```

   Точные регистры/сигнатуру конструктора **обязательно** сверить по
   baksmali самого EvoX `framework.jar` (`android/os/storage/StorageVolume.smali`)
   — в API 37 конструктор может быть помечен deprecated, но обычно жив.
   Альтернатива без конструктора: вызвать существующий приватный
   `buildStorageVolume(...)`/`readStorageVolume(...)`, если он есть в этом
   же классе (посмотреть baksmali).
3. Убедиться, что структура, которую читает MediaProvider, совпадает:
   `StorageVolume.getId()=="emulated;0"`, `getMediaStoreVolumeName()` даёт
   `external_primary`, `getState()=="mounted"`, `isPrimary()==true`,
   `getDirectory()!=null`. Если `getMediaStoreVolumeName()` считает имя
   иначе — нужен ещё `setUuid(null)`/`setMediaStoreVolumeName`, см. baksmali.
4. Проблема с `getVolumeList` — метод вызывается и для чужих user'ов
   (например `userId=999`); синтетический том надо добавлять только для
   `userId==0` (или для `userId==UserHandle.myUserId()`), иначе появятся
   лишние тома и/или NPE.
5. **Убрать/замаскировать `services.odex`**: если после патча поведение
   не изменилось — смонтировать `system.raw` rw, удалить
   `system/framework/oat/arm64/services.{odex,art,vdex}` и
   `services.*.fsv_meta` (как в `PROGRESS.md` §6), либо (мягче) в
   `20_prepare.sh`/`40_inner.sh` сделать bind пустого файла поверх них
   **в ns гостя до старта system_server** — но `system_server` стартует
   очень рано, поэтому надёжнее правка образа.
6. Проверка после сессии:
   ```sh
   SS=$(pidof system_server)
   nsenter -t $SS -m -- dumpsys mount | head -30          # Volumes: emulated;0
   nsenter -t $SS -m -- sm list-volumes all
   nsenter -t $SS -m -- content insert --uri content://media/external_primary/images/media \
       --bind _display_name:s:probe.jpg --bind mime_type:s:image/jpeg \
       --bind relative_path:s:DCIM/
   nsenter -t $SS -m -- screencap -p /data/local/tmp/shot.png
   ```

Плюсы: не трогает boot image, работает и для MediaProvider, и для Settings,
и для `sm`. Минусы: патч серверный, надо пересобирать при смене GSI;
`StorageManagerService` может фильтровать/кешировать список по `mMounts`
(если `getVolumeList` вообще не вызывается — смотреть `dumpsys mount`
`mVolumes`).

---

## 7. План B: маскировка boot image + клиентский патч

Если серверный путь почему-то не пойдёт:

1. В `40_inner.sh` (до старта гостевого `system_server` — фактически в
   `20_prepare.sh`, но в ns гостя это невозможно до старта; поэтому
   лучше **на этапе `20_prepare.sh`**, в ns контейнера, до `pivot_root`):
   ```sh
   : > "$ROOTFS/../empty.img"
   for f in system/framework/arm64/boot-framework.art \
            system/framework/arm64/boot-framework.oat \
            system/framework/boot-framework.vdex; do
       mount --bind "$ROOTFS/../empty.img" "$ROOTFS/$f"
   done
   ```
   Проверено: bind поверх ro-rootfs проходит; после маскировки ART обязан
   собрать классы из dex в `framework.jar` (это уже наш патченный jar).
2. Риск: boot image содержит не только framework — там же core-oj и т.д.?
   Нет, это отдельный `boot-framework`; но маскировка вызовет полную
   перекомпиляцию/интерпретацию framework классами → **очень долгий и
   тяжёлый старт** (десятки секунд, много RAM, риск watchdog/hang).
   Для проверки допустимо, для постоянного использования — вряд ли.
3. Проверить, что `app_process64` в гостевом ns в принципе способен
   работать (сейчас SIGABRT даже на `--help` — это отдельный баг,
   возможно из-за расхождения `ANDROID_ART_ROOT`/APEX и missing image;
   надо разобраться до того, как полагаться на этот путь).

---

## 8. План C: патч MediaProvider (APEX payload)

Обойти `StorageManagerService` и научить MediaProvider считать
`/data/media/0` томом `external_primary` напрямую.

- `MediaProvider` в APEX:
  `/apex/com.android.mediaprovider/priv-app/MediaProvider@CP2A.260605.016/MediaProvider.apk`,
  payload-образ `payload_apex-com.android.mediaprovider.img` (loop65).
- Патчить сам APK (замена dex) — можно, но **в payload-образе
  `Free blocks: 8`**, места нет. Варианты:
  - пересобрать payload-образ большего размера (создать новый ext4
    с нужным размером и распаковать apex внутрь) — ломает логику
    `20_prepare.sh` (`payload_*.img` как кэш, проверяется существование);
  - не патчить образ, а **bind-mount'ить готовый APK** поверх файла
    внутри уже смонтированного apex (проверить, проходит ли bind внутри
    `$ROOTFS/apex/...`, и переживёт ли APK-подпись/ART-верификацию);
  - подложить **overlay** (sdcardfs) — нет.
- Патч по смыслу: в `MediaProvider.VolumeCache`/`getVolumeNames` при
  отсутствии `external_primary` добавлять псевдо-том с
  `path=/data/media/0`, `id=emulated;0`. Это точечно и не требует vold,
  но затрагивает внутренние классы MediaProvider (сильно версионно).

Минус: не поможет другим потребителям (`Settings`, `DocumentsUI`,
`Environment.getExternalStorageDirectory`), только MediaStore. Как
временный костыль под скриншоты — годится.

---

## 9. План D (стратегический): гость со своим storage-стеком

Дать гостю **собственный `vold` + собственный `servicemanager`**
(upstream `loader.c` умеет `--private-binder`, но `run_session.sh` его не
передаёт; сейчас гость на общем binder хоста).

- Тогда гостевой `init` поднимет свой `vold`, который смонтирует
  `emulated` на **гостевом** `/data` (sparse `userdata-evox.img`), и
  `StorageManagerService` получит нормальные callback'и.
- Это чинит хранилище «как в настоящем Android», а не синтетикой, и
  попутно снимает целый класс проблем «гость видит host-сервисы».
- Цена: приватный binder — большой отдельный трек (нужно проверить,
  что HAL'ы (sensors, audio, composer, gralloc) продолжают работать:
  они в host `hwservicemanager`/`vndservicemanager`, которые остаются
  общими; приватным делается только `servicemanager` для framework-сервисов).
  Риск: без host `servicemanager` отвалятся `keystore2`-изоляция,
  `installd`, `netd` и пр. — их придётся поднимать в госте тоже.

Рекомендую держать как «правильное» решение на потом, а сейчас делать §6.

---

## 10. Диагностика: что мешает и как обойти

| проблема | детали | обход |
|---|---|---|
| нет гостевых логов | `/dev/socket/logd` принадлежит host logd (pid 19219); гостевой `/system/bin/logd` не стартует (pidof остаётся 19219), `logcat` → `Connection refused`; `log -t ...` пишет в никуда | смотреть только `dumpsys`, `content`, файлы в `/data/local/tmp` через `nsenter`; для отладки — писать маркеры в файл из патченного кода |
| Java-зонды в госте падают | `app_process64` → `SIGABRT`, `exit=134`, даже `--help`; tombstone не пишется | не полагаться на ad-hoc Java; средствами `dumpsys`/`cmd`/`sm` |
| нет tombstone | `/data/tombstones` пуст/нет | — |
| нельзя править ro-rootfs | `rootfs` на loop47 ro | bind-маунты внутри ns; правки образа — только через rw-loop на host |
| storage-keeper в чужом ns | keeper pid 8661 в `mnt:[4026532394]`, `system_server` — `4026534951` | для файлового доступа использовать `nsenter -t <pid> -m` в каждый нужный ns (так и делает `storage_fix.sh`), но том это не создаёт |

## 11. Артефакты и где они лежат

- Репо: `gsi/gsi-launcher/assets/payload/` — `framework_patched.jar` (v5),
  `libsensorservice_patched.so`, `zygote_exec`, `drop_uid`.
- Sensors-фикс EvoX: `libsensorservice_patched.so`
  sha256 `f221baf8ffca401a4e795d894609d173c6fc2eaa682bb06b927f2a2f5e54cd33`
  (60 NOP в `convertToSensorEvent`).
- Устройство: `/data/local/tmp/z9_stage/` — `system.raw` (EvoX),
  `userdata-evox.img`, `profiles/evox-12.4-20261201/`, `payload_apex-*.img`.
- Разбор `services.jar` (был в `/tmp/opencode`, **стёрт** при ребуте ПК
  12.12) — при необходимости пересоздать: `unzip services.jar classes.dex`,
  baksmali, искать `StorageManagerService.getVolumeList`.
- Образ: `incoming/evox/Evox-12.4-GSI_treble_arm64-ab-VANILLA-Official-20261201.img`
  sha256 `e5a0b0c167e3bcbfda2b184a837ac5549145e24661cc87d36a487dee3fcc7993`.

## 12. Что сделать первым делом при следующем подключении устройства

1. `adb devices` — убедиться, что телефон снова в ADB (12.12 устройство
   отсутствовало).
2. Проверить, откуда грузится `StorageManagerService`:
   ```sh
   SS=$(pidof system_server)
   grep -aE 'services\.(odex|art|vdex)|oat/arm64/services' /proc/$SS/maps
   ```
3. Если odex используется — убрать его из образа (rw-loop), иначе сразу
   собирать серверный патч (§6) и доставлять как
   `services_patched.jar` + строка в `payload.list`/`payload.map`.
4. Прогнать сессию и проверить `dumpsys mount` / `sm list-volumes all` /
   `content insert ... external_primary` / системный скриншот.
5. Только после подтверждения — переносить в Lineage-ветку и обновлять
   `STATUS.md`/`PROGRESS.md`, собирать APK.
