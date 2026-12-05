#!/system/bin/sh
# =====================================================================
# usb_keeper.sh — держит USB-ADB живым во время работы GSI-контейнера.
#
# Почему нужен: свойства в Android глобальные. Гостевой system_server
# (LineageOS UsbDeviceManager) при старте пишет sys.usb.config=none, и
# host-init разбирает USB-gadget — проводной ADB пропадает. Wi-Fi при
# этом тоже уходит к гостевым сервисам, поэтому TCP-ADB не спасает.
#
# Keeper работает в host namespace (запускается из 30_takeover.sh ДО
# pivot/unshare) и возвращает "adb", как только guest его сбросит.
# 50_return.sh убивает keeper перед восстановлением host UI.
# =====================================================================
STAGE="${STAGE:-/data/local/tmp/z9_stage}"
LOG="$STAGE/data/usb_keeper.log"
mkdir -p "$STAGE/data" 2>/dev/null
: > "$LOG"
echo $$ > "$STAGE/data/usb_keeper.pid"
echo "$(date) keeper start (pid $$)" >> "$LOG"

stuck=0
while true; do
    cfg=$(getprop sys.usb.config 2>/dev/null)
    st=$(getprop sys.usb.state 2>/dev/null)
    adbd=$(getprop init.svc.adbd 2>/dev/null)

    case "$cfg" in
        *adb*)
            # config уже с adb; проверяем, что gadget реально поднялся.
            case "$st" in
                *adb*) stuck=0 ;;
                *)
                    stuck=$((stuck + 1))
                    if [ "$stuck" -ge 3 ]; then
                        echo "$(date) state='$st' stuck with cfg='$cfg' -> retrigger" >> "$LOG"
                        setprop sys.usb.config none 2>/dev/null
                        sleep 1
                        setprop sys.usb.config adb 2>/dev/null
                        stuck=0
                    fi
                    ;;
            esac
            ;;
        *)
            echo "$(date) cfg='$cfg' state='$st' -> adb" >> "$LOG"
            setprop sys.usb.config adb 2>/dev/null
            stuck=0
            ;;
    esac

    if [ "$adbd" != "running" ]; then
        echo "$(date) adbd=$adbd -> start" >> "$LOG"
        setprop ctl.start adbd 2>/dev/null
    fi

    sleep 2
done
