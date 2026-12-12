#!/usr/bin/env bash
# =====================================================================
# build_apk.sh — сборка OriginGSI без Gradle.
# aapt2 -> javac -> d8 -> zipalign -> apksigner (как OneLineage).
#
# Использование:
#   ./build_apk.sh
# Переменные: SDK=/path/to/android-sdk (по умолчанию tools/sdk).
# =====================================================================
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

SDK="${SDK:-$HERE/../tools/sdk}"
BT="$SDK/build-tools/34.0.0"
PLATFORM="$SDK/platforms/android-34/android.jar"

command -v sha256sum >/dev/null || { echo "нет sha256sum"; exit 1; }
command -v zip >/dev/null || { echo "нет zip"; exit 1; }

[ -x "$BT/aapt2" ] || { echo "нет aapt2: $BT/aapt2"; exit 1; }
[ -f "$PLATFORM" ] || { echo "нет android.jar: $PLATFORM"; exit 1; }

# ---------------------------------------------------------------- pins
GSI_VERSION="20260524"
GSI_URL="https://downloads.sourceforge.net/project/misterztr-gsi/LineageOS/Android%2016/LineageOS-23.2-20260524-VANILLA-EXT4-GSI.7z?use_mirror=autoselect"
ARCHIVE_SHA="4eba20225472917923c4ba6f2367ba99babcd4c847b03ddd97c315745c54c2da"
ARCHIVE_SIZE="922022276"
IMAGE_NAME="LineageOS-23.2-20260524-VANILLA-EXT4-GSI.img"
IMAGE_SHA="7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff"
IMAGE_SIZE="2733260800"

# ---------------------------------------------------------------- payload
echo "=== payload.list / gsi.json ==="
: > assets/payload.list
while IFS='|' read -r dest asset mode; do
    [ -n "${dest:-}" ] || continue
    case "$dest" in \#*) continue ;; esac
    [ -f "assets/$asset" ] || { echo "нет assets/$asset"; exit 1; }
    sha=$(sha256sum "assets/$asset" | cut -d' ' -f1)
    printf '%s|%s|%s|%s\n' "$dest" "$asset" "$sha" "$mode" >> assets/payload.list
done < payload.map

cat > assets/gsi.json <<EOF
{
  "version": "$GSI_VERSION",
  "url": "$GSI_URL",
  "archive_sha256": "$ARCHIVE_SHA",
  "archive_size": $ARCHIVE_SIZE,
  "image_name": "$IMAGE_NAME",
  "image_sha256": "$IMAGE_SHA",
  "image_size": $IMAGE_SIZE
}
EOF

# ---------------------------------------------------------------- build dir
rm -rf build
mkdir -p build/gen build/classes build/dex
rm -f dist/*.apk 2>/dev/null || true
mkdir -p dist

echo "=== aapt2 compile ==="
"$BT/aapt2" compile --dir res -o build/res.zip

echo "=== aapt2 link ==="
"$BT/aapt2" link \
    -o build/app.unaligned.apk \
    -I "$PLATFORM" \
    --manifest AndroidManifest.xml \
    -A assets \
    --java build/gen \
    --min-sdk-version 26 \
    --target-sdk-version 34 \
    --version-code 34 \
    --version-name 1.7.8 \
    build/res.zip

echo "=== javac ==="
find src build/gen -name '*.java' > build/sources.txt
javac -source 1.8 -target 1.8 -encoding UTF-8 \
    -classpath "$PLATFORM" \
    -d build/classes \
    @build/sources.txt

echo "=== d8 ==="
find build/classes -name '*.class' > build/classes.txt
"$BT/d8" --release --min-api 26 --lib "$PLATFORM" \
    --output build/dex \
    @build/classes.txt

echo "=== package ==="
(cd build && zip -q -j app.unaligned.apk dex/classes.dex)

echo "=== zipalign ==="
"$BT/zipalign" -f -p 4 build/app.unaligned.apk build/app.aligned.apk

echo "=== sign ==="
KS="$HERE/.debug.keystore"
if [ ! -f "$KS" ]; then
    keytool -genkeypair -keystore "$KS" -storepass android -keypass android \
        -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
        -dname "CN=Android Debug,O=Android,C=US" >/dev/null 2>&1
fi
"$BT/apksigner" sign \
    --ks "$KS" --ks-pass pass:android --key-pass pass:android \
    --ks-key-alias androiddebugkey \
    --out dist/z9-gsi-launcher.apk \
    build/app.aligned.apk

"$BT/apksigner" verify --print-certs dist/z9-gsi-launcher.apk | head -5

echo
echo "=== ГОТОВО ==="
ls -lh dist/z9-gsi-launcher.apk
sha256sum dist/z9-gsi-launcher.apk
echo "payload файлов: $(wc -l < assets/payload.list)"
echo "APK: $HERE/dist/z9-gsi-launcher.apk"
