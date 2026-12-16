#!/system/bin/sh
# =====================================================================
# 40_inner.sh  —  выполняется ВНУТРИ unshare -m (после pivot_root = "/")
# Устройство: iQOO Z9 Turbo.
#
# НАЙДЕННОЕ НА УСТРОЙСТВЕ (не менять!):
#  - pivot_root работает БЕЗ bind rootfs на себя и БЕЗ make-rprivate
#    (обе операции дают EINVAL на этом ядре) — их НЕТ в этом скрипте.
#  - SELinux-denial на /dev/binder лечится в 30_takeover.sh (policy/permissive).
#
# БЕЗОПАСНОСТЬ: все guest-записи идут в guest /data = loop-ext4 userdata.img
# (см. 20_prepare.sh); host /data не затрагивается.
# =====================================================================
BB=$(which busybox 2>/dev/null)
[ -x "$BB" ] || BB=/system/xbin/busybox   # подготовлен 20_prepare.sh (tmpfs)
[ -x "$BB" ] || BB=/system/bin/busybox

echo "[Pivoted Root] Preparing pivot..."
cd /data/local/tmp/z9_stage/rootfs || { echo "FATAL: rootfs недоступен"; exit 1; }
# ВАЖНО: ни make-rprivate, ни bind . . — на этом устройстве EINVAL.
if ! $BB pivot_root . postinstall; then
    echo "[Pivoted Root] FATAL: pivot_root failed! Aborting."
    exit 1
fi

# 50_return должен убивать ЛЮБОЙ процесс контейнера. Раньше признаком был
# /postinstall, но ниже он лениво размонтируется, и утёкший гостевой
# surfaceflinger (20:38) остался жив, удерживая composer3 -> host SF падал
# с "Can't create AidlComposerClient". Теперь возврат определяет гостя по
# device /proc/<pid>/root; этот файл оставляем для диагностики.
readlink /proc/self/ns/mnt > /data/guest_mntns 2>/dev/null || true

$BB mount -t proc proc /proc 2>/dev/null || true
export PATH=/system/bin:/system/xbin
# После pivot старый $BB (/data/adb/...) не существует — перевычисляем.
BB=$(which busybox 2>/dev/null || true)
[ -x "$BB" ] || BB=/system/xbin/busybox
if [ -s /data/origing-si/guest_sdk ]; then BB=/data/origing-si/busybox; fi

# Без смонтированного /proc симлинки applet'ов (/system/xbin/mkdir и т.п.)
# не находят /proc/self/exe и валятся "unable to stat ... or mkdir".
# Тогда повторяем mount и, если не вышло, падаем с понятной ошибкой.
if [ ! -e /proc/self/exe ]; then
    $BB umount -l /proc 2>/dev/null || true
    $BB mount -t proc proc /proc 2>/dev/null || true
    [ -e /proc/self/exe ] || { echo "[Pivoted Root] FATAL: /proc не смонтирован"; exit 1; }
fi

if [ -s /data/origing-si/guest_sdk ]; then
    # Гостевой launcher (SDK 37) должен создать СВОИ zygote-сокеты. Держим
    # их в приватном tmpfs, иначе bind уходит в унаследованный host /dev.
    $BB mount --make-rprivate /dev || exit 1
    $BB mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs /dev/socket || exit 1
    $BB awk '
        $5 == "/dev/socket" { private_tmpfs = ($7 == "-" && $8 == "tmpfs") }
        END { exit !private_tmpfs }
    ' /proc/self/mountinfo || { echo "FATAL: tmpfs гостевых сокетов не подтверждён"; exit 1; }

    # Как в проверенном профиле skb8/OriginGSI: гость читает приватный
    # снимок property-area из 20_prepare.sh, а запись идёт через host
    # property_service (иначе Android 17 system_server падает на setprop).
    for s in logdw logd logdr property_service netd mdns lmkd; do
        [ -S "/postinstall/dev/socket/$s" ] || continue
        : > "/dev/socket/$s"
        $BB mount --bind "/postinstall/dev/socket/$s" "/dev/socket/$s" || exit 1
    done

    $BB mount --make-rprivate /postinstall || exit 1
    $BB umount -l /postinstall || exit 1
