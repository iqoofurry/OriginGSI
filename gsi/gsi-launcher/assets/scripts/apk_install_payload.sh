#!/system/bin/sh
# =====================================================================
# apk_install_payload.sh — root-часть установки payload APK.
# Запускается приложением: su -c 'sh apk_install_payload.sh <cacheDir>'
#
# Берёт файлы из кэша приложения, раскладывает в /data/local/tmp/z9_stage
# и сверяет sha256 по списку payload.list (сгенерирован приложением).
# =====================================================================
STAGE="/data/local/tmp/z9_stage"
SRC="$1"

[ -n "$SRC" ] || { echo "FATAL: нет cacheDir"; exit 2; }
[ -d "$SRC" ] || { echo "FATAL: нет $SRC"; exit 2; }
[ "$(id -u)" = "0" ] || { echo "FATAL: нужен root"; exit 3; }
[ -f "$SRC/payload.list" ] || { echo "FATAL: нет payload.list"; exit 4; }

mkdir -p "$STAGE/data" "$STAGE/lib" || exit 5

# --- migration: single-image layout (<= 1.8.x) -> images/<id>/ ----------
if [ -f "$STAGE/system.raw" ] && [ ! -f "$STAGE/images/lineage-vanilla/system.raw" ]; then
    mkdir -p "$STAGE/images/lineage-vanilla" || exit 5
    mv -f "$STAGE/system.raw" "$STAGE/images/lineage-vanilla/system.raw" || exit 5
    [ ! -f "$STAGE/.image_verified" ] || \
        mv -f "$STAGE/.image_verified" "$STAGE/images/lineage-vanilla/.image_verified" || exit 5
    echo "migrated system.raw -> images/lineage-vanilla"
fi
if [ -f "$STAGE/userdata.img" ] && [ ! -f "$STAGE/userdata-lineage.img" ]; then
    mv -f "$STAGE/userdata.img" "$STAGE/userdata-lineage.img" || exit 5
    echo "migrated userdata.img -> userdata-lineage.img"
fi
if [ -f "$STAGE/userdata_dirty" ] && [ ! -f "$STAGE/userdata-lineage_dirty" ]; then
    mv -f "$STAGE/userdata_dirty" "$STAGE/userdata-lineage_dirty" || true
fi
[ -f "$STAGE/active_system" ] || printf 'lineage-vanilla\n' > "$STAGE/active_system"
[ -f "$STAGE/active_userdata" ] || printf 'userdata-lineage\n' > "$STAGE/active_userdata"

while IFS='|' read -r dest src sha mode; do
    [ -n "$dest" ] || continue
    case "$dest" in
        /*|*..*) echo "FATAL: недопустимый путь: $dest"; exit 6 ;;
    esac
    [ -f "$SRC/$src" ] || { echo "FATAL: нет $src"; exit 7; }

    ddir=$(dirname "$STAGE/$dest")
    mkdir -p "$ddir" || exit 8
    cp -f "$SRC/$src" "$STAGE/$dest" || { echo "FATAL: cp $dest"; exit 9; }
    chmod "$mode" "$STAGE/$dest" 2>/dev/null || chmod 644 "$STAGE/$dest" 2>/dev/null || true

    got=$(sha256sum "$STAGE/$dest" 2>/dev/null | cut -d' ' -f1)
    if [ "$got" != "$sha" ]; then
        echo "FATAL: sha256 $dest: got=$got want=$sha"
        rm -f "$STAGE/$dest"
        exit 10
    fi
    echo "ok $dest"
done < "$SRC/payload.list"

echo "INSTALL_OK"
