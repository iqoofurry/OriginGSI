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

# Мастер-лог контейнера
cp -f "$STAGE/data/takeover.log"       "$LOGS/takeover.log" 2>/dev/null
cp -f "$STAGE/data/zygote_stderr.log"  "$LOGS/zygote_stderr.log" 2>/dev/null
cp -f "$STAGE/data/sf_stderr.log"      "$LOGS/sf_stderr.log" 2>/dev/null
cp -f "$STAGE/data/anim.log"           "$LOGS/anim.log" 2>/dev/null
cp -f "$STAGE/data/wificond.log"       "$LOGS/wificond.log" 2>/dev/null
cp -f "$STAGE/data/app_storage.log"    "$LOGS/app_storage.log" 2>/dev/null
cp -f "$STAGE/data/boot_failures.log"  "$LOGS/boot_failures.log" 2>/dev/null
cp -f /data/local/tmp/adb_watchdog.log "$LOGS/adb_watchdog.log" 2>/dev/null
cp -f /data/local/tmp/ui_activator.log "$LOGS/ui_activator.log" 2>/dev/null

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
} > "$LOGS/filtered.txt" 2>/dev/null

# Tombstones host (read-only): смерти surfaceflinger попадают сюда
cp -f /data/tombstones/tombstone_* "$LOGS/" 2>/dev/null

echo "=== done ==="
echo "Забрать на ПК:  adb pull $STAGE/logs ./z9_logs"
