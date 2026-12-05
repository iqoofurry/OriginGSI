#!/system/bin/sh
# =====================================================================
# apk_wipe_data.sh — сброс ТОЛЬКО гостевых данных (stage/data).
# Host /data не затрагивается. Вызывается лишь после явного подтверждения.
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
[ "$STAGE" = "/data/local/tmp/z9_stage" ] || { echo "FATAL: STAGE"; exit 2; }
[ "$(id -u)" = "0" ] || { echo "FATAL: нужен root"; exit 3; }
[ -d "$STAGE" ] || { echo "FATAL: нет stage"; exit 4; }
rm -rf "$STAGE/data" || { echo "FATAL: rm data"; exit 5; }
mkdir -p "$STAGE/data" || exit 6
echo "WIPE_OK"