fi

echo "[Pivoted Root] /data_mirror для гостевого зигота-изолирования..."
# [БЕЗОПАСНО] всё внутри guest /data (staged)
$BB mount --bind /data/user/0 /data/data 2>/dev/null || true
$BB mount -t tmpfs tmpfs /data_mirror 2>/dev/null || true
mkdir -p /data_mirror/data_de/null/0 /data_mirror/data_ce/null/0 \
         /data_mirror/cur_profiles /data_mirror/ref_profiles
chmod -R 777 /data_mirror
$BB mount --bind /data/user_de/0 /data_mirror/data_de/null/0 2>/dev/null || true
$BB mount --bind /data/user/0 /data_mirror/data_ce/null/0 2>/dev/null || true
mkdir -p /data/misc/profiles/cur /data/misc/profiles/ref
$BB mount --bind /data/misc/profiles/cur /data_mirror/cur_profiles 2>/dev/null || true
$BB mount --bind /data/misc/profiles/ref /data_mirror/ref_profiles 2>/dev/null || true

echo "[Pivoted Root] Эмулированное хранилище (только guest /data/media)..."
mkdir -p /data/media/0/Android /data/media/0/Pictures/Screenshots \
         /data/media/0/Download /data/media/0/DCIM /data/media/0/Documents
chown -R 1023:1023 /data/media 2>/dev/null || true
chmod -R 777 /data/media 2>/dev/null || true
$BB mount -t tmpfs tmpfs /storage 2>/dev/null || true
# Стандартная раскладка Android: /storage/emulated/0 и /storage/self/primary.
# Без /storage/emulated/0 MediaProvider не может создать файл скриншота,
# а без /storage/self/primary не работает путь /sdcard.
mkdir -p /storage/emulated/0 /storage/self
ln -sfn /storage/emulated/0 /storage/self/primary 2>/dev/null || true
$BB mount --bind /data/media/0 /storage/emulated/0 2>/dev/null || true
mkdir -p /mnt/user/0
$BB mount -t tmpfs tmpfs /mnt/user/0 2>/dev/null || true
mkdir -p /mnt/user/0/emulated
$BB mount --bind /data/media/0 /mnt/user/0/emulated 2>/dev/null || true
echo "  storage checks: emulated0=$(grep -q ' /storage/emulated/0 ' /proc/self/mountinfo && echo bind-ok || echo MISSING)" \
     "self=$(readlink /storage/self/primary 2>/dev/null)" \
     "user0=$(grep -q ' /mnt/user/0/emulated ' /proc/self/mountinfo && echo bind-ok || echo MISSING)"

cat > /data/local/tmp/storage_diag.sh <<'STORAGEDIAG'
#!/system/bin/sh
echo "=== storage diag $(date) ==="
echo "-- sm list-volumes --"
sm list-volumes all 2>&1
echo "-- mountinfo --"
grep -E ' /storage| /mnt/user| /data/media' /proc/self/mountinfo 2>&1
echo "-- paths --"
ls -la /storage /storage/emulated /storage/emulated/0 /storage/self/primary 2>&1 | head -n 40
echo "-- props --"
echo "init.svc.vold=$(getprop init.svc.vold)"
echo "service check vold: $(service check vold 2>&1)"
echo "-- media provider scan_volume --"
content call --uri content://media --method scan_volume --arg external_primary 2>&1
STORAGEDIAG
chmod 755 /data/local/tmp/storage_diag.sh 2>/dev/null || true

