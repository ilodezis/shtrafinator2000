#!/usr/bin/env bash
# Package an existing universal bundle without running SwiftPM or executing the app.
set -euo pipefail
APP_NAME=Shtrafinator_2000
VERSION="${VERSION:-3.0.0}"
build_dmg=false
notarize=false
for arg in "$@"; do
    case "$arg" in
        --dmg) build_dmg=true ;;
        --notarize) notarize=true ;;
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

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
[[ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" == "$VERSION" ]]
[[ "$(plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist")" == "$VERSION" ]]
arches=$(lipo -archs "$APP/Contents/MacOS/Shtrafinator")
[[ " $arches " == *" arm64 "* && " $arches " == *" x86_64 "* ]]

sign() {
    if [[ -n "${APPLE_SIGNING_IDENTITY:-}" ]]; then
        codesign --force --options runtime --timestamp --sign "$APPLE_SIGNING_IDENTITY" "$1"
    else
        codesign --force --sign - "$1"
    fi
}

# Re-sign nested executables inside out so library validation works with the app's team.
framework="$APP/Contents/Frameworks/Sparkle.framework"
for component in XPCServices/Downloader.xpc XPCServices/Installer.xpc Autoupdate Updater.app; do
    sign "$framework/Versions/B/$component"
done
sign "$framework"
sign "$APP"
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
    NOTARY_ZIP="$stage/$APP_NAME.zip"
    ditto -c -k --keepParent "$APP" "$NOTARY_ZIP"
    notarize_item "$NOTARY_ZIP"
    xcrun stapler staple "$APP"
    xcrun stapler validate "$APP"
fi

if $build_dmg; then
    DMG="$DIST/${APP_NAME}_macOS.dmg"
    DMG_STAGE="$stage/image"
    mkdir "$DMG_STAGE"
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
