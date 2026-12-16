#!/system/bin/sh
# =====================================================================
# 30_takeover.sh  —  оркестратор запуска контейнера LineageOS 23
# Устройство: iQOO Z9 Turbo (OriginOS 16, locked BL, SukiSU temp-root)
#
# БЕЗОПАСНОСТЬ ДАННЫХ ХОСТА:
#  [БЕЗОПАСНО] ни одной записи в реальный /data вне $STAGE
#  [БЕЗОПАСНО] остановка host zygote/SF — runtime-операция UI, данные не
#              затрагиваются; восстановление — 50_return.sh или перезагрузка
#  [БЕЗОПАСНО] setenforce 0 — runtime-only, откатывается в 50_return.sh
#
# Запуск: su -c 'sh /data/local/tmp/z9_stage/30_takeover.sh'
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
ROOTFS="$STAGE/rootfs"
ACTIVE=$(cat "$STAGE/active_system" 2>/dev/null | tr -d ' \r\n')
case "$ACTIVE" in
    lineage-vanilla|lineage-gapps|evox) ;;
    *) ACTIVE=lineage-vanilla ;;
esac
case "$ACTIVE" in
    evox) PROFILE=evox ;;
    *)    PROFILE=lineage ;;
esac
PATCH_DIR="$STAGE/profiles/$PROFILE"
[ -d "$PATCH_DIR" ] || PATCH_DIR="$STAGE"
IMAGE="$STAGE/images/$ACTIVE/system.raw"
ZYGOTE_EXEC="$PATCH_DIR/zygote_exec"
[ -f "$ZYGOTE_EXEC" ] || ZYGOTE_EXEC="$STAGE/zygote_exec"
export ACTIVE PROFILE PATCH_DIR IMAGE ZYGOTE_EXEC
BB=$(which busybox 2>/dev/null || echo "/data/adb/ksu/bin/busybox")
[ -x "$BB" ] || BB=$(find /data/adb /system -name busybox -type f 2>/dev/null | head -n 1)
# setsid нужен всем фоновым сторожам/keeper'ам: без него они умирают вместе с
# adb-сессией. Определяем ДО всех запусков (блок гашения host UI переехал
# ближе к запуску контейнера).
SETSID=""
$BB setsid true 2>/dev/null && SETSID="$BB setsid"
RP=$(which resetprop 2>/dev/null)
[ -x "$RP" ] || for c in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop; do
    [ -x "$c" ] && RP="$c" && break
done

export BB
export STAGE

set_prop() {
    if [ -n "$RP" ] && [ -x "$RP" ]; then
        "$RP" "$1" "$2" 2>/dev/null || true
    else
        setprop "$1" "$2" 2>/dev/null || true
    fi
}

echo "=== LINEAGEOS 23 GSI CONTAINER ON IQOO Z9 TURBO — STARTING ==="

# --- APK session bookkeeping ------------------------------------------------
# Метка нужна приложению, чтобы после возврата host показать длительность
# сессии. Причина возврата пишется watchdog/volpanic в session_reason.
mkdir -p "$STAGE/data" 2>/dev/null
# Причина прошлой загрузки: PMIC_WATCHDOG_S2 = устройство ушло в suspend/S2
# и его сбросил аппаратный watchdog (не наш скрипт и не SELinux).
PREV_START=$(cat "$STAGE/data/session_start" 2>/dev/null)
PREV_END=$(cat "$STAGE/data/session_end" 2>/dev/null)
BOOTREASON=$(grep -o 'vivoboot.bootreason=[^ ]*' /proc/cmdline 2>/dev/null | head -n 1)
[ -n "$BOOTREASON" ] || BOOTREASON="ro.boot.bootreason=$(getprop ro.boot.bootreason 2>/dev/null)"
echo "$BOOTREASON" > "$STAGE/data/last_bootreason" 2>/dev/null
getprop persist.sys.boot.reason.history > "$STAGE/data/bootreason_history.txt" 2>/dev/null
rm -f "$STAGE/data/prev_session_crash" 2>/dev/null
if [ -n "$PREV_START" ] && [ -z "$PREV_END" ]; then
    case "$BOOTREASON" in
        *WATCHDOG*|*watchdog*|*PMIC*|*HARD_RESET*)
            echo "previous session ended by hardware watchdog: $BOOTREASON" \
                > "$STAGE/data/prev_session_crash" 2>/dev/null
            ;;
    esac
fi
date +%s > "$STAGE/data/session_start" 2>/dev/null
rm -f "$STAGE/data/session_end" "$STAGE/data/session_reason" 2>/dev/null

# --- Убрать артефакты старого fp_guard (был в 1.6.2) ------------------------
# guard каждую секунду гасил fingerprint/face HAL, из-за чего гостевой
# system_server зависал в AuthService.refreshVendorServices() и Watchdog
# убивал его (чёрный экран). В 1.6.3+ guard удалён; чистим хвосты.
if [ -e "$STAGE/data/fp_guard" ] || [ -e "$STAGE/data/fp_guard.pid" ]; then
    G=$(cat "$STAGE/data/fp_guard.pid" 2>/dev/null)
    rm -f "$STAGE/data/fp_guard" "$STAGE/data/fp_guard.pid" "$STAGE/data/fp_services_stopped"
    [ -n "$G" ] && kill -9 "$G" 2>/dev/null
fi
# HAL отпечатка/лица общие с host и нужны гостю; если их кто-то остановил — поднять.
for s in biometrics-fingerprint biometrics-face; do
    [ "$(getprop init.svc.$s)" = "stopped" ] && setprop ctl.start "$s" 2>/dev/null
done

# --- Reap stale guest processes (прошлый возврат не удался?) ----------------
# НЕЛЬЗЯ искать гостя по подстроке "z9_stage" в mountinfo: 20_prepare.sh
# монтирует rootfs/payload в HOST-namespace, поэтому такая строка есть у
# каждого host-процесса (в 1.7.3 это привело к kill -9 host vold и
# перезагрузке по reboot_on_failure). Точный признак контейнерного
# mount-namespace — /postinstall: pivot_root в 40_inner.sh оставляет там
# старый root; в host-namespace такой точки нет.
for _gpid in $($BB grep -l " /postinstall " /proc/[0-9]*/mountinfo 2>/dev/null \
        | $BB sed 's#^/proc/##; s#/mountinfo$##'); do
    [ "$_gpid" = "$$" ] && continue
    echo "stale guest process $_gpid: killing $(tr '\0' ' ' < "/proc/$_gpid/cmdline" 2>/dev/null | cut -c1-80)"
    kill -9 "$_gpid" 2>/dev/null || true
done
sleep 1

# --- Battery gate -----------------------------------------------------------
# Проверяем заряд ДО остановки host UI. Если батарея почти пустая, запуск
# отменяется без чёрного экрана и без рестарта SurfaceFlinger — host UI
# остаётся на месте. Health-watchdog (<5%) — вторая линия защиты.
BAT_GATE="${BAT_MIN:-10}"
BAT=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null | tr -d ' \r')
case "$BAT" in
    ''|*[!0-9]*) ;;
    *) if [ "$BAT" -lt "$BAT_GATE" ]; then
           echo "BATTERY LOW: ${BAT}% < ${BAT_GATE}% — запуск отменён, host UI не тронут."
           echo "battery ${BAT}% (launch refused)" > "$STAGE/data/session_reason" 2>/dev/null
           date +%s > "$STAGE/data/session_end" 2>/dev/null
           exit 3
       fi ;;
esac