# ---------------------------------------------------------------------------
# Блокировка гостевого suspend.
# Контейнер делит ядро с host: когда экран гаснет, гостевой system_suspend
# пишет "mem" в /sys/power/state, вся система уходит в s2idle, и через
# ~8-10 минут PMIC watchdog сбрасывает устройство
# (vivoboot.bootreason=.../PMIC_WATCHDOG_S2). Legacy wakelock z9_gsi_session
# этот путь не блокирует. Подменяем /sys/power/state внутри mount-namespace
# контейнера на обычный файл: запись "mem" никуда не идёт, host не затронут.
NOSTATE=/data/local/tmp/nostate
echo mem > "$NOSTATE" 2>/dev/null || true
if $BB mount --bind "$NOSTATE" /sys/power/state 2>/dev/null; then
    echo "[Pivoted Root] suspend: заблокирован (guest /sys/power/state -> dummy)"
else
    echo "[Pivoted Root] WARN: suspend block failed"
fi

# ---------------------------------------------------------------------------
# Хранилище: держим /storage/emulated/0 живым.
# Гостевой init/vold иногда перевешивает /data/media/0 на /storage/emulated
# (без /0), из-за чего MediaProvider не может создать файл скриншота.
# Раз в 2 секунды проверяем и восстанавливаем стандартную раскладку.
# 2026-12-10: после unshare собственный namespace у system_server/zygote,
# поэтому правка только в контейнерном ns до MediaProvider не доходит.
# storage_fix.sh выполняется в каждом нужном ns через nsenter.
cat > /data/local/tmp/storage_fix.sh <<'STORAGEFIX'
#!/system/bin/sh
if ! grep -q ' /storage/emulated/0 ' /proc/self/mountinfo 2>/dev/null; then
    umount -l /storage/emulated 2>/dev/null
    umount -l /storage/emulated/0 2>/dev/null
    rm -f /storage/emulated/0 2>/dev/null
    mkdir -p /storage/emulated/0 /storage/self 2>/dev/null
    ln -sfn /storage/emulated/0 /storage/self/primary 2>/dev/null
    mount --bind /data/media/0 /storage/emulated/0 2>/dev/null
    echo "$(date) storage fix ns=$(readlink /proc/self/ns/mnt) ok=$(grep -c ' /storage/emulated/0 ' /proc/self/mountinfo 2>/dev/null)" >> /data/storage_loop.log
fi
if ! grep -q ' /mnt/user/0/emulated ' /proc/self/mountinfo 2>/dev/null; then
    mkdir -p /mnt/user/0/emulated 2>/dev/null
    mount --bind /data/media/0 /mnt/user/0/emulated 2>/dev/null
fi
STORAGEFIX
cat > /data/local/tmp/storage_loop.sh <<'STORAGELOOP'
#!/system/bin/sh
BB=$(which busybox 2>/dev/null || echo /data/adb/ksu/bin/busybox)
[ -x "$BB" ] || BB=/system/bin/busybox
/system/bin/sh /data/local/tmp/storage_fix.sh
while true; do
    /system/bin/sh /data/local/tmp/storage_fix.sh
    for _p in $(pidof system_server 2>/dev/null; pidof zygote64 2>/dev/null; \
                pidof com.android.providers.media.module 2>/dev/null); do
        [ -n "$_p" ] && $BB nsenter -t "$_p" -m -- /system/bin/sh /data/local/tmp/storage_fix.sh 2>/dev/null
    done
    sleep 2
done
STORAGELOOP
chmod 755 /data/local/tmp/storage_loop.sh /data/local/tmp/storage_fix.sh 2>/dev/null || true
if [ -x /system/bin/setsid ]; then
    setsid /system/bin/sh /data/local/tmp/storage_loop.sh < /dev/null > /dev/null 2>&1 &
else
    /system/bin/sh /data/local/tmp/storage_loop.sh < /dev/null > /dev/null 2>&1 &
fi
echo "[Pivoted Root] storage keeper запущен"

