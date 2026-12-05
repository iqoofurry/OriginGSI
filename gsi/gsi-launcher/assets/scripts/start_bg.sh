#!/system/bin/sh
# =====================================================================
# start_bg.sh — фоновый запуск сессии, переживающий обрыв ADB.
#
# Зачем отдельный файл: setsid должен применяться к 30_takeover.sh, а НЕ к
# `unshare` внутри него. Если setsid навесить на unshare, процесс в контейнере
# становится лидером сессии, и ZygoteInit.main падает на Os.setpgid(0,0)
# (EPERM) ещё до try/catch — процесс молча выходит с кодом 0 (случай 02.12).
#
# Здесь 30_takeover.sh — лидер сессии, а unshare/zygote — его потомки
# (не лидеры), поэтому setpgid(0,0) у зиготы проходит.
# =====================================================================
cd /data/local/tmp/z9_stage || exit 1
: > data/run.log
AUTO_RETURN_SEC="${AUTO_RETURN_SEC:-0}" exec sh 30_takeover.sh >> data/run.log 2>&1