# --- SELinux: только setenforce 0 -------------------------------------------
# [БЕЗОПАСНО для данных] Права на /dev/binder гостевого surfaceflinger —
# MAC-запрет (не DAC). Переписывать загруженную политику (magiskpolicy/ksud,
# особенно "permissive *") НЕЛЬЗЯ: после этого в tombstones init FATAL
# "cannot setexeccon('u:r:qti-testscripts:s0')" — vendor-тип пропадает из
# политики, init не может запустить сервис. setenforce 0 снимает все MAC-
# проверки, включая binder, и политику не трогает. Выполняется ДО захвата
# /sys/power/wake_lock: запись в него в Enforcing блокируется SELinux.
# Исходный режим запоминаем: 50_return вернёт Enforcing после host UI.
if [ ! -f "$STAGE/data/orig_enforcing" ]; then
    [ "$(getenforce 2>/dev/null)" = "Enforcing" ] \
        && echo 1 > "$STAGE/data/orig_enforcing" 2>/dev/null || true
fi
if [ "$(getenforce 2>/dev/null)" = "Enforcing" ]; then
    echo "setenforce 0 ... (runtime-only, откат в 50_return.sh)"
    setenforce 0 2>/dev/null || true
fi
echo "SELinux mode: $(getenforce 2>/dev/null || echo unknown)"

# --- Блокировка suspend -----------------------------------------------------
# Вторая линия защиты: держим kernel-wakelock «z9_gsi_session» на весь сеанс,
# 50_return.sh снимает его. Замер 12.12: на этом ядре legacy wakelock suspend
# НЕ блокирует (echo freeze в /sys/power/state проходит с rc=0), поэтому
# основная защита — не трогать host system_suspend (см. ниже) и не давать
# экрану гаснуть. Wakelock оставляем как безвредную страховку.
# Перед захватом чистим остаток от прошлого сбоя, чтобы не накапливать имена.
WL="z9_gsi_session"
WLOCK=/sys/power/wake_lock
[ -w /sys/power/wake_unlock ] && echo "$WL" > /sys/power/wake_unlock 2>/dev/null
if [ -w "$WLOCK" ]; then
    echo "$WL" > "$WLOCK" 2>/dev/null
    if $BB grep -qw "$WL" "$WLOCK" 2>/dev/null; then
        echo "suspend blocked: $WL (verified in $WLOCK)"
    else
        echo "WARN: $WL записан, но не виден в $WLOCK — проверь kernel wakelocks"
    fi
else
    echo "WARN: $WLOCK недоступен — suspend не заблокирован"
fi
# Дополнительно выключаем autosleep: некоторые ядра игнорируют legacy
# wakelock, если включён autosleep. Исходное значение вернёт 50_return.
AUTO=/sys/power/autosleep
if [ -w "$AUTO" ]; then
    cat "$AUTO" > "$STAGE/data/orig_autosleep" 2>/dev/null
    echo off > "$AUTO" 2>/dev/null \
        && echo "autosleep=off (was $(cat "$STAGE/data/orig_autosleep" 2>/dev/null))"
else
    echo "autosleep: $AUTO недоступен"
fi

# --- QCOM/Gunyah watchdog: НЕ ВЫКЛЮЧАТЬ ------------------------------------
# Проверено дважды (1.7.6 и 12.12): после записи 1 в gh-watchdog/disable
# pet_watchdog прекращается, и через ~360 с устройство сбрасывается по
# PMIC_WATCHDOG_S2. В рабочих 14-часовых сессиях (disable=0) pet_watchdog
# шёл каждые ~15 с и сбросов не было. Поэтому watchdog держим ВКЛЮЧЁННЫМ.
# В upstream (skb8/OriginGSI 1.8.10) здесь стоит `echo 1` — именно это и
# вызывает вылет; нашу версию НЕ откатывать к upstream.
# Запись 0 уже выключенному драйвер отклоняет (rc=1) — тогда поможет только
# перезагрузка, поэтому 1 не пишем никогда.
GHW=/sys/bus/platform/drivers/gh-watchdog/hypervisor:qcom,gh-watchdog/disable
if [ -e "$GHW" ]; then
    [ "$(cat "$GHW" 2>/dev/null)" = "1" ] && echo 0 > "$GHW" 2>/dev/null || true
    echo "gh-watchdog: disable=$(cat "$GHW" 2>/dev/null) (0 = включён, обязателен)"
else
    echo "WARN: gh-watchdog disable node not found ($GHW)"
fi

# --- Host suspend: НЕ ТРОГАЕМ system_suspend --------------------------------
# Найденная причина вылета (12.12): гостевой system_server живёт на host-сервисе
# android.system.suspend-service (общий servicemanager). Его PowerManagerService
# в конструкторе делает acquire_wake_lock -> waitForService("suspend_control").
# Мы же на старте гасили и поднимали system_suspend, чтобы подсунуть ему dummy
# /sys/power/state. Сервис успевал не зарегистрироваться, и гость навсегда
# зависал в nativeAcquireSuspendBlocker; через 60 с Watchdog убивал
# system_server, zygote выходил, сессия разваливалась, а suppressor продолжал
# держать host zygote/SF выключенными (чёрный экран + сброс по watchdog).
# Подтверждение: гостевой ANR anr_2026-12-10-17-14-33 (сессия 17:12):
#   "main" Native ... getSystemSuspendServiceOnce -> waitForService
#   -> nativeAcquireSuspendBlocker -> PowerManagerService.<init>
# Плюс проверено 12.12: запись 0 в gh-watchdog/disable отклоняется драйвером
# (rc=1), а legacy /sys/power/wake_lock на этом ядре suspend не блокирует
# (echo freeze в state проходит с rc=0 и при удерживаемом wakelock).
# Поэтому: сервис suspend не перезапускаем, dummy в его namespace не вешаем.
# Экран в сессии держим включённым (svc power stayon true в UI activator),
# а сам wakelock оставляем как безвредную вторую линию.
rm -f "$STAGE/data/suspend_fs_bound" "$STAGE/data/suspend_host_restarted"
if service check suspend_control >/dev/null 2>&1; then
    echo "host suspend: system_suspend НЕ трогаем (suspend_control доступен)"
else
    # Сервис не поднят — поднимаем один раз и ждём регистрацию ДО старта гостя.
    echo "WARN: suspend_control отсутствует — поднимаю system_suspend один раз"
    setprop ctl.start system_suspend 2>/dev/null || true
    i=0
    while [ "$i" -lt 40 ]; do
        service check suspend_control >/dev/null 2>&1 && break
        i=$((i + 1))
        sleep 0.25
    done
    service check suspend_control >/dev/null 2>&1 \
        && echo "host suspend: suspend_control зарегистрирован" \
        || echo "!!! host suspend: suspend_control так и не появился — гостевой PowerManagerService зависнет"
fi

# --- SELinux: переключён выше, перед захватом wakelock ---------------------

# --- IMS gate ---------------------------------------------------------------
# [БЕЗОПАСНО] имс-демон host (vivo imsd) держит регистрацию IMS модема —
# не убиваем, ждём регистрации перед pivot.
if ! pidof imsd >/dev/null 2>&1; then
    setprop ctl.start imsd 2>/dev/null || true
fi
ims_i=0
ims_st=1
while [ "$ims_i" -lt 15 ]; do
    if timeout 10 dumpsys telephony.registry 2>/dev/null | grep -q 'mVoiceRegState=0'; then
        ims_st=0
        break
    fi
    ims_i=$((ims_i + 1))
    sleep 2
done
echo "IMS gate: voiceRegState=$ims_st after $((ims_i * 2))s"