echo "[Pivoted Root] Binder-ноды (если host отдаёт только binderfs)..."
# [БЕЗОПАСНО] создание symlink в /dev ВНУТРИ контейнерного namespace;
# propagation на этом устройстве private (make-rprivate = EINVAL => уже private)
if [ ! -e /dev/binder ] && [ -e /dev/binderfs/binder ]; then
    ln -s binderfs/binder /dev/binder 2>/dev/null || true
fi
if [ ! -e /dev/hwbinder ] && [ -e /dev/binderfs/hwbinder ]; then
    ln -s binderfs/hwbinder /dev/hwbinder 2>/dev/null || true
fi
if [ ! -e /dev/vndbinder ] && [ -e /dev/binderfs/vndbinder ]; then
    ln -s binderfs/vndbinder /dev/vndbinder 2>/dev/null || true
fi
ls -l /dev/binder /dev/hwbinder /dev/vndbinder 2>/dev/null

echo "[Pivoted Root] GPU-ноды для RenderEngine:"
ls -l /dev/kgsl-3d0 /dev/dri/renderD128 /dev/dri/card0 2>/dev/null || true

# ---------------------------------------------------------------------------
# aconfig runtime storage
# В обычной загрузке init монтирует /metadata и запускает
# `aconfigd-system platform-init` (post-fs) + `mainline-init`. Без этого
# libaconfig_storage_read_api не находит /metadata/aconfig: любой
# flag-gated код (в т.ч. permission android.permission.RANGING из
# framework-res.apk) читает default=false. AppOpService затем падает с
# "Missing permission definition ... RANGING".
# /metadata есть в GSI-образе (пустой каталог), монтируем поверх tmpfs:
# ничего хостового не трогаем, изменения живут только в этом mnt-ns.
echo "[Pivoted Root] aconfig: инициализация /metadata/aconfig..."
$BB mount -t tmpfs tmpfs /metadata 2>/dev/null || true
mkdir -p /metadata/aconfig/flags /metadata/aconfig/maps /metadata/aconfig/boot
chmod 0775 /metadata/aconfig /metadata/aconfig/maps /metadata/aconfig/boot 2>/dev/null || true
chmod 0770 /metadata/aconfig/flags 2>/dev/null || true
if [ -x /system/bin/aconfigd-system ]; then
    /system/bin/aconfigd-system platform-init > /data/aconfigd.log 2>&1
    echo "  platform-init rc=$?"
    /system/bin/aconfigd-system mainline-init >> /data/aconfigd.log 2>&1
    echo "  mainline-init rc=$?"
else
    echo "  !!! /system/bin/aconfigd-system отсутствует"
fi
ls -l /metadata/aconfig/flags/system.val /metadata/aconfig/maps/system.package.map \
      /metadata/aconfig/boot/system.val >> /data/aconfigd.log 2>&1
# system_server ходит как uid/gid system; файлы aconfigd создаёт 0644
# root:root, этого достаточно (world-readable). Каталог flags — 0770
# root:system, как в init.rc.
if [ -f /metadata/aconfig/maps/system.package.map ]; then
    if $BB grep -aq "android.permission.flags" /metadata/aconfig/maps/system.package.map; then
        echo "  aconfig: пакет android.permission.flags найден"
    else
        echo "  !!! aconfig: android.permission.flags НЕ найден в package.map"
    fi
else
    echo "  !!! aconfig: system.package.map не создан"
fi

echo "[Pivoted Root] Проверка ключевых путей перед стартом сервисов..."
for f in /system/bin/surfaceflinger /system/bin/app_process64 \
         /apex/com.android.art/lib64/libsigchain.so \
         /apex/com.android.art/lib64/libnativeloader.so \
         /system/framework/services.jar /system/framework/framework-res.apk; do
    if [ -e "$f" ]; then
        echo "  OK: $f"
    else
        echo "  MISSING: $f"
    fi
done

