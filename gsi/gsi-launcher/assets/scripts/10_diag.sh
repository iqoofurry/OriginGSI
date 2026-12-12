#!/system/bin/sh
# =====================================================================
# 10_diag.sh  —  Диагностика iQOO Z9 Turbo (OriginOS 16, SD 8s Gen 3)
# Только чтение. Ничего не монтирует, не останавливает, не пишет в /data
# кроме лога отчёта в /data/local/tmp/z9_stage/diag_report.txt.
# Запуск:  su -c 'sh /data/local/tmp/z9_stage/10_diag.sh'
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
OUT="$STAGE/diag_report.txt"
mkdir -p "$STAGE"
exec > "$OUT" 2>&1

say() { echo "$@"; echo "$@" >&2; }

say "=== Z9 Turbo GSI-container diagnostics  $(date) ==="
say "user: $(id 2>/dev/null)"
[ "$(id -u)" = 0 ] || say "!!! НЕ root — часть проверок покажет отказ в доступе"

# --- busybox / unshare -----------------------------------------------------
say ""
say "--- busybox / unshare ---"
BB=$(which busybox 2>/dev/null || echo "/data/adb/ksu/bin/busybox")
[ -x "$BB" ] || BB=$(find /data/adb /system -name busybox -type f 2>/dev/null | head -n 1)
say "busybox: $BB ($($BB 2>&1 | head -n1))"
say "unshare applet: $(${BB} unshare --help 2>&1 | head -n2 | tail -n1)"

# --- root manager ----------------------------------------------------------
say ""
say "--- root manager (только чтение /data/adb) ---"
ls -la /data/adb 2>/dev/null | head -n 20
for d in /data/adb/ksu/bin/ksud /data/adb/ksud /data/adb/ksu/bin/magiskpolicy \
         /data/adb/magisk/magiskpolicy /data/adb/ap/bin/magiskpolicy; do
    [ -f "$d" ] && say "found: $d"
done

# --- SELinux ---------------------------------------------------------------
say ""
say "--- SELinux ---"
say "getenforce: $(getenforce 2>/dev/null || echo n/a)"
say "setenforce binary: $(which setenforce 2>/dev/null || echo none)"

# --- propagation of / (критично для pivot_root/биндов) ----------------------
say ""
say "--- mount propagation ---"
awk '$5=="/" {printf "root mount: %s %s ; opts:", $2, $4; for(i=7;i<=NF;i++) printf " %s", $i; print ""}' /proc/self/mountinfo | head -n 3
say "(если нет поля shared:/master: —Propagation=private, make-rprivate вернёт EINVAL — это норма)"

# --- binder ----------------------------------------------------------------
say ""
say "--- binder ---"
ls -l /dev/binder /dev/hwbinder /dev/vndbinder 2>/dev/null || say "/dev/binder* отсутствуют в корне /dev"
ls -l /dev/binderfs 2>/dev/null | head -n 8 || say "/dev/binderfs отсутствует"

# --- GPU -------------------------------------------------------------------
say ""
say "--- GPU nodes (нужны surfaceflinger/RenderEngine) ---"
ls -l /dev/kgsl-3d0 /dev/dri/card0 /dev/dri/renderD128 /dev/dma_heap 2>/dev/null
ls -l /dev/memcg /dev/ion 2>/dev/null

# --- APEX ------------------------------------------------------------------
say ""
say "--- host APEX ---"
say "/apex contents: $(ls /apex 2>/dev/null | tr '\n' ' ')"
say "/system/apex:   $(ls /system/apex 2>/dev/null | tr '\n' ' ')"
[ -d /system_ext/apex ] && say "/system_ext/apex: $(ls /system_ext/apex | tr '\n' ' ')"

# --- libsigchain -------------------------------------------------------------
say ""
say "--- libsigchain.so (нужен app_process64) ---"
for c in /apex/com.android.art/lib64/libsigchain.so \
         /system/lib64/libsigchain.so \
         /system/apex/com.android.art/lib64/libsigchain.so; do
    [ -e "$c" ] && say "FOUND: $c"