# --- ADB keepalive ----------------------------------------------------------
# Старый adb_watchdog удалён: он вслепую писал sys.usb.config="$cfg,adb" и
# ломал gadget (в логе 22:48:26: sys.usb.config=none -> "none,adb").
# Теперь adbd-keeper + TCP 5555 включаются ниже, после остановки host UI.

# --- Props -------------------------------------------------------------------
# [БЕЗОПАСНО] runtime-пропертизы
set_prop ro.control_privapp_permissions log
set_prop persist.sys.disable_rescue true
set_prop sys.rescue_boot_count 0
# RenderEngine: до старта guest surfaceflinger. Skia-бэкенд падает
# (SkiaGLRenderEngine::create SIGABRT) — форсим GLES и логируем причину.
# Оригинал сохраняем: host SF работает на Skia, и оставленный gles убивает
# его (SIGABRT) — 50_return обязан вернуть значение ДО ctl.start surfaceflinger.
if [ ! -f "$STAGE/data/orig_renderengine" ]; then
    _re=$(getprop debug.renderengine.backend 2>/dev/null | tr -d '\r\n')
    case "$_re" in
        ''|gles|GLES|Gles) echo "__UNSET__" > "$STAGE/data/orig_renderengine" ;;
        *) printf '%s\n' "$_re" > "$STAGE/data/orig_renderengine" ;;
    esac