echo "[Pivoted Root] Starting guest keystore2 (own /data/misc/keystore)..."
mkdir -p /data/misc/keystore 2>/dev/null
chown 1017:1017 /data/misc/keystore 2>/dev/null || true
chmod 0700 /data/misc/keystore 2>/dev/null || true
# init на обычной системе даёт keystore2 rlimit memlock=unlimited (keystore2.rc);
# дефолтные 64 КиБ мало для ключевых операций.
ulimit -l unlimited 2>/dev/null || true
# Иначе keystore2 в фоновом потоке ждёт apexd.status (может упасть в panic).
setprop keystore.module_hash.sent true 2>/dev/null || true
# 30_takeover.sh гасит host keystore2, но если сервис всё ещё зарегистрирован
# в servicemanager, гостевой экземпляр не сможет занять имена
# android.security.* и разблокировка сломается. Гостевой ещё не запущен,
# поэтому pidof keystore2 здесь — гарантированно host-процесс.
i=0
while service check android.security.maintenance >/dev/null 2>&1 && [ "$i" -lt 20 ]; do
    HP=$(pidof keystore2 2>/dev/null)
    [ -n "$HP" ] && kill -9 $HP 2>/dev/null || true
    i=$((i + 1))
    sleep 0.5
done
if service check android.security.maintenance >/dev/null 2>&1; then
    echo "[Pivoted Root] !!! host keystore2 всё ещё в servicemanager — гостевой сервис не зарегистрируется"
else
    echo "[Pivoted Root] имена android.security.* свободны"
fi
# Host keystore2 остановлен в 30_takeover.sh, поэтому имена android.security.*
# в servicemanager свободны. Гость создаёт свой SP и super keys в своей базе —
# без пароля host и без ключей конкретного аппарата.
# init на обычной системе запускает keystore2 от uid keystore (1017) в домене
# u:r:keystore:s0; KeyMint HAL может проверять uid (а некоторые реализации —
# и SELinux-контекст) вызывающего. Поэтому сначала пробуем самый близкий к
# штатному вариант: runcon keystore + drop_uid до 1017. Если runcon почему-то
# не сработал — drop_uid без смены домена, затем запуск от root (SELinux
# permissive; база всё равно только в гостевом /data).
: > /data/keystore2.log
start_guest_ks() {  # $1 — необязательный префикс (runcon ...)
    $1 /data/local/tmp/drop_uid 1017 1017 /system/bin/keystore2 /data/misc/keystore \
        >> /data/keystore2.log 2>&1 &
    sleep 2
    pidof keystore2 >/dev/null 2>&1
}
KS_STARTED=0
if [ -x /data/local/tmp/drop_uid ]; then
    if command -v runcon >/dev/null 2>&1; then
        echo "[Pivoted Root] keystore2: runcon u:r:keystore:s0 + uid 1017"
        start_guest_ks "runcon u:r:keystore:s0" && KS_STARTED=1
    fi
    if [ "$KS_STARTED" = 0 ]; then
        echo "[Pivoted Root] keystore2: uid 1017 (без runcon)"
        start_guest_ks "" && KS_STARTED=1
    fi
fi
if [ "$KS_STARTED" = 0 ]; then
    echo "[Pivoted Root] keystore2: запуск от root"
    /system/bin/keystore2 /data/misc/keystore >> /data/keystore2.log 2>&1 &
    sleep 2
fi
i=0
while [ "$i" -lt 20 ]; do
    service check android.security.maintenance >/dev/null 2>&1 && break
    i=$((i + 1))
    sleep 0.25
done
if pidof keystore2 >/dev/null 2>&1; then
    echo "[Pivoted Root] keystore2: ALIVE (pid=$(pidof keystore2))"
else
    echo "[Pivoted Root] !!! keystore2 DIED. keystore2.log:"
    tail -n 25 /data/keystore2.log 2>/dev/null
fi
if ! service check android.security.maintenance >/dev/null 2>&1; then
    echo "[Pivoted Root] !!! keystore2 не зарегистрировал android.security.maintenance"
fi

