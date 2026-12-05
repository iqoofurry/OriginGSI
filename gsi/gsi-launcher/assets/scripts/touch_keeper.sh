#!/system/bin/sh
# =====================================================================
# touch_keeper.sh — держит vendor-тач vivo_ts в нормальном режиме, пока
# работает GSI-контейнер.
#
# Почему нужно: тач-контроллером управляет vendor-драйвер vivo_ts. Он
# отдаёт касания в evdev только когда его состояние = "LCD on". Обычно
# это выставляет host-фреймворк (OriginOS). Когда host system_server
# остановлен, lcd_on остаётся 0, и гость получает пустой event5:
#   /sys/class/vts/vivo_ts/status/lcd_on = 0
# После `echo 1 > lcd_on` физические касания сразу пошли (BTN_TOUCH DOWN).
#
# Keeper работает в host namespace (запускается из 30_takeover.sh до
# pivot) и раз в 2 с возвращает нормальный режим, если драйвер его сбросил.
# 50_return.sh убивает keeper и снимает force_normal, чтобы host-фреймворк
# снова управлял тачем сам.
# =====================================================================
STAGE="${STAGE:-/data/local/tmp/z9_stage}"
LOG="$STAGE/data/touch_keeper.log"
VTS=/sys/class/vts/vivo_ts/status
mkdir -p "$STAGE/data" 2>/dev/null
: > "$LOG"
echo $$ > "$STAGE/data/touch_keeper.pid"
echo "$(date) touch keeper start (pid $$)" >> "$LOG"

set_val() {
    # $1 = имя узла, $2 = нужное значение
    cur=$(cat "$VTS/$1" 2>/dev/null)
    if [ "$cur" != "$2" ]; then
        echo "$2" > "$VTS/$1" 2>/dev/null
        echo "$(date) $1 '$cur' -> $2" >> "$LOG"
    fi
}

while true; do
    if [ -d "$VTS" ]; then
        set_val lcd_on 1
        set_val force_normal 1
        set_val idle 0
        set_val gesture 0
    fi
    sleep 2
done
