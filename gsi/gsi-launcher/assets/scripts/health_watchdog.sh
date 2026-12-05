#!/system/bin/sh
# =====================================================================
# health_watchdog.sh — сторож здоровья гостевой сессии (APK).
#
# Срабатывает ТОЛЬКО при сбое:
#   1) гостевой system_server не появился за 300 с;
#   2) sys.boot_completed != 1 через 180 с после появления system_server;
#   3) system_server перезапустился >= 3 раз за 2 минуты;
#   4) заряд батареи < 5%.
# При срабатывании пишет data/session_reason и вызывает 50_return.sh.
# На здоровую сессию не влияет (авто-возврата по таймеру нет).
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
BB=$(which busybox 2>/dev/null || echo "/data/adb/ksu/bin/busybox")
[ -x "$BB" ] || BB=$(find /data/adb /system -name busybox -type f 2>/dev/null | head -n 1)
LOG="$STAGE/data/watchdog.log"

exec >>"$LOG" 2>&1
echo "=== health_watchdog start $(date) ==="

BOOT_TIMEOUT="${BOOT_TIMEOUT:-180}"
SS_TIMEOUT="${SS_TIMEOUT:-300}"
BAT_MIN="${BAT_MIN:-5}"
RESTART_WINDOW="${RESTART_WINDOW:-120}"
RESTART_MAX="${RESTART_MAX:-3}"

START=$(date +%s)
SEEN_TIME=0
WINDOW_START=$START
BOOT_OK=0
LAST_PID=0
RESTARTS=0
REASON=""

while :; do
    # Если host уже вернулся (50_return штатно завершил сессию) — выходим.
    [ -f "$STAGE/data/session_end" ] && { echo "session already ended"; exit 0; }

    sleep 10
    NOW=$(date +%s)
    PID=$(pidof system_server 2>/dev/null | awk '{print $1}')

    # Первое появление гостевого system_server: с этого момента отсчитываем
    # таймаут boot_completed (prepare контейнера может идти долго).
    if [ -n "$PID" ] && [ "$SEEN_TIME" = "0" ]; then
        SEEN_TIME=$NOW
        WINDOW_START=$NOW
        echo "guest system_server pid=$PID после $((NOW - START))s"
    fi

    # --- рестарты system_server -------------------------------------
    if [ -n "$PID" ]; then
        if [ "$PID" != "$LAST_PID" ]; then
            [ "$LAST_PID" != "0" ] && RESTARTS=$((RESTARTS + 1))
            LAST_PID="$PID"
        fi
    fi
    if [ "$SEEN_TIME" != "0" ] && [ $((NOW - WINDOW_START)) -ge "$RESTART_WINDOW" ]; then
        RESTARTS=0
        WINDOW_START=$NOW
    fi
    if [ "$RESTARTS" -ge "$RESTART_MAX" ]; then
        REASON="system_server restarted ${RESTARTS}x"
        break
    fi

    # --- boot completed ---------------------------------------------
    if [ "$BOOT_OK" = "0" ] && [ -n "$PID" ]; then
        BC=$($BB nsenter -t "$PID" -m -- getprop sys.boot_completed 2>/dev/null | tr -d '\r')
        if [ "$BC" = "1" ]; then
            BOOT_OK=1
            echo "boot completed after $((NOW - START))s"
        fi
    fi
    if [ "$BOOT_OK" = "0" ] && [ "$SEEN_TIME" != "0" ] \
        && [ $((NOW - SEEN_TIME)) -ge "$BOOT_TIMEOUT" ]; then
        REASON="boot not completed in ${BOOT_TIMEOUT}s after system_server"
        break
    fi
    if [ "$SEEN_TIME" = "0" ] && [ $((NOW - START)) -ge "$SS_TIMEOUT" ]; then
        REASON="guest system_server not started in ${SS_TIMEOUT}s"
        break
    fi

    # --- батарея -----------------------------------------------------
    BAT=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null | tr -d ' \r')
    case "$BAT" in
        ''|*[!0-9]*) ;;
        *) if [ "$BAT" -lt "$BAT_MIN" ]; then
               REASON="battery ${BAT}%"
               break
           fi ;;
    esac
done

echo "FAILURE: $REASON"
echo "$REASON" > "$STAGE/data/session_reason" 2>/dev/null || true
if [ -f "$STAGE/data/session_end" ]; then
    echo "session ended meanwhile"
    exit 0
fi
sh "$STAGE/50_return.sh"
exit 0
