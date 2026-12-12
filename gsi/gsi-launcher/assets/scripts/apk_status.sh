#!/system/bin/sh
# =====================================================================
# apk_status.sh — снимок состояния для APK (одним root-вызовом).
# Формат: key=value, по одной строке. Безопасно: только чтение.
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
BB=$(which busybox 2>/dev/null || echo "/data/adb/ksu/bin/busybox")
[ -x "$BB" ] || BB=$(find /data/adb /system -name busybox -type f 2>/dev/null | head -n 1)

echo "root=$(id -u 2>/dev/null)"
echo "arch=$(getprop ro.product.cpu.abi 2>/dev/null)"
echo "free_kb=$(df -k /data/local/tmp 2>/dev/null | awk 'NR==2{print $4}')"
echo "battery=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null | tr -d ' \r')"
echo "host_ui=$(pidof surfaceflinger >/dev/null 2>&1 && echo 1 || echo 0)"
echo "stage=$([ -d "$STAGE" ] && echo 1 || echo 0)"
echo "sevenzip=$([ -x "$STAGE/7zz" ] && echo 1 || echo 0)"
echo "active_system=$(cat "$STAGE/active_system" 2>/dev/null | tr -d ' \r\n')"
echo "active_userdata=$(cat "$STAGE/active_userdata" 2>/dev/null | tr -d ' \r\n')"

for id in lineage-vanilla lineage-gapps evox; do
    key=$(echo "$id" | tr '-' '_')
    d="$STAGE/images/$id"
    echo "img_${key}_present=$([ -f "$d/system.raw" ] && echo 1 || echo 0)"
    echo "img_${key}_size=$(stat -c%s "$d/system.raw" 2>/dev/null)"
    echo "img_${key}_verified=$(cat "$d/.image_verified" 2>/dev/null | tr -d ' \r')"
    echo "img_${key}_dir_kb=$(du -sk "$d" 2>/dev/null | awk '{print $1}')"
done

UNAME=$(cat "$STAGE/active_userdata" 2>/dev/null | tr -d ' \r\n')
case "$UNAME" in userdata-lineage|userdata-evox) ;; *) UNAME=userdata-lineage ;; esac
U="$STAGE/$UNAME.img"
echo "userdata_name=$UNAME"
echo "userdata_present=$([ -f "$U" ] && echo 1 || echo 0)"
echo "userdata_size=$(stat -c%s "$U" 2>/dev/null)"
echo "userdata_used_kb=$(du -k "$U" 2>/dev/null | awk '{print $1}')"
echo "userdata_dirty=$([ -f "$STAGE/${UNAME}_dirty" ] && echo 1 || echo 0)"
echo "userdata_target_gb=$(cat "$STAGE/userdata_size_gb" 2>/dev/null | tr -d ' \r\n')"

echo "session_start=$(cat "$STAGE/data/session_start" 2>/dev/null | tr -d ' \r\n')"
echo "session_end=$(cat "$STAGE/data/session_end" 2>/dev/null | tr -d ' \r\n')"
echo "session_reason=$(cat "$STAGE/data/session_reason" 2>/dev/null | tr -d '\r\n')"
echo "active_guest=$([ -f "$STAGE/data/session_start" ] && [ ! -f "$STAGE/data/session_end" ] && echo 1 || echo 0)"