done
# поиск внутри host-art capex payload (если art — capex)
if [ -f /apex/com.android.art/lib64/libsigchain.so ]; then
    say "host art apex: OK"
else
    say "host art apex payload: проверка через mounted /apex не дала результата"
fi
for f in /apex/*/lib64/libsigchain.so; do
    [ -e "$f" ] && say "FOUND (scan): $f"
done

# --- linkerconfig ------------------------------------------------------------
say ""
say "--- host /linkerconfig ---"
ls -la /linkerconfig 2>/dev/null | head -n 10
grep -n "com.android.art" /linkerconfig/ld.config.txt 2>/dev/null | head -n 6

# --- vendor graphics libs ----------------------------------------------------
say ""
say "--- vendor graphics (EGL/GLES adreno) ---"
ls /vendor/lib64/egl 2>/dev/null | head -n 6
ls -l /vendor/lib64/libvulkan* 2>/dev/null | head -n 3

# --- fingerprint / biometrics ------------------------------------------------
# Нужно, чтобы понять, какие HAL-сервисы есть на устройстве и не остались ли
# они остановленными после сессии (30/50_return управляют ими по именам).
say ""
say "--- fingerprint / biometrics ---"
say "props:"
getprop 2>/dev/null | grep -iE "finger|biometric|goodix|fpc|silead" | head -n 30
say "init.svc:"
for s in $(getprop 2>/dev/null | grep -o 'init\.svc\.[^]]*' | sed 's/^init\.svc\.//' \
           | grep -iE 'finger|biometric|goodix|fpc|silead'); do
    say "  $s=$(getprop "init.svc.$s" 2>/dev/null)"
done
say "rc services:"
{ for f in /vendor/etc/init/*.rc /vendor/etc/init/hw/*.rc \
           /odm/etc/init/*.rc /odm/etc/init/hw/*.rc; do
      [ -f "$f" ] || continue
      awk -v F="$f" '$1 == "service" { print "  " $2 "  (" F ")" }' "$f"
  done
} | grep -iE 'finger|biometric|goodix|fpc|silead' | head -n 20
say "processes:"
ps -A -o pid,name,args 2>/dev/null | grep -iE "finger|biometric|goodix|fpc|silead" | grep -v grep
say "host data:"
ls -la /data/system/users/0/settings_fingerprint.xml /data/system/users/0/fpdata 2>/dev/null
ls -la /data/vendor/fingerprint /data/vendor/biometrics /data/vendor/fpc 2>/dev/null
say "dumpsys fingerprint:"
dumpsys fingerprint 2>/dev/null | head -n 25

# --- гостевая /data: sparse ext4 -------------------------------------------
say ""
say "--- guest userdata ---"
USERDATA_NAME=$(cat "$STAGE/data/session_userdata" 2>/dev/null)
case "$USERDATA_NAME" in userdata-lineage|userdata-evox) ;; *) USERDATA_NAME=userdata-lineage ;; esac
USERDATA="$STAGE/$USERDATA_NAME.img"
if [ -f "$USERDATA" ]; then
    ls -lh "$USERDATA" 2>/dev/null
    say "logical_size=$(stat -c%s "$USERDATA" 2>/dev/null)"
    say "allocated=$(du -h "$USERDATA" 2>/dev/null | awk '{print $1}')"
    say "dirty=$([ -f "$STAGE/${USERDATA_NAME}_dirty" ] && echo yes || echo no)"
    say "loops:"
    $BB losetup -a 2>/dev/null | grep -F "$USERDATA" | sed 's/^/  /'
    say "mount:"
    grep "$STAGE/rootfs/data" /proc/self/mountinfo 2>/dev/null | sed 's/^/  /'
else
    say "userdata отсутствует (будет создан при первом запуске)"
fi

# --- дисковое место ----------------------------------------------------------
say ""
say "--- df /data ---"
df -h /data 2>/dev/null
say ""
say "=== конец отчёта (сохранён в $OUT) ==="
