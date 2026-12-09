#!/usr/bin/env bash
# Сборка «Штрафинатор 2000» для macOS: универсальный бинарник (arm64 + x86_64),
# бандл dist/Shtrafinator_2000.app и (с флагом --dmg) образ dist/Shtrafinator_2000_macOS.dmg.
#
#   scripts/build-app.sh                 # только .app (ad-hoc подпись, если не задан APPLE_SIGNING_IDENTITY)
#   scripts/build-app.sh --dmg           # .app и .dmg
#   scripts/build-app.sh --dmg --notarize  # подпись Developer ID + нотаризация в Apple
#   VERSION=2.1.0 scripts/build-app.sh   # версия из окружения (по умолчанию 2.0.0)
set -euo pipefail

PRODUCT="Shtrafinator"
APP_NAME="Shtrafinator_2000"
BUNDLE_ID="com.cloudpayments.shtrafinator2000"
VERSION="${VERSION:-2.0.0}"
TRIPLES=(arm64-apple-macosx14.0 x86_64-apple-macosx14.0)

build_dmg=false
notarize=false
for arg in "$@"; do
    case "$arg" in
        --dmg) build_dmg=true ;;
        --notarize) notarize=true ;;
        -h | --help)
            sed -n '2,8p' "$0"
            exit 0
            ;;
        *)
            echo "Неизвестный аргумент: $arg" >&2
            exit 2
            ;;
    esac
done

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
DMG_STAGE=""
NOTARY_ZIP=""
cleanup() {
    rm -rf "$SLICE_DIR" "$BIN_OUT_DIR" "$DMG_STAGE" "$NOTARY_ZIP"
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

if [[ -n "${APPLE_SIGNING_IDENTITY:-}" ]]; then
    codesign --force --deep --options runtime --timestamp --sign "$APPLE_SIGNING_IDENTITY" "$APP"
else
    # Локальная или тестовая сборка без сертификата: ad-hoc подпись.
    codesign --force --deep --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Собрано: $APP (версия $VERSION)"

notarize_item() {
    local target="$1"
    local out status id
    out="$(xcrun notarytool submit "$target" \
        --key "$APPLE_API_KEY_FILE" \
        --key-id "$APPLE_API_KEY_ID" \
        --issuer "$APPLE_API_ISSUER" \
        --wait --output-format json)"
    echo "$out"
    status="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("status",""))' "$out")"
    id="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]).get("id",""))' "$out")"
    if [[ "$status" != "Accepted" ]]; then
        [[ -n "$id" ]] && xcrun notarytool log "$id" \
            --key "$APPLE_API_KEY_FILE" \
            --key-id "$APPLE_API_KEY_ID" \
            --issuer "$APPLE_API_ISSUER" || true
        echo "Нотаризация не прошла для $target (status: $status)" >&2
        exit 1
    fi
}

if $notarize; then
    for var in APPLE_SIGNING_IDENTITY APPLE_API_KEY_FILE APPLE_API_KEY_ID APPLE_API_ISSUER; do
        if [[ -z "${!var:-}" ]]; then
            echo "Для --notarize требуется переменная $var" >&2
            exit 1
        fi
    done
    NOTARY_ZIP="$(mktemp -d)/${APP_NAME}.zip"
    ditto -c -k --keepParent "$APP" "$NOTARY_ZIP"
    notarize_item "$NOTARY_ZIP"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
fi

if $build_dmg; then
    DMG="$DIST/${APP_NAME}_macOS.dmg"
    DMG_STAGE="$(mktemp -d)"
    cp -R "$APP" "$DMG_STAGE/"
    ln -s /Applications "$DMG_STAGE/Applications"
    rm -f "$DMG"
    hdiutil create -volname "Штрафинатор 2000" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG"
    if [[ -n "${APPLE_SIGNING_IDENTITY:-}" ]]; then
        codesign --force --timestamp --sign "$APPLE_SIGNING_IDENTITY" "$DMG"
    fi
    if $notarize; then
        notarize_item "$DMG"
        xcrun stapler staple "$DMG"
        xcrun stapler validate "$DMG"
        spctl -a -t open --context context:primary-signature -v "$DMG"
    fi
    echo "Собрано: $DMG"
fi