echo "[Pivoted Root] Starting LineageOS SurfaceFlinger..."
# Перед стартом гостевого SF убеждаемся, что host surfaceflinger ОКОНЧАТЕЛЬНО
# исчез. Иначе init (critical-сервис) успевает перезапустить host SF: он
# захватывает composer3 и регистрирует SurfaceFlingerAIDL, 40_inner видит
# "зарегистрирован", а через секунду host SF гасится — гость остаётся без SF
# и system_server 60 с ждёт SurfaceFlingerAIDL (прогон 21:47:06).
GD=$(stat -L -c %d / 2>/dev/null)
_i=0
while [ "$_i" -lt 40 ]; do
    _hostsf=""
    for _p in $(pidof surfaceflinger 2>/dev/null); do
        _d=$(stat -L -c %d "/proc/$_p/root" 2>/dev/null)
        [ -n "$_d" ] && [ "$_d" != "$GD" ] && _hostsf="$_hostsf $_p"
    done
    [ -z "$_hostsf" ] && break
    echo "[Pivoted Root] ждём исчезновения host SF:$_hostsf"
    sleep 0.5
    _i=$((_i + 1))
done
if [ -n "$_hostsf" ]; then
    echo "[Pivoted Root] !!! host SF не исчез ($_hostsf) — гость может не получить composer3"
    for _p in $_hostsf; do kill -9 "$_p" 2>/dev/null; done
    sleep 1
fi
# debug.renderengine.backend задан в 30_takeover.sh до старта. Skia-бэкенд
# падает на этом устройстве в SkiaGLRenderEngine::create — лог_stderr ведём
# в файл, чтобы 60_logs.sh мог показать причину abort-а.
/system/bin/surfaceflinger > /data/sf_stderr.log 2>&1 &
SF_PID=$!
echo "[Pivoted Root] SurfaceFlinger PID: $SF_PID"
sleep 3
if pidof surfaceflinger >/dev/null 2>&1; then
    echo "[Pivoted Root] SurfaceFlinger: ALIVE"
else
    echo "[Pivoted Root] !!! SurfaceFlinger DIED. Последние строки sf_stderr.log:"
    tail -n 25 /data/sf_stderr.log 2>/dev/null
fi

# Ждём регистрацию SurfaceFlingerAIDL в servicemanager ДО старта zygote.
# Иначе system_server в SystemServer.startBootstrapServices ->
# DisplayManagerService.<init> -> SurfaceControl.nativeGetCompositionDataspaces
# блокируется навсегда (SF ещё не поднялся), и через 60 с гостевой Watchdog
# убивает system_server: "WATCHDOG KILLING SYSTEM PROCESS ... GOODBYE".
# Подтверждение: lc.txt 12-10 18:51:06-18:52:29 — SF умирает, SS 60 с ждёт
# SurfaceFlingerAIDL, затем Watchdog.
if pidof surfaceflinger >/dev/null 2>&1; then
    i=0
    while [ "$i" -lt 60 ]; do
        service check SurfaceFlingerAIDL >/dev/null 2>&1 && break
        # SF мог умереть, пока мы ждали — дальше запускать SS бессмысленно.
        pidof surfaceflinger >/dev/null 2>&1 || break
        i=$((i + 1))
        sleep 0.5
    done
    if service check SurfaceFlingerAIDL >/dev/null 2>&1; then
        echo "[Pivoted Root] SurfaceFlingerAIDL зарегистрирован (${i} тиков ожидания)"
        # Регистрация могла остаться от host SF — проверяем, что владелец
        # сервиса наш (root dev == гость).
        _ours=0
        for _p in $(pidof surfaceflinger 2>/dev/null); do
            _d=$(stat -L -c %d "/proc/$_p/root" 2>/dev/null)
            [ "$_d" = "$GD" ] && _ours=1
        done
        [ "$_ours" = 1 ] || echo "[Pivoted Root] !!! SurfaceFlingerAIDL есть, но гостевого SF нет — регистрация чужая"
    else
        echo "[Pivoted Root] !!! SurfaceFlingerAIDL не появился: SF pid=$(pidof surfaceflinger 2>/dev/null)"
        tail -n 25 /data/sf_stderr.log 2>/dev/null
    fi