fi
set_prop debug.renderengine.backend gles
for _ap in audio_offload_disable:audio.offload.disable \
           audio_deep_buffer_media:audio.deep_buffer.media \
           audio_offload_video:audio.offload.video; do
    _file=${_ap%%:*}; _key=${_ap#*:}
    [ -f "$STAGE/data/orig_$_file" ] && continue
    _v=$(getprop "$_key" 2>/dev/null | tr -d '\r\n')
    [ -n "$_v" ] && printf '%s\n' "$_v" > "$STAGE/data/orig_$_file" \
        || echo "__UNSET__" > "$STAGE/data/orig_$_file"
done
set_prop audio.offload.disable 1
set_prop audio.deep_buffer.media false
set_prop audio.offload.video false

# --- Verify stage -------------------------------------------------------------
echo "=== Verifying staging environment ==="
if [ ! -f "$IMAGE" ]; then
    echo "ERROR: $IMAGE not found! Скачайте образ в приложении"
    exit 1
fi
if [ ! -f "$ZYGOTE_EXEC" ]; then
    echo "ERROR: $ZYGOTE_EXEC not found!"
    exit 1
fi
[ -f /system/bin/setsid ] || true

# Навигация: host выставляет qemu.hw.mainkeys=1 (у него есть аппаратные
# клавиши / собственный vivo-жест), из-за чего DisplayPolicy гостя считает,
# что navbar не нужен, и НЕ создаёт ни кнопок, ни зоны жестов. Из-за этого
# в настройках не было раздела навигации, а свайпы ничего не делали.
# ВАЖНО: 20_prepare.sh снимает снапшот /dev/__properties__ для гостя,
# поэтому 0 нужно выставить ДО вызова 20_prepare, иначе гость увидит 1.
# DisplayPolicy читает qemu.hw.mainkeys только при создании (boot SS).
if [ ! -f "$STAGE/data/orig_mainkeys" ]; then
    getprop qemu.hw.mainkeys > "$STAGE/data/orig_mainkeys" 2>/dev/null || true
fi
setprop qemu.hw.mainkeys 0 2>/dev/null || true

# bootanim: гость читает service.bootanim.exit из СВОЕГО снапшота property-area.
# Хост к этому моменту уже загружен и держит 1, поэтому снапшот отдавал гостю 1
# -> bootanimation выходил сразу (диагностика 1.6.7: service.bootanim.exit=1).
# Выставляем 0 ДО 20_prepare, иначе в снимок попадёт старое значение.
setprop service.bootanim.exit 0 2>/dev/null || true

# 20_prepare.sh кэширует снапшот property-area. Без этого гость получал
# старое значение mainkeys=1 из предыдущей сессии.
[ -d "$STAGE/props_snapshot" ] && touch "$STAGE/props_snapshot/.stale"
echo "qemu.hw.mainkeys=$(getprop qemu.hw.mainkeys) (гостю нужен navbar)"
echo "service.bootanim.exit=$(getprop service.bootanim.exit) (гостю нужна анимация)"

echo "=== [1/3] Mount hierarchy preparation ==="
/system/bin/sh "$STAGE/20_prepare.sh"
PREP_RET=$?
if [ $PREP_RET -ne 0 ]; then
    echo "ERROR: 20_prepare.sh failed (code $PREP_RET)!"
    exit 1
fi

if [ -s "$PATCH_DIR/guest_sdk" ]; then
    guest_sdk=$(cat "$PATCH_DIR/guest_sdk")
    full_sdk=$($BB sed -n 's/^ro\.build\.version\.sdk_full=//p' "$ROOTFS/system/build.prop")
    if [ "$(/system/bin/chroot "$ROOTFS" /system/bin/getprop ro.build.version.sdk)" != "$guest_sdk" ] ||
       [ "$(/system/bin/chroot "$ROOTFS" /system/bin/getprop ro.build.version.sdk_full)" != "$full_sdk" ]; then
        echo "ERROR: guest SDK property is not $guest_sdk"
        exit 1
    fi
    if [ -f "$PATCH_DIR/classpath.exports" ]; then
        /system/bin/chroot "$ROOTFS" /system/bin/sh /data/origing-si/guest_classpath.sh \
            --validate /data/origing-si/classpath.exports / || {
            echo "ERROR: guest classpath preflight failed"
            exit 1
        }
    fi
fi

# --- TEST LINK MODE -----------------------------------------------------------
# Файл-флаг $STAGE/data/test_link_only: НЕ глушим host UI, только проверяем,
# линковку/preload и старт зиготы ЭТОГО GSI.
# [БЕЗОПАСНО] chroot в RO-rootfs, свой mnt-ns (unshare -m) — маунты исчезают
# при выходе; host /dev/socket не трогаем (в ns — приватный tmpfs).
if [ -f "$STAGE/data/test_link_only" ]; then
    echo "=== TEST LINK MODE (host UI остаётся живым) ==="
    $BB unshare -m $BB sh <<'TL' > "$STAGE/linktest_out.log" 2>&1
STAGE=/data/local/tmp/z9_stage
ROOTFS=$STAGE/rootfs
BB=$(which busybox || echo /data/adb/ksu/bin/busybox)
# КРИТИЧНО: unshare -m сам по себе НЕ изолирует — унаследованные маунты
# остаются в peer-группах хоста, и наши mount'ы протекают обратно (проверено:
# так был снесён host /dev/socket). Сразу делаем всё поддерево private.
$BB mount --make-rprivate / 2>/dev/null || true
cd "$ROOTFS" || exit 1
# Приватный /dev/socket: zygote_exec создаёт там свои сокеты (zygote,
# usap_pool_primary). В своём mnt-ns — host /dev/socket не затрагивается.
$BB umount -l dev/socket 2>/dev/null || true
$BB mount -t tmpfs -o mode=0755 tmpfs dev/socket || { echo "FATAL: tmpfs dev/socket"; exit 1; }
# Пробрасываем host-сокеты, нужные гостю (logd — чтобы видеть логи гостя в
# host logcat; property_service/netd/installd/vold — ранние зависимости SS).
for s in logdw logd property_service netd installd vold mdns netd; do
    [ -e "/dev/socket/$s" ] || continue
    : > "dev/socket/$s"
    $BB mount --bind "/dev/socket/$s" "dev/socket/$s" 2>/dev/null || true
done
# zygote_exec сам выставляет ANDROID_SOCKET_* и делает exec app_process64 с
# --zygote --start-system-server. stderr он пишет в /data/zygote_stderr.log.
rm -f data/zygote_stderr.log
setsid chroot . /system/bin/sh -c 'exec /data/zygote_exec' &
P=$!
sleep 240
kill -9 -"$P" 2>/dev/null || kill -9 "$P" 2>/dev/null
sleep 1
echo "=== guest /dev/socket ==="
chroot . /system/bin/sh -c 'ls -la /dev/socket/' 2>&1 | head -10
echo "=== zygote stderr ==="
cat data/zygote_stderr.log 2>/dev/null | head -40
TL
    echo "--- linktest output ---"
    cat "$STAGE/linktest_out.log" 2>/dev/null | head -60
    echo "--- конец linktest ---"
    echo "Если 'CANNOT LINK EXECUTABLE' нет — линковка ок. Иначе см. 20_prepare 8b."
    echo "Для полноценного запуска: rm $STAGE/data/test_link_only и повторный запуск."
    exit 0
fi

# --- [1.5/3] Host boot settle ------------------------------------------------
# Диагноз 14.12 (прогон supp3): 50_return предыдущей сессии поднял host
# zygote, а тест сразу стартовал гостя. Пока гость грузился, host SS
# завершал свою загрузку: init проигрывал boot-completed действия
# (zram/boottime/service boot), host zygote гиб по таймеру, а следом
# userspace-reboot выкосил и гостя. Ждём, пока host SS проживёт >=30 с.
# Если хост ещё не загружен — 120 с максимум, потом идём дальше.
echo "=== [1.5/3] Host boot settle ==="
HOST_ROOT_DEV=$(stat -L -c %d / 2>/dev/null)
_wait=0; _prev=""; _stable=0; _hp=""; _age=0
while [ "$_wait" -lt 120 ]; do
    _hp=$(pidof system_server 2>/dev/null | awk '{print $1}')
    _age=0; _host_ok=0
    if [ -n "$_hp" ] && [ -d "/proc/$_hp" ]; then
        _rd=$(stat -L -c %d "/proc/$_hp/root" 2>/dev/null)
        _up=$(awk '{printf "%d", $1 * 1000}' /proc/uptime 2>/dev/null)
        _su=$(getprop sys.system_server.start_uptime 2>/dev/null | tr -d '\r\n')
        case "$_su" in
            ''|*[!0-9]*) _age=0 ;;
            *) [ -n "$_up" ] && _age=$((_up - _su)) ;;
        esac
        if [ "$_rd" = "$HOST_ROOT_DEV" ] && [ "$_age" -ge 30000 ] \
           && [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
            _host_ok=1
        fi
    fi
    if [ "$_host_ok" = 1 ]; then
        if [ "$_hp" = "$_prev" ]; then _stable=$((_stable + 1)); else _stable=0; fi
        _prev="$_hp"
        [ "$_stable" -ge 8 ] && break
    else
        _stable=0; _prev=""
    fi
    _wait=$((_wait + 1))
    sleep 1
done
echo "host settle: system_server=${_hp:-none} age=${_age}ms stable=${_stable}s wait=${_wait}s"

# --- keystore2: host-экземпляр -> гостевой ----------------------------------
# Гость создаёт СВОЙ synthetic password и ключ-протектор в
# /data/misc/keystore своего образа (40_inner.sh запускает гостевой
# /system/bin/keystore2). Host-экземпляр на время сессии освобождает имена
# android.security.* в servicemanager; данные host при этом не трогаются.
# 50_return.sh вернёт host keystore2 (маркер keystore_host_stopped).
: > "$STAGE/data/keystore_host_stopped"
setprop ctl.stop keystore2 2>/dev/null || true
sleep 1
# ВАЖНО: именно `service check`, а не `service list`. После смерти
# system_server `service list` пытается достучаться до каждого сервиса
# (interfaceDescriptor) и навсегда зависает на мёртвых binder'ах.
# `service check` делает один запрос к servicemanager и не трогает сервисы.
# 14.12: одного kill -9 не хватало — host keystore2 иногда оставался жив
# (или init успевал перезапустить), и его android.security.* висели в
# servicemanager. Гасим в цикле, пока не исчезнут и процесс, и сервис.
i=0
while [ "$i" -lt 40 ]; do
    _kp=$(pidof keystore2 2>/dev/null)
    if [ -n "$_kp" ]; then
        # Гостя ещё нет, поэтому это гарантированно host-процесс(ы).
        kill -9 $_kp 2>/dev/null || true
    fi
    if [ -z "$_kp" ] && ! service check android.security.maintenance >/dev/null 2>&1; then
        break
    fi
    # Повторный ctl.stop: если init успел поднять сервис заново до
    # обработки первого stop, второй stop его всё равно остановит.
    [ $((i % 4)) -eq 0 ] && setprop ctl.stop keystore2 2>/dev/null || true
    i=$((i + 1))
    sleep 0.25
done
if service check android.security.maintenance >/dev/null 2>&1; then
    echo "WARN: host keystore2 всё ещё в servicemanager (pid=$(pidof keystore2 2>/dev/null) svc=$(getprop init.svc.keystore2 2>/dev/null)) — гость перезапишет сервис"
else
    echo "host keystore2 остановлен (имена android.security.* свободны)"
fi

# netd: host и гость используют ОДИН netd (host /dev/socket виден гостю).
# Host system_server убит выше, но его сети (netId 100/101/102) живут в
# netd, и гость получает EEXIST -> Wi-Fi без resolver-конфига (IP есть,
# DNS "unknown host"). Перезапускаем netd: init поднимет его заново
# (critical service), состояние сетей станет чистым. Это надёжнее
# ndc network destroy, который на этом ядре может зависнуть навсегда.
kill -9 $(pidof netd) 2>/dev/null || true
for i in $(seq 1 40); do
    sleep 0.5
    timeout 2 ndc interface list >/dev/null 2>&1 && break
done
echo "netd restarted: pid=$(pidof netd)"

# --- netfix: BPF-карты netd для гостевых uid ---------------------------------
# В OriginOS доступ приложений к сети включает вендорский
# VivoNetworkManagementService: он пишет в eBPF-карты netd
#   map_netd_uid_permission_map  1 байт, 0x0c = сеть разрешена
#   map_netd_uid_owner_map       8 байт, [5]=0x10 = uid «свой» для netd
# В GSI этого сервиса нет. Без записей eBPF-фильтр netd отдаёт
# EPERM на socket()/sendmsg(), а DnsProxyListener получает uid без
# resolv-netid -> nid:0 и "unknown host" (Firefox, вход в Google).
# Заполняем карты сами для всех app-uid (>=10000); keeper добавляет
# новые uid (установленные/запущенные приложения) на ходу.
netfix_fill() {
    [ -x "$STAGE/netfix" ] || return 0
    [ -e /sys/fs/bpf/netd_shared/map_netd_uid_permission_map ] || return 0
    _ss=$(pidof system_server 2>/dev/null | awk '{print $1}')
    _uids=""
    if [ -n "$_ss" ]; then
        _uids=$($BB nsenter -t "$_ss" -m /system/bin/pm list packages -U 2>/dev/null \
            | grep -o 'uid:[0-9]*' | cut -d: -f2)
    fi
    _uids="$_uids $(for _p in /proc/[0-9]*; do stat -c %u "$_p" 2>/dev/null; done)"
    for _u in $(printf '%s\n' $_uids | sort -u); do
        case "$_u" in ''|*[!0-9]*) continue ;; esac
        [ "$_u" -ge 10000 ] || continue
        "$STAGE/netfix" /sys/fs/bpf/netd_shared/map_netd_uid_permission_map \
            set "$_u" 0c >/dev/null 2>&1
        "$STAGE/netfix" /sys/fs/bpf/netd_shared/map_netd_uid_owner_map \
            set "$_u" 0000100100000000 >/dev/null 2>&1
    done
}
(
    while [ ! -f "$STAGE/data/session_end" ]; do
        netfix_fill
        sleep 15
    done
) </dev/null >/dev/null 2>&1 &

