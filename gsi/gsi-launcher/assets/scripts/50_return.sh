#!/system/bin/sh
# =====================================================================
# 50_return.sh  —  остановка контейнера и восстановление host UI
# Устройство: iQOO Z9 Turbo (OriginOS 16)
#
# БЕЗОПАСНОСТЬ ДАННЫХ:
#  [БЕЗОПАСНО] никакие /data-данные host не затрагиваются.
#  [БЕЗОПАСНО] host vold / apexd / audioserver НЕ трогаются (имена
#              совпадают с гостевыми — kill по имени запрещён для них).
#  Самый чистый возврат — перезагрузка; скрипт делает "мягкую" попытку.
#
# ВАЖНО: ctl.start работает только в permissive (init проверяет SELinux).
# Поэтому сначала стартуем сервисы, и только потом возвращаем Enforcing.
#
# Запуск: su -c 'sh /data/local/tmp/z9_stage/50_return.sh'
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
ROOTFS="$STAGE/rootfs"
USERDATA_NAME=$(cat "$STAGE/data/session_userdata" 2>/dev/null | tr -d ' \r\n')
case "$USERDATA_NAME" in userdata-lineage|userdata-evox) ;; *) USERDATA_NAME=userdata-lineage ;; esac
USERDATA="$STAGE/$USERDATA_NAME.img"
BB=$(which busybox 2>/dev/null || echo "/data/adb/ksu/bin/busybox")
[ -x "$BB" ] || BB=$(find /data/adb /system -name busybox -type f 2>/dev/null | head -n 1)
RP=$(which resetprop 2>/dev/null)
[ -x "$RP" ] || for c in /data/adb/ksu/bin/resetprop /data/adb/magisk/resetprop; do
    [ -x "$c" ] && RP="$c" && break
done
export BB STAGE ROOTFS

# APK: фиксируем время возврата host (длительность сессии).
date +%s > "$STAGE/data/session_end" 2>/dev/null || true
# Сначала снимаем маркер живой сессии: suppressor.sh увидит это и выйдет сам,
# перестав гасить host zygote/SF во время возврата.
rm -f "$STAGE/data/session_alive" 2>/dev/null

# --- Надёжное определение гостевых процессов -------------------------------
# НЕЛЬЗЯ определять гостя по подстроке "z9_stage" в /proc/<pid>/mountinfo:
# 20_prepare.sh монтирует rootfs и payload-loop'ы в HOST-namespace, поэтому
# эта строка есть у КАЖДОГО host-процесса. В 1.7.3 такой фильтр вернул 965
# процессов, kill -9 убил host vold, init сработал reboot_on_failure
# (reason=vold-failed) и устройство перезагрузилось.
#
# ГЛАВНЫЙ признак теперь — device корня процесса: /proc/<pid>/root указывает
# на корень своего mount-ns, и у гостя он смонтирован с loop-образа, а не с
# host /. Это переживает любые pivot_root/unshare и не зависит от /postinstall
# (40_inner.sh делает `umount -l /postinstall`, из-за чего старый фильтр
# пропускал утёкшие гостевые surfaceflinger/keystore2/wificond: 14.12 после
# сессии 20:23 они остались живы, гостевой SF держал composer3, и host SF
# падал с "Can't create AidlComposerClient").
HOST_ROOT_DEV=$(stat -L -c %d / 2>/dev/null)

is_guest_pid() {
    _p=$1
    case "$_p" in ''|*[!0-9]*) return 1 ;; esac
    [ "$_p" -gt 1 ] || return 1
    [ "$_p" = "$$" ] && return 1
    _rd=$(stat -L -c %d "/proc/$_p/root" 2>/dev/null) || return 1
    [ "$_rd" = "$HOST_ROOT_DEV" ] && return 1
    return 0
}

# Весь вывод — в отдельный persistent-лог: после сброса видно, на каком шаге
# мягкий возврат остановился. Раньше лог уходил только в volpanic.log.
RLOG="$STAGE/data/return.log"
mkdir -p "$STAGE/data" 2>/dev/null || true
echo "=== RETURN TO ORIGINOS $(date) ===" >>"$RLOG"
exec >>"$RLOG" 2>&1
log() { echo "[$(date +%H:%M:%S)] $*"; }

