#!/system/bin/sh
# =====================================================================
# apk_select_system.sh — выбрать активную гостевую систему.
# su -c 'sh apk_select_system.sh <lineage-vanilla|lineage-gapps|evox>'
#
# Пишет только два маленьких файла в $STAGE; образы и userdata не
# трогаются. Скрипты сессии читают active_system, чтобы взять нужный
# system.raw и набор патчей (profiles/lineage или profiles/evox).
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
ID="$1"

case "$ID" in
    lineage-vanilla|lineage-gapps|evox) ;;
    *) echo "FATAL: неизвестная система '$ID'"; exit 2 ;;
esac

[ -d "$STAGE" ] || { echo "FATAL: нет stage"; exit 3; }
printf '%s\n' "$ID" > "$STAGE/active_system" || exit 4

case "$ID" in
    evox) printf '%s\n' "userdata-evox" > "$STAGE/active_userdata" ;;
    *)    printf '%s\n' "userdata-lineage" > "$STAGE/active_userdata" ;;
esac
[ -f "$STAGE/active_userdata" ] || exit 5

echo "ACTIVE=$ID"