# media.codec: несовпадение AIDL хэшей между host mediaserver и гостевой
# libmedia -> 2M-икловый спин в codec list lookup. Гасим только codecs.
setprop ctl.stop media.codec 2>/dev/null || true
setprop ctl.stop media.metrics 2>/dev/null || true
kill -9 $(pidof media.codec) $(pidof media.metrics) 2>/dev/null || true

# wificond: guest wificond стартует в inner и работает с тем же vendor HAL
setprop ctl.stop wificond 2>/dev/null || true
kill -9 $(pidof wificond) 2>/dev/null || true

# cameraserver: host-экземпляр без camera-provider'а отвечает NPE на
# ICameraService.addListener -> guest system_server падает в
# CameraManager.connectCameraServiceLocked (DisplayContent.<init>).
# Без сервиса media.camera CameraManager корректно откладывает коннект.
setprop ctl.stop cameraserver 2>/dev/null || true
kill -9 $(pidof cameraserver) 2>/dev/null || true

# sensors HAL: host-вендорный HAL объявлен в VINTF как AIDL V2
# (/vendor/etc/vintf/manifest/android.hardware.sensors-multihal.xml:
# <version>2</version>), а гостевой SensorService в LineageOS 23 — V3.
# V3-клиент падал на assert "bad access: a wrong tag" в
# convertToSensorEvent() -> SIGABRT system_server (SensorService).
# 20_prepare.sh подкладывает patched guest libsensorservice (проверки tag
# заменены на NOP), поэтому HAL оставляем РАБОТАЮЩИМ.
# (Если HAL погасить, SensorService зависает в waitForService и Watchdog
#  убивает system_server через 60 с.)

# (qemu.hw.mainkeys=0 выставляется выше, до 20_prepare — см. комментарий там.)

# Всё, что должно пережить обрыв ADB, запускаем через setsid: при падении
# adb-сессии её процесс-группа может получить SIGHUP/SIGKILL, и тогда
# сторож/авто-возврат умирают (именно так chord не сработал в прошлый раз).
SETSID=""
$BB setsid true 2>/dev/null && SETSID="$BB setsid"

# Чужие/старые сторожи не должны мешать (adb_watchdog писал невалидный
# sys.usb.config "none,adb").
pkill -9 -f adb_watchdog 2>/dev/null || true
pkill -9 -f "getevent -l" 2>/dev/null || true
pkill -9 -f "[u]sb_keeper_run.sh" 2>/dev/null || true
pkill -9 -f "[t]ouch_keeper_run.sh" 2>/dev/null || true

# (Suppressor создаётся и запускается выше — сразу после гашения host UI,
#  см. блок "Host UI suppressor".)

# --- PMIC-watchdog guard ----------------------------------------------------
# Причина взвода — vivo_daemon (HangVivo), а не gh-watchdog: он видит
# пропажу host system_server и через ~2.5 мин запускает `sh` с
# `vivo_wdt_monitor_start:0x03|300`. Поэтому vivo_daemon выше переведён в
# SIGSTOP на всю сессию (suppressor следит за перезапуском). Отдельный
# сторож записи в enable_monitor больше не нужен.

# --- USB-ADB keeper (проводной ADB) ----------------------------------------------
# [ВАЖНО] Свойства глобальные: гостевой system_server (UsbDeviceManager)
# пишет sys.usb.config=none, host-init разбирает gadget и проводной ADB
# пропадает. Wi-Fi при этом уходит к гостевым сервисам, поэтому TCP-ADB
# не спасает. Keeper (host ns) возвращает "adb" в пределах ~2 с.
cp -f "$STAGE/usb_keeper.sh" "$STAGE/data/usb_keeper_run.sh" 2>/dev/null || true
chmod 755 "$STAGE/data/usb_keeper_run.sh" 2>/dev/null || true
if [ -f "$STAGE/data/usb_keeper_run.sh" ]; then
    $SETSID $BB sh "$STAGE/data/usb_keeper_run.sh" </dev/null >/dev/null 2>&1 &
    echo $! > "$STAGE/data/usb_keeper.pid"
    echo "USB-ADB keeper запущен (держим sys.usb.config=adb)"
fi

# --- Touch keeper (vendor vivo_ts) ----------------------------------------------
# Host system_server останавливается, и vendor-драйвер тача остаётся с
# lcd_on=0 -> физические касания не попадают в evdev, гость видит пустой
# event5. Keeper держит lcd_on=1/force_normal=1, пока жив контейнер.
cp -f "$STAGE/touch_keeper.sh" "$STAGE/data/touch_keeper_run.sh" 2>/dev/null || true
chmod 755 "$STAGE/data/touch_keeper_run.sh" 2>/dev/null || true
if [ -f "$STAGE/data/touch_keeper_run.sh" ]; then
    $SETSID $BB sh "$STAGE/data/touch_keeper_run.sh" </dev/null >/dev/null 2>&1 &
    echo $! > "$STAGE/data/touch_keeper.pid"
    echo "Touch keeper запущен (vivo_ts: lcd_on=1)"
fi

# --- Аварийный выход по кнопкам громкости ---------------------------------------
# Volume Up + Volume Down, удержание 2 с -> 50_return.sh.
# Быстрее и надёжнее, чем ждать авто-возврат.
cp -f "$STAGE/volpanic.sh" "$STAGE/data/volpanic_run.sh" 2>/dev/null || true
chmod 755 "$STAGE/data/volpanic_run.sh" 2>/dev/null || true
if [ -f "$STAGE/data/volpanic_run.sh" ]; then
    $SETSID $BB sh "$STAGE/data/volpanic_run.sh" </dev/null >/dev/null 2>&1 &
    echo $! > "$STAGE/data/volpanic.pid"
    echo "Аварийный выход: зажать Vol Up + Vol Down на 2 секунды"
fi

# --- Авто-возврат ----------------------------------------------------------------
# Последняя страховка, если и кнопки, и ADB недоступны: через AUTO_RETURN_SEC
# (по умолчанию 300 с = 5 мин) вызвать 50_return.sh, если не создан
# $STAGE/data/keepalive.
AUTO_RETURN_SEC="${AUTO_RETURN_SEC:-300}"
rm -f "$STAGE/data/keepalive"
# AUTO_RETURN_SEC=0 — таймер не запускать (поведение APK по умолчанию:
# авто-возврата при здоровой сессии нет, работает только health-watchdog).
if [ "$AUTO_RETURN_SEC" != "0" ]; then
    $SETSID $BB sh -c "sleep $AUTO_RETURN_SEC; [ -f '$STAGE/data/keepalive' ] || { echo timeout > '$STAGE/data/session_reason'; sh '$STAGE/50_return.sh'; } > '$STAGE/data/auto_return.log' 2>&1" \
        </dev/null >/dev/null 2>&1 &
    echo $! > "$STAGE/data/auto_return.pid"
    echo "Авто-возврат через ${AUTO_RETURN_SEC}s"
else
    echo "Авто-возврат выключен (AUTO_RETURN_SEC=0)"
fi