fi

echo "[Pivoted Root] Starting BootAnimation..."
# service.bootanim.exit выставлен в 0 в 30_takeover.sh (глобальное свойство;
# здесь его НЕ трогаем, иначе init хоста снова стартует свою анимацию).
/system/bin/bootanimation > /data/anim.log 2>&1 &
sleep 2

# Диагностика анимации: видно ли её вообще и в каком состоянии панель.
echo "[Pivoted Root] bootanim: pid=$(pidof bootanimation 2>/dev/null)"
echo "  nobootanimation=$(getprop debug.sf.nobootanimation) quiescent=$(getprop ro.boot.quiescent)"
echo "  service.bootanim.exit=$(getprop service.bootanim.exit)"
for b in /sys/class/backlight/*; do
    [ -d "$b" ] || continue
    echo "  panel $b: bl_power=$(cat "$b/bl_power" 2>/dev/null) brightness=$(cat "$b/brightness" 2>/dev/null) max=$(cat "$b/max_brightness" 2>/dev/null)"
done
echo "--- anim.log ---"
tail -n 20 /data/anim.log 2>/dev/null
echo "--- end anim.log ---"

echo "[Pivoted Root] Starting guest wificond..."
/system/bin/wificond > /data/wificond.log 2>&1 &
sleep 1

echo "[Pivoted Root] App storage sweeper..."
if [ -x /system/bin/setsid ]; then
    setsid /system/bin/sh /data/local/tmp/app_storage_loop.sh < /dev/null > /dev/null 2>&1 &
else
    /system/bin/sh /data/local/tmp/app_storage_loop.sh < /dev/null > /dev/null 2>&1 &
fi

echo "[Pivoted Root] Cleaning stale zygote sockets..."
# [БЕЗОПАСНО] host zygote уже остановлен (30_takeover.sh), socket-файлы stale;
# init host пересоздаст их при перезапуске сервиса.
rm -f /dev/socket/zygote /dev/socket/usap_pool_primary 2>/dev/null || true

echo "[Pivoted Root] Launching guest Zygote & SystemServer via zygote_exec..."
# Гостевой logcat в гостевой /data: host logd принимает записи гостя через
# bind /dev/socket/logdw, но в host-лог они попадают с host-pid, а на 20:54
# вообще не попали. Свой файл нужен, чтобы увидеть причину смерти SS.
# stderr в файл: если logd/logdr не проброшен, logcat молча падал и
# /data/logcat_guest.log оставался пустым (не видно причину).
/system/bin/logcat -b all -v threadtime -r 4096 -n 4 -f /data/logcat_guest.log \
    </dev/null >/data/logcat_guest.err 2>&1 &
# На хосте shell/su/vivo-сервисы держат открытыми /dev/symphony-* и прочие
# fd. Zygote отказывается форкать system_server с посторонними fd
# ("JNI FatalError: Not allowlisted (10): /dev/symphony-app-cmd"), поэтому
# перед exec закрываем всё, что унаследовали сверх stdin/stdout/stderr.
# Закрытие делаем в busybox ash: mksh падает на `exec N>&-` для незанятого fd.
if [ -s /data/origing-si/guest_sdk ]; then
    exec "$BB" ash -c 'echo $$ > /data/zygote_launcher.pid
i=3; while [ "$i" -le 255 ]; do eval "exec $i>&-"; i=$((i+1)); done
exec /system/bin/sh /data/origing-si/guest_classpath.sh "$(cat /data/origing-si/guest_sdk)" /data/zygote_exec'
fi
exec "$BB" ash -c 'echo $$ > /data/zygote_launcher.pid
i=3; while [ "$i" -le 255 ]; do eval "exec $i>&-"; i=$((i+1)); done
exec /data/zygote_exec'
