#!/system/bin/sh
# =====================================================================
# volpanic.sh — «сторож сеанса»: аварийный выход + подсветка.
#
# 1) ГРОМКОСТЬ ВВЕРХ + ГРОМКОСТЬ ВНИЗ, удержание 2 с -> 50_return.sh.
#    Механика: оба кернела (Vol Up/Vol Down) удерживаются CHORD_SEC (2 с).
# 2) Держит bl_power=0/brightness, чтобы панель не гасла после смерти
#    host surfaceflinger (иначе гость рисует в чёрный экран).
#
# ВАЖНО: toybox getevent принимает ТОЛЬКО ОДНО устройство за запуск,
# поэтому слушаем два процесса отдельно, а состояние кладём в файлы.
# (Раньше передавали два device -> getevent молча печатал usage и выходил,
#  из-за этого chord не работал вообще.)
#
# DRY_RUN=1 — только писать в лог, не вызывать 50_return.sh (для теста).
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
LOG="$STAGE/data/volpanic.log"
STATE="$STAGE/data/volstate"
CHORD_SEC="${CHORD_SEC:-2}"
GETEVENT=/system/bin/getevent
BB=$(command -v busybox 2>/dev/null || echo /data/adb/ksu/bin/busybox)
[ -x "$BB" ] || BB=/data/adb/ksu/bin/busybox
BL="${BACKLIGHT_DIR:-/sys/class/backlight/*}"
BL_BRIGHT="${BACKLIGHT_VALUE:-4000}"
# Панель форсим только на время старта гостя: после подъёма system_server
# яркостью управляет уже он сам, иначе экран не сможет погаснуть.
PANEL_SEC="${PANEL_SEC:-300}"
PANEL_START=$(date +%s)

exec >>"$LOG" 2>&1
echo "=== volpanic start $(date) dry_run=${DRY_RUN:-0} ==="

[ -x "$GETEVENT" ] || { echo "нет $GETEVENT — выход по кнопкам недоступен"; exit 1; }

# --- Ищем устройства с кнопками громкости. На Z9 Turbo это event0 (up)
#     и event2 (down). Берём ПЕРВОЕ совпадение: event9 (sound card) тоже
#     рекламирует обе клавиши, но реальные кнопки приходят на event0/2. ---
UPD=""; DND=""
for d in /dev/input/event*; do
    [ -e "$d" ] || continue
    caps=$("$GETEVENT" -lp "$d" 2>/dev/null)
    [ -n "$UPD" ] || case "$caps" in *KEY_VOLUMEUP*) UPD="$d" ;; esac
    [ -n "$DND" ] || case "$caps" in *KEY_VOLUMEDOWN*) DND="$d" ;; esac
done
[ -n "$UPD" ] && [ -n "$DND" ] || { echo "не нашёл кнопки громкости"; exit 1; }
echo "vol up: $UPD  vol down: $DND"
[ "$UPD" = "$DND" ] && echo "WARN: обе кнопки на одном устройстве"

rm -rf "$STATE"; mkdir -p "$STATE"
export STATE

# --- Слушатели клавиш: DOWN создаёт файл (mtime = момент нажатия, повторы
#     его не обновляют), UP удаляет. ------------------------------------
"$GETEVENT" -l "$UPD" 2>/dev/null | "$BB" sh -c '
    while read -r line; do
        case "$line" in
            *KEY_VOLUMEUP*DOWN*) [ -f "$STATE/up" ] || date +%s > "$STATE/up" ;;
            *KEY_VOLUMEUP*UP*)   rm -f "$STATE/up" ;;
        esac
    done' &
UP_PID=$!
"$GETEVENT" -l "$DND" 2>/dev/null | "$BB" sh -c '
    while read -r line; do
        case "$line" in
            *KEY_VOLUMEDOWN*DOWN*) [ -f "$STATE/dn" ] || date +%s > "$STATE/dn" ;;
            *KEY_VOLUMEDOWN*UP*)   rm -f "$STATE/dn" ;;
        esac
    done' &
DN_PID=$!

cleanup() { kill "$UP_PID" "$DN_PID" 2>/dev/null; }
trap cleanup EXIT INT TERM

# --- Основной цикл: тик раз в секунду, держим панель, проверяем chord. ---
echo "backlight: $BL"
while :; do
    sleep 1

    # Панель: после смерти host surfaceflinger ядро/DRM оставляет bl_power/
    # brightness нулевыми — гость рисует в чёрный экран (диагностика 1.6.7:
    # bl_power=0 brightness=0). Перебираем ВСЕ backlight-устройства: на
    # разных прошивках узел называется panel0-backlight / lcd-backlight.
    if [ $(( $(date +%s) - PANEL_START )) -lt "$PANEL_SEC" ]; then
        for bl in $BL; do
            [ -e "$bl/bl_power" ] || continue
            bp=$(cat "$bl/bl_power" 2>/dev/null)
            br=$(cat "$bl/brightness" 2>/dev/null)
            if [ "$bp" != "0" ] || [ "$br" = "0" ]; then
                echo 0 > "$bl/bl_power" 2>/dev/null
                echo "$BL_BRIGHT" > "$bl/brightness" 2>/dev/null
            fi
        done
    fi

    if [ -f "$STATE/up" ] && [ -f "$STATE/dn" ]; then
        T1=$(cat "$STATE/up" 2>/dev/null)
        T2=$(cat "$STATE/dn" 2>/dev/null)
        T=$T1
        [ -n "$T2" ] && [ "$T2" -gt "$T" ] && T=$T2
        if [ -n "$T" ] && [ $(( $(date +%s) - T )) -ge "$CHORD_SEC" ]; then
            echo "chord held ${CHORD_SEC}s -> 50_return.sh"
            rm -f "$STATE/up" "$STATE/dn"
            if [ "${DRY_RUN:-0}" = "1" ]; then
                echo "DRY_RUN: 50_return.sh не вызываю"
                sleep 5
            else
                echo "vol_chord" > "$STAGE/data/session_reason" 2>/dev/null || true
                sh "$STAGE/50_return.sh"
                exit 0
            fi
        fi
    fi
done