# --- Health-watchdog ---------------------------------------------------------
# Срабатывает ТОЛЬКО при сбое: boot не завершён за 180 с, >=3 рестартов
# system_server за 2 мин, батарея < 5%. На здоровую сессию не влияет.
cp -f "$STAGE/health_watchdog.sh" "$STAGE/data/health_watchdog_run.sh" 2>/dev/null || true
chmod 755 "$STAGE/data/health_watchdog_run.sh" 2>/dev/null || true
if [ -f "$STAGE/data/health_watchdog_run.sh" ]; then
    $SETSID $BB sh "$STAGE/data/health_watchdog_run.sh" </dev/null >/dev/null 2>&1 &
    echo $! > "$STAGE/data/watchdog.pid"
    echo "Health-watchdog запущен"
fi

# --- kmsg-логгер: чтобы после перезагрузки понять, что случилось с USB ---
# Только один писатель: если прошлые сессии оставили `cat /dev/kmsg`, они
# писали в тот же файл втроём (803 МБ и тройные дубли строк).
pkill -9 -f "cat /dev/kmsg" 2>/dev/null || true
sleep 0.3
# Старый лог не удаляем, а откладываем в сторону (это единственный источник
# для разбора прошлой сессии). Держим только один предыдущий.
[ -f "$STAGE/data/kmsg.log" ] && mv -f "$STAGE/data/kmsg.log" "$STAGE/data/kmsg.prev.log" 2>/dev/null || true
$SETSID $BB sh -c "cat /dev/kmsg > '$STAGE/data/kmsg.log' 2>/dev/null" </dev/null >/dev/null 2>&1 &

# --- logcat-логгер (rotating 4x4MB, 30 мин) -------------------------------
# Гостевые логи идут в host logd через общий /dev/socket/logdw. Нужен, чтобы
# после сброса/зависания увидеть, например, "WATCHDOG KILLING SYSTEM PROCESS"
# и на чём именно висел гость (kmsg этого не показывает).
# Держим 2 часа (было 30 мин — не хватало на длинную сессию), 4 файла по 4 МБ.
# ВАЖНО: прошлые сессии оставляли ЖИВЫЕ logcat-писатели (по одному на
# сессию). Они писали в тот же файл со своими fd/позициями и после ротации
# держали старые inode, из-за чего свежие (гостевые) строки не попадали в
# logcat.log. Гасим всех старых писателей перед стартом нового.
pkill -9 -f "[l]ogcat -b all -v threadtime -r 4096 -n 4 -f" 2>/dev/null || true
pkill -9 -f "[t]imeout 7200 logcat -b all" 2>/dev/null || true
pkill -9 -f "[l]ogcat -b all" 2>/dev/null || true
sleep 0.5
$SETSID $BB sh -c "timeout 7200 logcat -b all -v threadtime -r 4096 -n 4 -f '$STAGE/data/logcat.log'" </dev/null >/dev/null 2>&1 &

# --- Снимки состояния на 20-й и 60-й секунде ------------------------------------
# Нужны, чтобы понять, кто реально держит дисплей (host SF мог перезапуститься
# после обрыва adb-сессии) и какой mnt-ns у процессов.
cat > "$STAGE/data/diag.sh" <<'DIAG'
#!/system/bin/sh
BB=$(which busybox 2>/dev/null || echo /data/adb/ksu/bin/busybox)
[ -x "$BB" ] || BB=/system/bin/busybox
echo "=== diag $(date) ==="
echo "-- ps --"
ps -A -o pid,ppid,name,args 2>/dev/null | grep -E "zygote|surfaceflinger|system_server|bootanimation|wificond" | grep -v grep
echo "-- mnt ns --"
for n in surfaceflinger zygote64 zygote_exec system_server bootanimation; do
    for p in $(pidof "$n" 2>/dev/null); do
        echo "$n pid=$p mnt=$(readlink /proc/$p/ns/mnt 2>/dev/null) cmd=$(tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null)"
    done
done
echo "-- init.svc --"
for s in zygote zygote_secondary surfaceflinger bootanim adbd; do
    echo "$s=$(getprop init.svc.$s)"
done
echo "-- usb --"
echo "sys.usb.config=$(getprop sys.usb.config)"
# --- guest storage/media диагностика (external_primary) ---
GPID=$(pidof system_server 2>/dev/null | awk '{print $1}')
if [ -n "$GPID" ]; then
    echo "-- guest sm list-volumes (pid=$GPID) --"
    $BB nsenter -t "$GPID" -m -- /system/bin/sm list-volumes all 2>&1 | head -20
    echo "-- guest MediaProvider volumes --"
    $BB nsenter -t "$GPID" -m -- /system/bin/dumpsys activity provider com.android.providers.media.module 2>&1 \
        | grep -A8 -E "mAttachedVolumes|Volume cache state:" | head -40
    echo "-- guest dumpsys mount (volumes) --"
    $BB nsenter -t "$GPID" -m -- /system/bin/dumpsys mount 2>&1 | grep -iE "volume|emulated" | head -30
    echo "-- guest /storage paths --"
    $BB nsenter -t "$GPID" -m -- /system/bin/ls -la /storage/emulated/0 /storage/self/primary 2>&1 | head -8
    echo "-- guest content external --"
    $BB nsenter -t "$GPID" -m -- /system/bin/content query --uri content://media/external/images/media --projection _id 2>&1 | head -5
    MPID=$(pidof com.android.providers.media.module 2>/dev/null | awk '{print $1}')
    if [ -n "$MPID" ]; then
        echo "-- media provider ns storage (pid=$MPID) --"
        $BB nsenter -t "$MPID" -m -- /system/bin/ls -la /storage/emulated/0 2>&1 | head -6
    fi
fi
DIAG
chmod 755 "$STAGE/data/diag.sh"
$SETSID $BB sh -c "sleep 20; sh '$STAGE/data/diag.sh' > '$STAGE/data/diag_20s.log' 2>&1; \
    sleep 40; sh '$STAGE/data/diag.sh' > '$STAGE/data/diag_60s.log' 2>&1" </dev/null >/dev/null 2>&1 &

# --- [2/3] Stop host UI --------------------------------------------------------
# [БЕЗОПАСНО для данных] Убиваются только UI-процессы host (zygote/SF).
# НЕ ТРОГАЕМ: audioserver, vold, apexd, vendor HALs, RIL —
# гость живёт с ними через общий binder.
# ИСКЛЮЧЕНИЕ: cameraserver гасим (см. ниже) — без camera-provider он
# отдаёт NPE на ICameraService.addListener и роняет guest system_server.
echo "=== [2/3] Stopping host UI processes ==="
# --- vivo_daemon: не даём взвести PMIC-watchdog ------------------------------
# Причина вылетов (12.12): как только host system_server пропадает (мы его
# штатно гасим ради гостя), vivo_daemon через несколько минут запускает
# `sh`, который делает `vivo_wdt_monitor_start:0x03|300` и
# `pmic_wdt_pet_timer_start:120/100/3`. Через ~350-360 с устройство
# сбрасывается. init успевает вызвать `vivo_wdt_monitor_stop`, но таймер
# всё равно стреляет (проверено три раза: 14:54, 15:49, 16:22).
# SIGSTOP (а не kill) — init не перезапускает живой процесс. 50_return.sh
# делает SIGCONT. Проверено 12.12: с остановленным vivo_daemon взводов
# watchdog нет вообще, сессия живёт >10 мин.
VD=$(pidof vivo_daemon 2>/dev/null | awk '{print $1}')
if [ -n "$VD" ]; then
    echo "$VD" > "$STAGE/data/vivo_daemon_stopped.pid" 2>/dev/null
    kill -STOP "$VD" 2>/dev/null \
        && echo "vivo_daemon остановлен (SIGSTOP pid=$VD): PMIC-watchdog не взводится"
