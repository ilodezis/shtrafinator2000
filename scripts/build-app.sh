#!/usr/bin/env bash
# Сборка «Штрафинатор 2000» для macOS: универсальный бинарник (arm64 + x86_64),
# бандл dist/Shtrafinator_2000.app и (с флагом --dmg) образ dist/Shtrafinator_2000_macOS.dmg.
#
#   scripts/build-app.sh                 # только .app (ad-hoc подпись, если не задан APPLE_SIGNING_IDENTITY)
#   scripts/build-app.sh --dmg           # .app и .dmg
#   scripts/build-app.sh --dmg --notarize  # подпись Developer ID + нотаризация в Apple
#   VERSION=3.0.0 scripts/build-app.sh   # версия из окружения (по умолчанию 3.0.0)
set -euo pipefail

PRODUCT="Shtrafinator"
APP_NAME="Shtrafinator_2000"
BUNDLE_ID="com.cloudpayments.shtrafinator2000"
VERSION="${VERSION:-3.0.0}"
TRIPLES=(arm64-apple-macosx14.0 x86_64-apple-macosx14.0)

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    sed -n '2,8p' "$0"
    exit 0
fi

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"

# Каждая архитектура собирается отдельно и склеивается lipo: при нескольких --arch SwiftPM
# переключается на xcbuild, который не понимает swiftLanguageMode из Package.swift.
# Новые SwiftPM кладут все триплеты в один каталог продуктов, поэтому каждый срез
# копируется сразу после сборки, пока следующая архитектура его не перезаписала.
SLICES=()
BIN_DIR=""
SLICE_DIR="$(mktemp -d)"
BIN_OUT_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$SLICE_DIR" "$BIN_OUT_DIR"
}
trap cleanup EXIT

for triple in "${TRIPLES[@]}"; do
    swift build -c release --triple "$triple" --product "$PRODUCT"
    BIN_DIR="$(swift build -c release --triple "$triple" --show-bin-path)"
    if [[ ! -x "$BIN_DIR/$PRODUCT" ]]; then
        echo "Не найден собранный бинарник: $BIN_DIR/$PRODUCT" >&2
        exit 1
    fi
    cp "$BIN_DIR/$PRODUCT" "$SLICE_DIR/$PRODUCT-${triple%%-*}"
    SLICES+=("$SLICE_DIR/$PRODUCT-${triple%%-*}")
done
BINARY="$BIN_OUT_DIR/$PRODUCT"
lipo -create "${SLICES[@]}" -output "$BINARY"
lipo -info "$BINARY"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/$PRODUCT"
mkdir -p "$APP/Contents/Frameworks"
# The SDK is a universal binary. Keep its versioned symlinks intact.
ditto "$ROOT/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" \
    "$APP/Contents/Frameworks/Sparkle.framework"
otool -L "$APP/Contents/MacOS/$PRODUCT" | grep '@rpath/Sparkle.framework/'
arches=$(lipo -archs "$APP/Contents/Frameworks/Sparkle.framework/Sparkle")
[[ " $arches " == *" arm64 "* && " $arches " == *" x86_64 "* ]]

cp "$ROOT/app.icns" "$APP/Contents/Resources/app.icns"
cp "$ROOT/Resources/template.docx" "$APP/Contents/Resources/template.docx"
cp "$ROOT/Resources/logo.png" "$APP/Contents/Resources/logo.png"

# SwiftPM кладёт ресурсы пакетов в *.bundle рядом с бинарником; их тоже нужно положить в бандл.
for bundle in "$BIN_DIR"/*.bundle; do
    [[ -e "$bundle" ]] && cp -R "$bundle" "$APP/Contents/Resources/"
done

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Штрафинатор 2000</string>
    <key>CFBundleDisplayName</key>
    <string>Штрафинатор 2000</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key>
    <string>${PRODUCT}</string>
    <key>CFBundleIconFile</key>
    <string>app</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>SUFeedURL</key>
    <string>https://github.com/ilodezis/shtrafinator2000/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key>
    <string>vlj+XZrEr0xzToRSNE0dKOA36DbBP/IrIvRM1qRGbd8=</string>
    <key>SURequireSignedFeed</key><true/>
    <key>SURequireFeedBundleIdentifier</key><true/>
    <key>SUVerifyUpdateBeforeExtraction</key><true/>
    <key>SUAllowsKeyRotationBeforeExtraction</key><false/>
    <key>SUAllowsPackageUpdates</key><false/>
    <key>SUEnableAutomaticChecks</key><false/>
    <key>SUAllowsAutomaticUpdates</key><false/>
    <key>SUEnableSystemProfiling</key><false/>
    <key>SUEnableJavaScript</key><false/>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.business</string>
    <key>NSHumanReadableCopyright</key>
    <string>CloudPayments</string>
</dict>
</plist>
EOF

if command -v plutil >/dev/null 2>&1; then
    plutil -lint "$APP/Contents/Info.plist"
fi

VERSION="$VERSION" bash scripts/package-app.sh "$@"
