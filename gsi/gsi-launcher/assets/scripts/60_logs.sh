#!/system/bin/sh
# =====================================================================
# 60_logs.sh  —  сбор логов диагностики в $STAGE/logs (затем adb pull)
# [БЕЗОПАСНО] только чтение host-источников (logcat, tombstones), запись
# только в $STAGE.
# Запуск: su -c 'sh /data/local/tmp/z9_stage/60_logs.sh'
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
LOGS="$STAGE/logs"
mkdir -p "$LOGS"

D=$(date +%Y%m%d_%H%M%S)
echo "=== collecting logs $D ==="

# Мастер-лог контейнера (host-контроль)
cp -f "$STAGE/data/takeover.log"       "$LOGS/takeover.log" 2>/dev/null
# Гостевые логи — в смонтированном userdata.img (до 1.7.0 были в stage/data)
GDATA="$STAGE/rootfs/data"
for f in zygote_stderr.log sf_stderr.log anim.log wificond.log \
         app_storage.log boot_failures.log keystore2.log logcat_guest.err; do
    cp -f "$GDATA/$f" "$LOGS/$f" 2>/dev/null \
        || cp -f "$STAGE/data/$f" "$LOGS/$f" 2>/dev/null
done
cp -f /data/local/tmp/adb_watchdog.log "$LOGS/adb_watchdog.log" 2>/dev/null
cp -f /data/local/tmp/ui_activator.log "$LOGS/ui_activator.log" 2>/dev/null
cp -f "$GDATA/storage_diag.log" "$LOGS/storage_diag.log" 2>/dev/null \
    || cp -f "$STAGE/data/storage_diag.log" "$LOGS/storage_diag.log" 2>/dev/null

# Watchdog: подтверждаем, что gh-watchdog включён (disable=0) и pet_watchdog
# продолжает писаться. Если disable=1, через ~10 минут будет PMIC_WATCHDOG_S2.
{
    echo "--- gh-watchdog ---"
    GHW=/sys/bus/platform/drivers/gh-watchdog/hypervisor:qcom,gh-watchdog/disable
    if [ -e "$GHW" ]; then echo "disable=$(cat "$GHW" 2>/dev/null)"; else echo "node not found"; fi
    echo "--- kernel watchdog ---"
    dmesg 2>/dev/null | grep -a -E "pet_watchdog|kick_watchdog|PMIC_WATCHDOG|watchdog" | tail -n 40
    echo "--- bootreason ---"
    grep -o 'vivoboot.bootreason=[^ ]*' /proc/cmdline 2>/dev/null
} > "$LOGS/watchdog_diag.log" 2>/dev/null

# logcat (host logd принимает и гостевые записи через /dev/socket/logdw)
logcat -d -v threadtime > "$LOGS/logcat.txt" 2>/dev/null
logcat -d -b crash -v threadtime > "$LOGS/logcat_crash.txt" 2>/dev/null

# Приблизительная выборка по интересующим компонентам
{
    echo "--- SurfaceFlinger/RenderEngine ---"
    logcat -d -v threadtime 2>/dev/null | grep -a -E "RenderEngine|surfaceflinger|EGL|libEGL|Skia"
    echo ""
    echo "--- zygote / linker ---"
    logcat -d -v threadtime 2>/dev/null | grep -a -E "CANNOT LINK|libsigchain|app_process|Zygote"
    echo ""
    echo "--- binder / SELinux avc ---"
    logcat -d -v threadtime 2>/dev/null | grep -a -E "avc.*denied|binder" | head -n 200
    echo ""
    echo "--- StorageManager / MediaProvider / vold ---"
    logcat -d -v threadtime 2>/dev/null | grep -a -E "StorageManagerService|StorageSessionController|MediaProvider|Volume external|vold" | tail -n 300
} > "$LOGS/filtered.txt" 2>/dev/null

# Tombstones host (read-only): смерти surfaceflinger попадают сюда
cp -f /data/tombstones/tombstone_* "$LOGS/" 2>/dev/null

echo "=== done ==="
echo "Забрать на ПК:  adb pull $STAGE/logs ./z9_logs"
