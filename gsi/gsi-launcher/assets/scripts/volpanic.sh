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

# --- Ищем ВСЕ устройства, которые рекламируют кнопки громкости ------------
# Раньше бралось ПЕРВОЕ совпадение (event0/event2). Нумерация event* может
# измениться после перезагрузки, а sound card дублирует capabilities, поэтому
# «первое» устройство могло не отдавать реальные нажатия — chord не срабатывал,
# пользователь продолжал держать кнопки, и устройство уходило в сброс.
# Теперь слушаем каждое найденное устройство одновременно.
CAND=""
for d in /dev/input/event*; do
    [ -e "$d" ] || continue
    caps=$("$GETEVENT" -lp "$d" 2>/dev/null)
    case "$caps" in
        *KEY_VOLUMEUP*|*KEY_VOLUMEDOWN*)
            CAND="$CAND $d"
            nm=$(printf '%s\n' "$caps" | sed -n 's/.*name: *"\([^"]*\)".*/\1/p' | head -n1)
            echo "candidate: $d name=${nm:-?}"
            ;;
    esac
done
[ -n "$CAND" ] || { echo "не нашёл устройства с кнопками громкости"; exit 1; }
echo "vol devices:$CAND"

rm -rf "$STATE"; mkdir -p "$STATE"
export STATE

# --- Слушатели клавиш: DOWN создаёт файл (mtime = момент нажатия, повторы
#     его не обновляют), UP удаляет. Стартуем по одному getevent на каждое
#     устройство: toybox getevent принимает только одно устройство за запуск.
#     События кнопок пишем в лог — по нему видно, дошло ли нажатие вообще. ---
LISTENER_PIDS=""
for d in $CAND; do
    "$GETEVENT" -l "$d" 2>/dev/null | "$BB" sh -c '
        while read -r line; do
            case "$line" in
                *KEY_VOLUMEUP*DOWN*)   echo "ev up DOWN: $line"; [ -f "$STATE/up" ] || date +%s > "$STATE/up" ;;
                *KEY_VOLUMEUP*UP*)     echo "ev up UP:   $line"; rm -f "$STATE/up" ;;
                *KEY_VOLUMEDOWN*DOWN*) echo "ev dn DOWN: $line"; [ -f "$STATE/dn" ] || date +%s > "$STATE/dn" ;;
                *KEY_VOLUMEDOWN*UP*)   echo "ev dn UP:   $line"; rm -f "$STATE/dn" ;;
            esac
        done' &
    LISTENER_PIDS="$LISTENER_PIDS $!"
done

cleanup() { kill $LISTENER_PIDS 2>/dev/null; }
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
