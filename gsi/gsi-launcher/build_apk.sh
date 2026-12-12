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
# LineageOS Vanilla
LV_URL="https://downloads.sourceforge.net/project/misterztr-gsi/LineageOS/Android%2016/LineageOS-23.2-20260524-VANILLA-EXT4-GSI.7z?use_mirror=autoselect"
LV_ASHA="4eba20225472917923c4ba6f2367ba99babcd4c847b03ddd97c315745c54c2da"
LV_ASIZE="922022276"
LV_INAME="LineageOS-23.2-20260524-VANILLA-EXT4-GSI.img"
LV_ISHA="7b9ba62e8b48b6e40432be949ae0858a8971175c79502550e74691222d3889ff"
LV_ISIZE="2733260800"
# LineageOS GApps
LG_URL="https://downloads.sourceforge.net/project/misterztr-gsi/LineageOS/Android%2016/LineageOS-23.2-20260524-GAPPS-EXT4-GSI.7z?use_mirror=autoselect"
LG_ASHA="22b3c069445cc3d54819361a1636f7b27ff455dc547f300b868cecddb1b2e22d"
LG_ASIZE="1167859370"
LG_INAME="LineageOS-23.2-20260524-GAPPS-EXT4-GSI.img"
LG_ISHA="321ff2fc3a498109bec94a38b515f3c709cc1534320c897cddb587f6aa4303d4"
LG_ISIZE="3446353920"
# Evolution X 12.4 (Android 17, arm64 GSI, Doze-off/EvoX_treble)
EV_URL="https://github.com/Doze-off/EvoX_treble/releases/download/2026-12-01/Evox-12.4-GSI_treble_arm64-ab-VANILLA-Official-20261201.img.xz"
EV_ASHA="897cd88fcf1aed1d91f0c0210ffc883e429076fa876637a9ad9aaf4ccea9705e"
EV_ASIZE="1030358452"
EV_INAME="Evox-12.4-GSI_treble_arm64-ab-VANILLA-Official-20261201.img"
EV_ISHA="e5a0b0c167e3bcbfda2b184a837ac5549145e24661cc87d36a487dee3fcc7993"
EV_ISIZE="3352383488"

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
  "systems": [
    {
      "id": "lineage-vanilla",
      "name": "LineageOS 23.2",
      "variant": "Vanilla",
      "badge": "Android 16 • ARM64",
      "chip1": "EXT4",
      "chip2": "SourceForge",
      "accent": "#167C80",
      "experimental": false,
      "url": "$LV_URL",
      "archive_sha256": "$LV_ASHA",
      "archive_size": $LV_ASIZE,
      "image_name": "$LV_INAME",
      "image_sha256": "$LV_ISHA",
      "image_size": $LV_ISIZE
    },
    {
      "id": "lineage-gapps",
      "name": "LineageOS 23.2",
      "variant": "GApps",
      "badge": "Android 16 • ARM64",
      "chip1": "EXT4",
      "chip2": "SourceForge",
      "accent": "#2563EB",
      "experimental": false,
      "url": "$LG_URL",
      "archive_sha256": "$LG_ASHA",
      "archive_size": $LG_ASIZE,
      "image_name": "$LG_INAME",
      "image_sha256": "$LG_ISHA",
      "image_size": $LG_ISIZE
    },
    {
      "id": "evox",
      "name": "Evolution X",
      "variant": "12.4",
      "badge": "Android 17 • ARM64",
      "chip1": "EXT4",
      "chip2": "GitHub",
      "accent": "#7C3AED",
      "experimental": true,
      "url": "$EV_URL",
      "archive_sha256": "$EV_ASHA",
      "archive_size": $EV_ASIZE,
      "image_name": "$EV_INAME",
      "image_sha256": "$EV_ISHA",
      "image_size": $EV_ISIZE
    }
  ]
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
    --version-code 35 \
    --version-name 1.9.0 \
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