fi
# Остатки suppressor из прошлой сессии (новый — файл suppressor.sh,
# старый — инлайновый while-цикл).
pkill -9 -f "[s]uppressor.sh" 2>/dev/null || true
pkill -9 -f "while true; do \[ \"\\\$(getprop init.svc.zygote)" 2>/dev/null || true
# Останавливаем host UI ТОЛЬКО штатно, через init (ctl.stop), и ждём, пока
# init признает сервисы остановленными. Причина (прогон 21:46-21:49):
# kill -9 ЖИВОГО critical-сервиса init считает крэшем. Четыре таких крэша
# за 240 с -> init делает userspace-reboot: гасит экран и убивает ВСЕ
# процессы, включая только что поднятого гостя (у нас гость дожил до
# system_server и был выкошен ровно на 2.5-й минуте). Чистый ctl.stop
# крэшем не считается, счётчик init не растёт и ребута нет.
setprop ctl.stop zygote 2>/dev/null || true
setprop ctl.stop zygote_secondary 2>/dev/null || true
setprop ctl.stop surfaceflinger 2>/dev/null || true
_i=0
while [ "$_i" -lt 60 ]; do
    [ "$(getprop init.svc.zygote)" = stopped ] \
        && [ "$(getprop init.svc.zygote_secondary)" = stopped ] \
        && [ "$(getprop init.svc.surfaceflinger)" = stopped ] && break
    sleep 0.25
    _i=$((_i + 1))
done
echo "host UI stopped: zygote=$(getprop init.svc.zygote) zygote_secondary=$(getprop init.svc.zygote_secondary) surfaceflinger=$(getprop init.svc.surfaceflinger)"
# Добиваем только то, что init УЖЕ считает остановленным (иначе это крэш).
[ "$(getprop init.svc.surfaceflinger)" = stopped ] \
    && kill -9 $(pidof surfaceflinger) 2>/dev/null || true
[ "$(getprop init.svc.zygote)" = stopped ] \
    && kill -9 $(pidof zygote64) 2>/dev/null || true
[ "$(getprop init.svc.zygote_secondary)" = stopped ] \
    && kill -9 $(pidof zygote32) $(pidof app_process32) 2>/dev/null || true
kill -9 $(pidof bootanimation) 2>/dev/null || true

# bootanim: гость читает ГЛОБАЛЬНОЕ свойство service.bootanim.exit (0 = играть).
# Ставим его здесь, ДО pivot. Если init отреагирует и поднимет host bootanim —
# сразу гасим, иначе гость останется без анимации (host SF всё равно остановлен).
setprop service.bootanim.exit 0 2>/dev/null || true
sleep 1
setprop ctl.stop bootanim 2>/dev/null || true
kill -9 $(pidof bootanimation) 2>/dev/null || true
# app_process64 НЕ убиваем: это имя host-зиготы до переименования в zygote64;
# kill -9 живой critical-зиготы = крэш = userspace-reboot.
kill -9 $(pidof zygote_exec) 2>/dev/null || true
# system_server — не init-сервис: его смерть не считается крэшем critical-
# сервиса. Но если он ещё жив, пока жив host zygote, init может успеть
# перезапустить SS — добиваем.
[ "$(getprop init.svc.zygote)" = stopped ] \
    && kill -9 $(pidof system_server) 2>/dev/null || true
sleep 1

# --- Host UI suppressor (стартует СРАЗУ, до долгих ожиданий) -----------------
# Диагноз 14.12 (прогон 21:08): после гашения host UI init через несколько
# секунд сам поднимал host zygote + system_server. Новый SS вис на 60 с в
# DisplayManagerService (host SF погашен) -> Watchdog "*** GOODBYE!" ->
# vivo-init через 1.2 с убивал ВСЕ сервисы (sysrq wml + SIGKILL), включая
# только что запущенный гостевой zygote (status 137). Именно поэтому гость
# "включался на 3 секунды".
#
# Старый suppressor не спасал по двум причинам:
#   1) запускался на ~40 с позже гашения UI (после ожиданий keystore/netd);
#   2) выходил, когда 40_inner делал umount -l /postinstall (через ~10 с
#      после старта гостя), после чего host UI снова поднимался.
# Теперь: старт сразу; жизнь по маркеру session_alive (его снимает
# 50_return); host-процессы отличаем от гостевых по device /proc/PID/root.
SETSID=""
$BB setsid true 2>/dev/null && SETSID="$BB setsid"
SUPP="$STAGE/data/suppressor.sh"
cat > "$SUPP" <<'SUPPRESSOR'
#!/system/bin/sh
STAGE="/data/local/tmp/z9_stage"
ALIVE="$STAGE/data/session_alive"
LOG="$STAGE/data/suppressor.log"
HOSTDEV=$(stat -L -c %d / 2>/dev/null)
echo $$ > "$STAGE/data/suppressor.pid" 2>/dev/null
: > "$LOG" 2>/dev/null
log() { echo "$(date +%H:%M:%S) $*" >> "$LOG" 2>/dev/null; }