# Держим панель включённой, пока host SF не поднимется: иначе после убийства
# гостевого SF экран гаснет, и PMIC/gh-watchdog может сбросить устройство
# раньше, чем 50_return успеет вернуть host UI.
panel_on() {
    for bl in /sys/class/backlight/*; do
        [ -e "$bl/bl_power" ] || continue
        echo 0 > "$bl/bl_power" 2>/dev/null || true
        [ "$(cat "$bl/brightness" 2>/dev/null)" = "0" ] \
            && echo "${PANEL_BRIGHT:-4000}" > "$bl/brightness" 2>/dev/null || true
    done
}

log "=== RETURN TO ORIGINOS ==="

# restore_prop_orig KEY SUFFIX — вернуть property из $STAGE/data/orig_<SUFFIX>.
# __UNSET__ и gles означают «удалить»: debug.renderengine.backend=gles валит
# host SurfaceFlinger (SkiaGLRenderEngine::create SIGABRT), поэтому он не
# должен пережить сессию ни при каких обстоятельствах.
restore_prop_orig() {
    _key=$1
    _file="$STAGE/data/orig_$2"
    [ -f "$_file" ] || return 0
    _val=$(cat "$_file" 2>/dev/null | tr -d '\r\n')
    case "$_val" in
        __UNSET__|''|gles|GLES|Gles)
            if [ -n "$RP" ] && [ -x "$RP" ]; then
                "$RP" --delete "$_key" 2>/dev/null || true
            else
                setprop "$_key" "" 2>/dev/null || true
            fi
            echo "prop $_key удалён (был '${_val:-empty}')" ;;
        *)
            setprop "$_key" "$_val" 2>/dev/null || true
            echo "prop $_key восстановлен: $_val" ;;
    esac
    rm -f "$_file" 2>/dev/null || true
}

# 0. Снимаем авто-возврат и его keepalive.
#    ВАЖНО: busybox sh часто "exec"-ит последнюю команду в `sh -c "...; sh
#    50_return.sh"`, поэтому auto_return.pid может указывать на НАС САМИХ
#    ($$). Раньше kill -9 себя же убивал скрипт сразу после заголовка —
#    именно поэтому auto_return.log содержал только "=== RETURN ===".
rm -f "$STAGE/data/keepalive"
if [ -f "$STAGE/data/auto_return.pid" ]; then
    APID=$(cat "$STAGE/data/auto_return.pid" 2>/dev/null)
    if [ -n "$APID" ] && [ "$APID" != "$$" ]; then
        pkill -9 -P "$APID" 2>/dev/null || true
        kill -9 "$APID" 2>/dev/null || true
    fi
    rm -f "$STAGE/data/auto_return.pid"
fi
if [ -f "$STAGE/data/volpanic.pid" ]; then
    VPID=$(cat "$STAGE/data/volpanic.pid" 2>/dev/null)
    [ -n "$VPID" ] && kill -9 "$VPID" 2>/dev/null || true
    rm -f "$STAGE/data/volpanic.pid"
fi
pkill -9 -f "volpanic_run.sh" 2>/dev/null || true

# Health-watchdog APK: снимаем, чтобы не сработал во время/после возврата.
if [ -f "$STAGE/data/watchdog.pid" ]; then
    WPID=$(cat "$STAGE/data/watchdog.pid" 2>/dev/null)
    [ -n "$WPID" ] && kill -9 "$WPID" 2>/dev/null || true
    rm -f "$STAGE/data/watchdog.pid"
fi
pkill -9 -f "[h]ealth_watchdog_run.sh" 2>/dev/null || true

# USB-ADB keeper больше не нужен: host system_server сейчас поднимется и
# сам применит persist.sys.usb.config. Если оставить keeper, он будет
# драться с framework за sys.usb.config.
if [ -f "$STAGE/data/usb_keeper.pid" ]; then
    UKPID=$(cat "$STAGE/data/usb_keeper.pid" 2>/dev/null)
    [ -n "$UKPID" ] && kill -9 "$UKPID" 2>/dev/null || true
    rm -f "$STAGE/data/usb_keeper.pid"
fi
pkill -9 -f "[u]sb_keeper_run.sh" 2>/dev/null || true

# Touch keeper: снимаем force-режим vendor-тача, чтобы host-фреймворк
# снова управлял lcd_on/жестами сам.
if [ -f "$STAGE/data/touch_keeper.pid" ]; then
    TKID=$(cat "$STAGE/data/touch_keeper.pid" 2>/dev/null)
    [ -n "$TKID" ] && kill -9 "$TKID" 2>/dev/null || true
    rm -f "$STAGE/data/touch_keeper.pid"
fi
pkill -9 -f "[t]ouch_keeper_run.sh" 2>/dev/null || true
VTS=/sys/class/vts/vivo_ts/status
[ -w "$VTS/force_normal" ] && echo 0 > "$VTS/force_normal" 2>/dev/null || true

# 1. Гасим suppressor по pid-файлу (30_takeover.sh пишет его при старте).
#    Новый suppressor — отдельный файл suppressor.sh; старый (инлайновый
#    while-цикл) ищется по cmdline: busybox тоже матчится, поэтому шаблон
#    в скобках. Раньше pkill использовал экранированный шаблон, которого в
#    реальном cmdline нет, и suppressor переживал возврат, продолжая гасить
#    host zygote/SF (чёрный экран до сброса по watchdog).
if [ -f "$STAGE/data/suppressor.pid" ]; then
    SPID=$(cat "$STAGE/data/suppressor.pid" 2>/dev/null)
    [ -n "$SPID" ] && kill -9 "$SPID" 2>/dev/null || true
    rm -f "$STAGE/data/suppressor.pid"
fi
pkill -9 -f "[s]uppressor.sh" 2>/dev/null || true
# PMIC-watchdog guard: выходит сам по снятому session_alive, но добиваем
# по pid-файлу, чтобы не пережил возврат и не держал узел в 0 после него.
if [ -f "$STAGE/data/wdog_guard.pid" ]; then
    WPID=$(cat "$STAGE/data/wdog_guard.pid" 2>/dev/null)
    [ -n "$WPID" ] && kill -9 "$WPID" 2>/dev/null || true
    rm -f "$STAGE/data/wdog_guard.pid"
fi
pkill -9 -f "[w]dog_guard.sh" 2>/dev/null || true
for p in /proc/[0-9]*; do
    [ -r "$p/cmdline" ] || continue
    if tr '\0' ' ' < "$p/cmdline" 2>/dev/null | grep -q "init.svc.zygote_secondary"; then
        kill -9 "${p#/proc/}" 2>/dev/null || true
    fi
done

# 2. Убиваем гостевые процессы.
#    ЗАПРЕЩЕНО убивать по имени: vold, apexd, audioserver, cameraserver,
#    media.player, vendor.* — они общие с host и не были остановлены.
# Признак — device /proc/<pid>/root (см. is_guest_pid выше).
guest_pids() {
    for p in /proc/[0-9]*; do
        _g=${p#/proc/}
        is_guest_pid "$_g" && echo "$_g"
    done
}
GPIDS=$(guest_pids)
if [ -n "$GPIDS" ]; then
    echo "guest processes: $(echo $GPIDS | wc -w) — останавливаю"
    for gp in $GPIDS; do
        echo "  kill $gp $(tr '\0' ' ' < "/proc/$gp/cmdline" 2>/dev/null | cut -c1-90)"
    done
    kill -9 $GPIDS 2>/dev/null || true
    panel_on
    sleep 2
    panel_on
    # Второй проход: пока шёл kill, гостевые сервисы могли форкнуть детей
    # (или init гостя — поднять замену). Без него утечка оставалась жить.
    GPIDS2=$(guest_pids)
    if [ -n "$GPIDS2" ]; then
        echo "guest processes (2-й проход): $(echo $GPIDS2 | wc -w)"
        for gp in $GPIDS2; do
            echo "  kill $gp $(tr '\0' ' ' < "/proc/$gp/cmdline" 2>/dev/null | cut -c1-90)"
        done
        kill -9 $GPIDS2 2>/dev/null || true
        sleep 1
    fi
else
    echo "Контейнер не активен (гостевых процессов нет) — host не трогаю."
fi

# 2a. СРАЗУ поднимаем host surfaceflinger, не дожидаясь unmount/netd.
#     Раньше экран оставался чёрным 20-30 с, и устройство успевало уйти в
#     сброс по watchdog. ctl.start требует permissive.
ORIG_ENF=$(cat "$STAGE/data/orig_enforcing" 2>/dev/null)
if [ "$(getenforce 2>/dev/null)" = "Enforcing" ]; then
    # Только runtime-переключение. Патчить загруженную политику
    # (magiskpolicy/ksud "permissive *") НЕЛЬЗЯ: после этого из политики
    # пропадает vendor-домен qti-testscripts, init не может запустить
    # сервис (setexeccon EINVAL) и в tombstones появляются SIGABRT.
    setenforce 0 2>/dev/null || true
    echo "SELinux for ctl.start: $(getenforce 2>/dev/null || echo unknown)"
fi

# Навигация: 30_takeover.sh ставил qemu.hw.mainkeys=0 для гостевого navbar.
# Host DisplayPolicy читает это свойство при создании system_server, поэтому
# возвращаем исходное значение ДО старта host zygote.
if [ -f "$STAGE/data/orig_mainkeys" ]; then
    OMK=$(cat "$STAGE/data/orig_mainkeys" 2>/dev/null)
    [ -n "$OMK" ] && setprop qemu.hw.mainkeys "$OMK" 2>/dev/null || true
    rm -f "$STAGE/data/orig_mainkeys"
    echo "qemu.hw.mainkeys restored to $(getprop qemu.hw.mainkeys)"
else
    setprop qemu.hw.mainkeys 1 2>/dev/null || true
fi

# 2a-0. Props, которые 30_takeover подменял на сессию.
# renderengine=gles валит host SF (SkiaGLRenderEngine::create SIGABRT) —
# удаляем ДО ctl.start surfaceflinger (иначе host UI падал с signal 6).
restore_prop_orig debug.renderengine.backend renderengine
restore_prop_orig audio.offload.disable audio_offload_disable
restore_prop_orig audio.deep_buffer.media audio_deep_buffer_media
restore_prop_orig audio.offload.video audio_offload_video
# bootanim: гость оставлял service.bootanim.exit=0 — host bootanimation
# играл бы поверх уже загруженного UI / держал экран.
setprop service.bootanim.exit 1 2>/dev/null || true
setprop ctl.stop bootanim 2>/dev/null || true
for bp in $(pidof bootanimation 2>/dev/null); do kill -9 "$bp" 2>/dev/null || true; done

# 2a-1. Чистый host SurfaceFlinger. Гостевые процессы (включая утёкший SF,
# державший composer3) уже убиты шагом 2. Host SF тоже перезапускаем: если
# init считает старый pid живым, новый экземпляр не получит composer3 и
# упадёт с "Can't create AidlComposerClient" (14.12, 20:37).
setprop ctl.stop surfaceflinger 2>/dev/null || true
sleep 1
for sp in $(pidof surfaceflinger 2>/dev/null); do kill -9 "$sp" 2>/dev/null || true; done
i=0
while [ "$i" -lt 10 ]; do
    [ -z "$(pidof surfaceflinger 2>/dev/null)" ] && break
    i=$((i + 1))
    sleep 0.5
done
if [ "$(getprop init.svc.vendor.qti.hardware.display.composer 2>/dev/null)" != "running" ]; then
    echo "composer3 не running — ctl.start"
    setprop ctl.start vendor.qti.hardware.display.composer 2>/dev/null || true
    sleep 1
fi

panel_on
setprop ctl.start surfaceflinger 2>/dev/null || echo "!!! ctl.start surfaceflinger: отказ"
sleep 2

# 2b. keystore2: возвращаем host-экземпляр ДО старта host zygote
#     (system_server сразу обращается к keystore при разблокировке user 0).
#     Гостевой экземпляр уже погашен в шаге 2.
if [ -f "$STAGE/data/keystore_host_stopped" ]; then
    # Гостевой keystore2 уже убит выше вместе со всем контейнером; на всякий
    # случай добиваем только тот, что реально в гостевом namespace, чтобы
    # никогда не тронуть host-экземпляр.
    for kp in $(pidof keystore2 2>/dev/null); do
        is_guest_pid "$kp" && kill -9 "$kp" 2>/dev/null || true
    done
    sleep 1
    setprop ctl.start keystore2 2>/dev/null || echo "!!! ctl.start keystore2: отказ"
    i=0
    while [ "$i" -lt 40 ]; do
        # service check (не list): list зовёт каждый сервис и виснет на мёртвых.
        service check android.security.maintenance >/dev/null 2>&1 && break
        i=$((i + 1))
        sleep 0.25
    done
    if service check android.security.maintenance >/dev/null 2>&1; then
        echo "host keystore2 возвращён (pid=$(pidof keystore2 2>/dev/null))"
    else
        echo "!!! host keystore2 не зарегистрировался"
    fi
    rm -f "$STAGE/data/keystore_host_stopped"
else
    # Маркера нет — host keystore2 и не останавливался; на всякий случай
    # ctl.start идемпотентен и не тронет уже работающий сервис.
    pidof keystore2 >/dev/null 2>&1 || setprop ctl.start keystore2 2>/dev/null || true
fi

# 3. Сбрасываем гостевой образ и аккуратно отмонтируем его.
#    umount без -l: данные должны дойти до ext4; -l только как fallback.
#    dirty-флаг снимаем только после чистого umount+detach; иначе следующий
#    запуск обязан прогнать e2fsck.
WAS_MOUNTED=0
$BB grep -q " $ROOTFS/data " /proc/self/mountinfo 2>/dev/null && WAS_MOUNTED=1
if [ "$WAS_MOUNTED" = "1" ]; then
    # Гостевые логи живут в userdata.img. Сохраняем их в host-контроль
    # $STAGE/data, иначе после umount они станут недоступны.
    for f in zygote_stderr.log sf_stderr.log anim.log wificond.log \
             app_storage.log boot_failures.log aconfigd.log keystore2.log \
             logcat_guest.log logcat_guest.err; do
        [ -f "$ROOTFS/data/$f" ] \
            && cp -f "$ROOTFS/data/$f" "$STAGE/data/$f" 2>/dev/null || true
    done
    # Dropbox гостя: system_server_crash/app_crash — единственный след
    # Java-падений. Копируем, пока образ смонтирован.
    mkdir -p "$STAGE/data/dropbox" 2>/dev/null || true
    cp -f "$ROOTFS/system/dropbox/"* "$STAGE/data/dropbox/" 2>/dev/null || true
    sync
    i=0
    while [ "$i" -lt 5 ]; do
        $BB umount "$ROOTFS/data" 2>/dev/null && break
        i=$((i + 1))
        sleep 1
    done
    if $BB grep -q " $ROOTFS/data " /proc/self/mountinfo 2>/dev/null; then
        $BB umount -l "$ROOTFS/data" 2>/dev/null || true
    fi
fi
# Namespace контейнера уничтожается асинхронно: loop может быть ещё занят
# сразу после kill -9, поэтому отцепляем с повторами.
i=0
while [ "$i" -lt 12 ]; do
    BUSY=$($BB losetup -a 2>/dev/null | grep -F "$USERDATA" | cut -d: -f1)
    [ -z "$BUSY" ] && break
    for l in $BUSY; do
        $BB losetup -d "$l" 2>/dev/null || true
    done
    i=$((i + 1))
    sleep 0.5
done
if ! $BB grep -q " $ROOTFS/data " /proc/self/mountinfo 2>/dev/null \
        && ! $BB losetup -a 2>/dev/null | grep -q -F "$USERDATA"; then
    rm -f "$STAGE/${USERDATA_NAME}_dirty" 2>/dev/null || true
else
    echo "guest /data не отцеплен — dirty-флаг оставлен для e2fsck"
fi

# 3a. Снимаем mount-и rootfs и payload-loop'ы.
$BB umount -l "$ROOTFS/system/xbin" 2>/dev/null || true
for l in $($BB losetup -a 2>/dev/null | grep -E "system\.raw|payload.*\.img" | cut -d: -f1); do
    # [БЕЗОПАСНО] detach только loop-ов, указывающих на наши образы в $STAGE
    $BB umount -l "$ROOTFS/apex" 2>/dev/null || true
    $BB umount -l "$ROOTFS/dev" 2>/dev/null || true
    $BB umount -l "$ROOTFS" 2>/dev/null || true
    $BB losetup -d "$l" 2>/dev/null || true
done

# 3b. netd общий с гостем. Гостевые сети (netId 100+) остаются в netd, и
#     host получает "File exists" -> без Wi-Fi/мобайла/DNS; кроме того,
#     destroy на этом ядре может зависнуть и не дать 50_return дойти до
#     старта UI. Перезапускаем netd (init поднимет заново): in-memory
#     состояние сетей очищается, host system_server ниже создаст свои.
kill -9 $(pidof netd) 2>/dev/null || true
for i in $(seq 1 40); do
    sleep 0.5
    timeout 2 ndc interface list >/dev/null 2>&1 && break
done
echo "netd restarted: pid=$(pidof netd)"

# 4. Стартуем host zygote (SF уже запущен в 2a) и остальные сервисы.
panel_on
# SF мог умереть за время keystore/umount/netd: перед zygote он обязан быть
# жив, иначе system_server упадёт на DisplayEventReceiver (status=-19).
i=0
while [ "$i" -lt 15 ]; do
    pidof surfaceflinger >/dev/null 2>&1 && break
    setprop ctl.start surfaceflinger 2>/dev/null || true
    i=$((i + 1))
    sleep 1
done
[ "$(getprop init.svc.surfaceflinger 2>/dev/null)" = "running" ] \
    || echo "WARN: init.svc.surfaceflinger=$(getprop init.svc.surfaceflinger 2>/dev/null)"
setprop ctl.start zygote 2>/dev/null || echo "!!! ctl.start zygote: отказ"
sleep 2
setprop ctl.start cameraserver 2>/dev/null || echo "!!! ctl.start cameraserver: отказ"
# Sensors HAL не гасится (30_takeover оставляет его работать), но ctl.start
# идемпотентен и полезен, если HAL почему-то остановился.
setprop ctl.start vendor.sensors-hal-multihal 2>/dev/null || true

# 5. Ждём host system_server. Панель всё это время держим включённой.
i=0
while [ "$i" -lt 60 ]; do
    panel_on
    pidof system_server >/dev/null 2>&1 && break
    i=$((i + 1))
    sleep 1
done
echo "host UI: system_server=$(pidof system_server 2>/dev/null) zygote=$(pidof zygote64 2>/dev/null) sf=$(pidof surfaceflinger 2>/dev/null)"

# 5a. Если SS не поднялся — повтор ctl.start; если zygote жив, но SS так и
#     не форкнулся, один restart zygote (залипший zygote сам не выйдет).
if ! pidof surfaceflinger >/dev/null 2>&1 || ! pidof system_server >/dev/null 2>&1; then
    echo "host UI не поднялся — повторный ctl.start"
    setprop ctl.start surfaceflinger 2>/dev/null || true
    sleep 2
    if ! pidof system_server >/dev/null 2>&1 && pidof zygote64 >/dev/null 2>&1; then
        echo "zygote жив, SS нет — ctl.restart zygote"
        setprop ctl.restart zygote 2>/dev/null || true
    else
        setprop ctl.start zygote 2>/dev/null || true
    fi
    i=0
    while [ "$i" -lt 45 ]; do
        panel_on
        pidof system_server >/dev/null 2>&1 && break
        i=$((i + 1))
        sleep 1
    done
    echo "host UI retry: system_server=$(pidof system_server 2>/dev/null) zygote=$(pidof zygote64 2>/dev/null) sf=$(pidof surfaceflinger 2>/dev/null)"
fi

# 5a-bis. vivo_daemon: возвращаем из SIGSTOP ТОЛЬКО когда host system_server
#     уже жив. Иначе HangVivo снова увидит пропажу SS и взведёт PMIC-watchdog
#     (см. 30_takeover.sh). Если SS так и не поднялся, оставляем daemon
#     остановленным — безопаснее, чем гарантированный сброс через ~6 минут.
if [ -f "$STAGE/data/vivo_daemon_stopped.pid" ]; then
    VD=$(cat "$STAGE/data/vivo_daemon_stopped.pid" 2>/dev/null)
    if pidof system_server >/dev/null 2>&1; then
        [ -n "$VD" ] && kill -CONT "$VD" 2>/dev/null || true
        # Подстраховка: если pid сменился, будим любой текущий vivo_daemon.
        for v in $(pidof vivo_daemon 2>/dev/null); do kill -CONT "$v" 2>/dev/null || true; done
        echo "vivo_daemon возобновлён (SIGCONT pid=${VD:-?})"
    else
        echo "WARN: host system_server не поднялся — vivo_daemon оставлен остановленным"
    fi
    rm -f "$STAGE/data/vivo_daemon_stopped.pid"
fi

# 5b. WiFi: 30_takeover.sh останавливал host wificond (его место занимал
#     гостевой). Возвращаем host-сервисы и включаем Wi-Fi, иначе wlan0
#     остаётся DOWN после выхода из контейнера.
setprop ctl.start wificond 2>/dev/null || true
setprop ctl.start wpa_supplicant 2>/dev/null || true
i=0
while [ "$i" -lt 10 ]; do
    if timeout 5 cmd wifi set-wifi-enabled enabled >/dev/null 2>&1; then
        break
    fi
    i=$((i + 1))
    sleep 1
done
echo "WiFi: wificond=$(getprop init.svc.wificond) supplicant=$(getprop init.svc.wpa_supplicant) wlan0=$(ip -4 addr show wlan0 2>/dev/null | grep -o 'state [A-Z]*' | head -n1)"
# 6. Переинициализируем USB-конфиг: если gadget развалился из-за смерти
#    host system_server, UsbDeviceManager при старте применит конфиг заново.
USBCFG=$(getprop persist.sys.usb.config 2>/dev/null)
[ -n "$USBCFG" ] && setprop sys.usb.config "$USBCFG" 2>/dev/null || true
# 7. Ждём, пока host UI немного устоится, и только потом снимаем wakelock.
#    Если отпустить suspend раньше, чем system_server возьмёт свои wakelock'и,
#    устройство может уйти в сон и его сбросит PMIC-watchdog.
sleep 3
panel_on
# 7a. Возвращаем autosleep, который 30_takeover.sh выключал на сессию.
AUTO=/sys/power/autosleep
if [ -f "$STAGE/data/orig_autosleep" ] && [ -w "$AUTO" ]; then
    ORIG_AUTO=$(cat "$STAGE/data/orig_autosleep" 2>/dev/null)
    if [ -n "$ORIG_AUTO" ]; then
        echo "$ORIG_AUTO" > "$AUTO" 2>/dev/null \
            && echo "autosleep restored: $ORIG_AUTO"
    fi
    rm -f "$STAGE/data/orig_autosleep" 2>/dev/null
fi
[ -w /sys/power/wake_unlock ] && echo "z9_gsi_session" > /sys/power/wake_unlock 2>/dev/null || true
# 7b. gh-watchdog: он всё время остаётся ВКЛЮЧЁННЫМ (disable=0) — это условие
#    работы pet_watchdog. Если каким-то образом оказался 1, обратно 0 драйвер
#    уже не примет, спасёт только перезагрузка; здесь только фиксируем факт.
GHW=/sys/bus/platform/drivers/gh-watchdog/hypervisor:qcom,gh-watchdog/disable
if [ -e "$GHW" ]; then
    echo "gh-watchdog: disable=$(cat "$GHW" 2>/dev/null) (должен быть 0)"
fi
# 7c. system_suspend мы больше не перезапускаем и dummy в /sys/power/state не
#    вешаем (это и вешало гостевой PowerManagerService). Осталась только
#    уборка следов прошлых сессий.
if [ -f "$STAGE/data/suspend_fs_bound" ]; then
    umount /sys/power/state 2>/dev/null || umount -l /sys/power/state 2>/dev/null || true
    HOSTSUS=$(pidof android.system.suspend-service 2>/dev/null)
    if [ -n "$HOSTSUS" ]; then
        $BB nsenter -t "$HOSTSUS" -m -- $BB umount /sys/power/state 2>/dev/null \
            || $BB nsenter -t "$HOSTSUS" -m -- $BB umount -l /sys/power/state 2>/dev/null \
            || true
    fi
    rm -f "$STAGE/data/suspend_fs_bound" 2>/dev/null
    echo "host /sys/power/state: снят dummy от прошлой сессии"
fi
rm -f "$STAGE/data/suspend_host_restarted" 2>/dev/null
# 8. Возвращаем исходный SELinux. Восстанавливаем только если host изначально
#    был Enforcing (флаг пишет 30_takeover.sh).
if [ "$ORIG_ENF" = "1" ] && [ "$(getenforce 2>/dev/null)" = "Permissive" ]; then
    setenforce 1 2>/dev/null && echo "SELinux restored: Enforcing"
fi
rm -f "$STAGE/data/orig_enforcing" 2>/dev/null || true
echo "SELinux: $(getenforce 2>/dev/null || echo unknown)"
echo "=== Done. Надёжный вариант восстановления: reboot ==="
