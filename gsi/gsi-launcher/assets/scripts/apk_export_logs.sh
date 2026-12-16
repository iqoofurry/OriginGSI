#!/system/bin/sh
# =====================================================================
# apk_export_logs.sh — собрать диагностические логи в один архив.
# Пишет только в $STAGE/data; host /sdcard не трогает.
# Вывод: EXPORT_OK <путь>
#
# Большие логи (kmsg/logcat) не копируются целиком: в архив попадает
# только хвост, иначе экспорт занимал сотни секунд и упирался в таймаут.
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

BIG=$((8 * 1024 * 1024))
SMALL=$((2 * 1024 * 1024))

# take <файл> <имя в архиве> [лимит байт]
take() {
    src="$1"; dst="$2"; lim="${3:-$SMALL}"
    [ -f "$src" ] || return 0
    size=$(stat -c%s "$src" 2>/dev/null)
    [ -n "$size" ] || size=0
    if [ "$size" -gt "$lim" ]; then
        if [ -n "$BB" ] && [ -x "$BB" ]; then
            "$BB" tail -c "$lim" "$src" > "$TMP/$dst" 2>/dev/null \
                && echo "... обрезано до последних $lim байт (было $size)" > "$TMP/$dst.trunc"
        else
            tail -c "$lim" "$src" > "$TMP/$dst" 2>/dev/null
        fi
    else
        cp -f "$src" "$TMP/$dst" 2>/dev/null
    fi
}

take "$D/takeover.log" takeover.log
take "$D/run.log" run.log
take "$D/watchdog.log" watchdog.log
take "$D/return.log" return.log
take "$D/volpanic.log" volpanic.log
take "$D/kmsg.log" kmsg.log "$BIG"
take "$D/logcat.log" logcat.log "$BIG"
take "$D/diag_20s.log" diag_20s.log
take "$D/diag_60s.log" diag_60s.log
take "$STAGE/rootfs/data/zygote_stderr.log" zygote_stderr.log
take "$STAGE/rootfs/data/sf_stderr.log" sf_stderr.log
take "$STAGE/rootfs/data/anim.log" anim.log
take "$STAGE/rootfs/data/boot_failures.log" boot_failures.log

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