host_kill() {
    # kill -9 только для сервисов, которые init УЖЕ считает остановленными.
    # Иначе init расценивает смерть как крэш critical-сервиса; 4 крэша за
    # 240 с -> userspace-reboot, который убивает гостя (прогон 21:46-21:49).
    # Пары: сервис init -> имя процесса.
    _pairs="surfaceflinger:surfaceflinger zygote:zygote64 zygote_secondary:zygote32"
    for _pair in $_pairs; do
        _svc=${_pair%%:*}
        _pn=${_pair##*:}
        [ "$(getprop "init.svc.$_svc")" = stopped ] || continue
        for _p in $(pidof "$_pn" 2>/dev/null); do
            [ -d "/proc/$_p" ] || continue
            _d=$(stat -L -c %d "/proc/$_p/root" 2>/dev/null)
            [ "$_d" = "$HOSTDEV" ] || continue
            kill -9 "$_p" 2>/dev/null && log "kill $_pn $_p"
        done
    done
    # system_server — не init-сервис, его можно гасить, пока host zygote
    # остановлен (иначе init успеет поднять SS на живом zygote).
    if [ "$(getprop init.svc.zygote)" = stopped ]; then
        for _p in $(pidof system_server 2>/dev/null); do
            [ -d "/proc/$_p" ] || continue
            _d=$(stat -L -c %d "/proc/$_p/root" 2>/dev/null)
            [ "$_d" = "$HOSTDEV" ] || continue
            kill -9 "$_p" 2>/dev/null && log "kill system_server $_p"
        done
    fi
    # bootanim не critical — гасим безусловно (host — по root dev).
    for _p in $(pidof bootanimation 2>/dev/null); do
        _d=$(stat -L -c %d "/proc/$_p/root" 2>/dev/null)
        [ "$_d" = "$HOSTDEV" ] || continue
        kill -9 "$_p" 2>/dev/null && log "kill bootanimation $_p"
    done
}

guest_alive() {
    # Быстрая проверка: только процессы-маркеры гостя, stat их root.
    # Раньше здесь был обход /proc/[0-9]* (300+ stat'ов) — цикл занимал
    # 15-20 с, suppressor не успевал гасить перезапущенный host system_server,
    # тот успевал повиснуть без SF и через 60 с Watchdog выносил всё.
    for _n in keystore2 surfaceflinger system_server zygote64 zygote32 bootanimation; do
        for _p in $(pidof "$_n" 2>/dev/null); do
            _d=$(stat -L -c %d "/proc/$_p/root" 2>/dev/null) || continue
            [ -n "$_d" ] && [ "$_d" != "$HOSTDEV" ] && return 0
        done
    done
    return 1
}

stop_host_ui() {
    [ "$(getprop init.svc.zygote)" != stopped ] \
        && setprop ctl.stop zygote 2>/dev/null && log "ctl.stop zygote"
    [ "$(getprop init.svc.zygote_secondary)" != stopped ] \
        && setprop ctl.stop zygote_secondary 2>/dev/null
    [ "$(getprop init.svc.surfaceflinger)" != stopped ] \
        && setprop ctl.stop surfaceflinger 2>/dev/null && log "ctl.stop surfaceflinger"
    host_kill
    VD=$(pidof vivo_daemon 2>/dev/null | awk '{print $1}')
    if [ -n "$VD" ]; then
        echo "$VD" > "$STAGE/data/vivo_daemon_stopped.pid" 2>/dev/null
        kill -STOP "$VD" 2>/dev/null
    fi
}

# Ждём появления гостя (его root dev отличается от host). Пока гость не
# стартовал — держим host UI погашенным; максимум 240 с (иначе выходим).
i=0
while [ "$i" -lt 240 ]; do
    [ -f "$ALIVE" ] || exit 0
    stop_host_ui
    guest_alive && break
    sleep 1
    i=$((i + 1))
done
gone=0
while :; do
    [ -f "$ALIVE" ] || exit 0
    stop_host_ui
    if guest_alive; then
        gone=0
    else
        gone=$((gone + 1))
        [ "$gone" -ge 120 ] && { log "guest отсутствует 120 с — выход"; exit 0; }
    fi
    sleep 1
done
SUPPRESSOR
chmod 755 "$SUPP" 2>/dev/null || true
: > "$STAGE/data/session_alive"
rm -f "$STAGE/data/suppressor.pid"
$SETSID $BB sh "$SUPP" </dev/null >/dev/null 2>&1 &

# --- [3/3] Launch container ------------------------------------------------------
echo "=== [3/3] Launching container inner ==="
cp -f "$STAGE/40_inner.sh" "$STAGE/data/master_inner.sh"
chmod 755 "$STAGE/data/master_inner.sh"
cp -f "$ZYGOTE_EXEC" "$ROOTFS/data/zygote_exec"
chmod 755 "$ROOTFS/data/zygote_exec"

# ВАЖНО: НЕ ставить setsid перед unshare! Внутри контейнера процесс станет
# лидером сессии, а ZygoteInit.main делает Os.setpgid(0,0) и на лидере сессии
# получает EPERM -> RuntimeException ДО try/catch (не логируется) -> app_main
# возвращается, процесс выходит с кодом 0. Именно это случилось 02.12:
# "Untracked pid ... exited with status 0" сразу после ART init.
# Защита от обрыва ADB обеспечивается тем, что сам 30_takeover.sh запускается
# через setsid (см. команду запуска) — дети не лидеры сессии.
if [ -s "$PATCH_DIR/guest_sdk" ]; then
    (
        "$BB" unshare -m "$BB" sh "$STAGE/data/master_inner.sh"
        result=$?
        if [ ! -f "$STAGE/data/session_end" ]; then
            echo "Guest Zygote exited (status $result) pid=$(cat "$ROOTFS/data/zygote_launcher.pid" 2>/dev/null)"
            echo "guest zygote exited ($result)" > "$STAGE/data/session_reason"
            # [ДИАГНОСТИКА] logcat-читатели с -f/pipe после dumpAndBlock
            # перестают получать новые записи. Свежий `logcat -d` сразу после
            # смерти контейнера забирает хвост из ring buffer logd (включая
            # FATAL EXCEPTION zygote/system_server) до того, как его перезапишут.
            timeout 10 /system/bin/logcat -b all -d -v threadtime -t 30000 \
                > "$STAGE/data/logcat_exit.log" 2>&1 || true
            timeout 5 /system/bin/logcat -b crash -d -v threadtime \
                > "$STAGE/data/logcat_exit_crash.log" 2>&1 || true
            dmesg 2>/dev/null | tail -n 120 > "$STAGE/data/dmesg_guest_exit.log" 2>/dev/null || true
            sh "$STAGE/50_return.sh"
        fi
    ) </dev/null >"$STAGE/data/takeover.log" 2>&1 &
else
    $BB unshare -m $BB sh "$STAGE/data/master_inner.sh" </dev/null >"$STAGE/data/takeover.log" 2>&1 &
fi
TAKEOVER_PID=$!
echo "Takeover daemon PID: $TAKEOVER_PID"

# --- UI activator ----------------------------------------------------------------
# Ждём system_server гостя и доводим UI. BPF-карты uid заполняет keeper
# netfix_fill (запущен выше), маршруты — net_fix.sh.
$SETSID $BB sh -c "
BB=\"$BB\"
[ -n \"\$BB\" ] || BB=\$(which busybox 2>/dev/null || echo /data/adb/ksu/bin/busybox)
while true; do
    sleep 2
    PID=\$(pidof system_server | awk '{print \$1}')
    if [ -n \"\$PID\" ]; then
        if $BB nsenter -t \$PID -m /system/bin/dumpsys window 2>/dev/null | grep -q 'mStatusBar'; then
            echo '[UI Activator] WindowManager ready'
            setprop service.bootanim.exit 1
            kill -9 \$(pidof bootanimation) 2>/dev/null
            sleep 1
            $BB nsenter -t \$PID -m /system/bin/svc power stayon true
            $BB nsenter -t \$PID -m /system/bin/settings put secure navigation_mode 2 2>/dev/null
            $BB nsenter -t \$PID -m /system/bin/cmd overlay enable-exclusive \
                --category com.android.internal.systemui.navbar.gestural 2>/dev/null
            $BB nsenter -t \$PID -m /system/bin/input keyevent 224
            $BB nsenter -t \$PID -m /system/bin/input keyevent 82
            $BB nsenter -t \$PID -m /system/bin/am unlock-user 0
            $BB nsenter -t \$PID -m /system/bin/am start -a android.intent.action.MAIN \
                -c android.intent.category.HOME
            echo '[UI Activator] Home activated'
            $BB nsenter -t \$PID -m /system/bin/sh /data/local/tmp/fix_app_dirs.sh 2>/dev/null
            DEF_IF=\$(ip route | grep -o 'dev [^ ]*' | head -n 1 | awk '{print \$2}')
            [ -n \"\$DEF_IF\" ] && ip route add default dev \"\$DEF_IF\" 2>/dev/null
            # Раскладку /storage держит storage_loop.sh (40_inner.sh); здесь
            # только пополняем mAttachedVolumes через onScanVolume.
            # Сам том виден благодаря патчу StorageManager (синтетический
            # external_primary -> /storage/emulated/0).
            for si in 1 2 3; do
                $BB nsenter -t \$PID -m /system/bin/content call \
                    --uri content://media --method scan_volume --arg external_primary 2>&1
                sleep 1
            done
            # storage_diag.sh пишет в гостевой /data (userdata.img).
            $BB nsenter -t \$PID -m /system/bin/sh -c '
                /system/bin/sh /data/local/tmp/storage_diag.sh > /data/storage_diag.log 2>&1
            '
            break
        fi
    fi
done
" </dev/null >/data/local/tmp/ui_activator.log 2>&1 &

echo "=== TAKEOVER LAUNCHED ==="
echo "Логи: $STAGE/data/takeover.log, $STAGE/data/zygote_stderr.log, $STAGE/data/sf_stderr.log"
echo "Сбор логов: sh $STAGE/60_logs.sh; выход: sh $STAGE/50_return.sh (или reboot)"
