#!/system/bin/sh
# =====================================================================
# apk_export_logs.sh — собрать диагностические логи в один архив.
# Пишет только в $STAGE/data; host /sdcard не трогает.
# Вывод: EXPORT_OK <путь>
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
D="$STAGE/data"
BB=$(which busybox 2>/dev/null || echo "/data/adb/ksu/bin/busybox")
[ -x "$BB" ] || BB=$(find /data/adb /system -name busybox -type f 2>/dev/null | head -n 1)

[ -d "$D" ] || { echo "FATAL: нет $D"; exit 2; }
TS=$(date +%Y%m%d_%H%M%S)
OUT="$D/OriginGSI-logs-$TS.tar.gz"
TMP="$D/logs_export.tmp"
rm -rf "$TMP"
mkdir -p "$TMP"

copy() {
    [ -f "$1" ] && cp -f "$1" "$TMP/$2" 2>/dev/null
}
copy "$D/takeover.log" takeover.log
copy "$D/run.log" run.log
copy "$D/watchdog.log" watchdog.log
copy "$D/return.log" return.log
copy "$D/volpanic.log" volpanic.log
copy "$D/kmsg.log" kmsg.log
copy "$D/logcat.log" logcat.log
copy "$D/diag_20s.log" diag_20s.log
copy "$D/diag_60s.log" diag_60s.log
copy "$STAGE/rootfs/data/zygote_stderr.log" zygote_stderr.log
copy "$STAGE/rootfs/data/sf_stderr.log" sf_stderr.log
copy "$STAGE/rootfs/data/anim.log" anim.log
copy "$STAGE/rootfs/data/boot_failures.log" boot_failures.log

{
    echo "date=$(date)"
    echo "active_system=$(cat "$STAGE/active_system" 2>/dev/null)"
    echo "active_userdata=$(cat "$STAGE/active_userdata" 2>/dev/null)"
    echo "--- images ---"
    ls -la "$STAGE/images" 2>/dev/null
    echo "--- df ---"
    df -h /data/local/tmp 2>/dev/null
    echo "--- getprop ---"
    getprop ro.product.cpu.abi
    getprop ro.build.version.release
    cat /proc/uptime
} > "$TMP/info.txt" 2>/dev/null

if [ -x "$BB" ]; then
    ( cd "$TMP" && $BB tar czf "$OUT" . ) || { rm -rf "$TMP"; echo "FATAL: tar"; exit 3; }
else
    ( cd "$TMP" && tar czf "$OUT" . ) || { rm -rf "$TMP"; echo "FATAL: tar"; exit 3; }
fi
rm -rf "$TMP"
[ -f "$OUT" ] || { echo "FATAL: архив не создан"; exit 4; }
echo "EXPORT_OK $OUT"
