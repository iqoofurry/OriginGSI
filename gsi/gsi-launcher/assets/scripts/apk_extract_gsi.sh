#!/system/bin/sh
# =====================================================================
# apk_extract_gsi.sh — root-часть распаковки GSI.
# su -c 'sh apk_extract_gsi.sh <archive> <archive_sha256> <image_sha256> \
#        <image_size> <image_name> <target_dir>'
#
# Потоково распаковывает 7z/xz (7zz e -so) сразу в <target>/system.raw.part,
# чтобы не держать архив и образ одновременно. Затем проверяет размер,
# sha256 и ext4 magic по offset 0x438, и только после этого переименовывает
# в <target>/system.raw (атомарная замена образа выбранной системы).
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
ARCHIVE="$1"
ASHA="$2"
ISHA="$3"
ISIZE="$4"
IMGNAME="$5"
TARGET="$6"
BB=$(which busybox 2>/dev/null || echo "/data/adb/ksu/bin/busybox")
[ -x "$BB" ] || BB=$(find /data/adb /system -name busybox -type f 2>/dev/null | head -n 1)

[ "$(id -u)" = "0" ] || { echo "FATAL: нужен root"; exit 2; }
[ -f "$ARCHIVE" ] || { echo "FATAL: нет архива $ARCHIVE"; exit 3; }
[ -x "$STAGE/7zz" ] || { echo "FATAL: нет 7zz (сначала установи payload)"; exit 4; }
[ -n "$ASHA" ] && [ -n "$ISHA" ] && [ -n "$ISIZE" ] && [ -n "$IMGNAME" ] || \
    { echo "FATAL: не заданы пины"; exit 5; }
case "$TARGET" in
    "$STAGE"/images/*) ;;
    *) echo "FATAL: target должен быть внутри $STAGE/images"; exit 6 ;;
esac

echo "=== verify archive sha256 ==="
echo "$ASHA  $ARCHIVE" | sha256sum -c - || { echo "FATAL: sha256 архива"; exit 7; }

mkdir -p "$TARGET" || exit 8
PART="$TARGET/system.raw.part"
rm -f "$PART"

echo "=== extract: $IMGNAME (stream) ==="
# Формат определяем по содержимому, а не по имени файла: в кэше приложения
# любой архив называется gsi-<id>.7z, хотя EvoX приходит как .img.xz.
# Если передать имя файла xz-потоку, 7zz молча выдаёт 0 байт и rc=0 —
# именно это давало «код 10» (размер не совпал) на Evolution X.
MAGIC=$($BB dd if="$ARCHIVE" bs=1 count=6 2>/dev/null \
        | $BB od -An -tx1 2>/dev/null | $BB tr -d ' \n')
case "$MAGIC" in
    fd377a585a00*|5d0000*)
        LD_LIBRARY_PATH="$STAGE/lib" "$STAGE/7zz" e -so "$ARCHIVE" > "$PART"
        ;;
    *)
        LD_LIBRARY_PATH="$STAGE/lib" "$STAGE/7zz" e -so "$ARCHIVE" "$IMGNAME" > "$PART"
        ;;
esac
rc=$?
# Страховка: если поток отдал пусто, пробуем вытащить первый файл без имени.
if [ "$rc" = "0" ] && [ ! -s "$PART" ]; then
    echo "=== retry: извлекаю первый файл без имени ==="
    LD_LIBRARY_PATH="$STAGE/lib" "$STAGE/7zz" e -so "$ARCHIVE" > "$PART"
    rc=$?
fi
if [ "$rc" != "0" ]; then
    echo "FATAL: 7zz rc=$rc"
    rm -f "$PART"
    exit 9
fi

echo "=== verify image size ==="
GOT=$(stat -c%s "$PART" 2>/dev/null)
if [ "$GOT" != "$ISIZE" ]; then
    echo "FATAL: размер образа $GOT != $ISIZE"
    rm -f "$PART"
    exit 10
fi

echo "=== verify image sha256 ==="
echo "$ISHA  $PART" | sha256sum -c - || { echo "FATAL: sha256 образа"; rm -f "$PART"; exit 11; }

echo "=== verify ext4 magic @0x438 ==="
MAGIC=$($BB dd if="$PART" bs=1 skip=1080 count=2 2>/dev/null | $BB od -An -tx1 | $BB tr -d ' \n')
if [ "$MAGIC" != "53ef" ]; then
    echo "FATAL: ext4 magic=$MAGIC (ожидалось 53ef)"
    rm -f "$PART"
    exit 12
fi

mv -f "$PART" "$TARGET/system.raw" || { echo "FATAL: mv"; exit 13; }
printf '%s\n' "$ISHA" > "$TARGET/.image_verified"
echo "EXTRACT_OK"
