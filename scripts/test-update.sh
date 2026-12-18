#!/usr/bin/env bash
# Exercise release packaging with an ephemeral seed, never the real signing key.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export SIGN_UPDATE="$PWD/.build/artifacts/sparkle/Sparkle/bin/sign_update"
mkdir -p "$tmp"/{dist,scripts,Resources}
cp scripts/make-update.sh "$tmp/scripts/"
cp Resources/release-notes.txt "$tmp/Resources/"
app=dist/Shtrafinator_2000.app
codesign --verify --strict --deep "$app"
ditto "$app" "$tmp/$app"
cd "$tmp"
plist="$app/Contents/Info.plist"
read_value() { plutil -extract "$1" raw "$plist"; }
[[ $(read_value SUFeedURL) == https://github.com/ilodezis/shtrafinator2000/releases/latest/download/appcast.xml ]]
[[ $(read_value SURequireSignedFeed) == true && $(read_value SUVerifyUpdateBeforeExtraction) == true ]]
[[ $(read_value SURequireFeedBundleIdentifier) == true && $(read_value SUAllowsKeyRotationBeforeExtraction) == false ]]
export VERSION=$(read_value CFBundleVersion)
export SPARKLE_PRIVATE_KEY=$(openssl rand -base64 32)
if bash scripts/make-update.sh 2>/dev/null; then echo "Accepted foreign signing key"; exit 1; fi
pub=$(swift -e '
import CryptoKit
import Foundation
let seed = Data(base64Encoded: ProcessInfo.processInfo.environment["SPARKLE_PRIVATE_KEY"]!)!
print(try Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey.rawRepresentation.base64EncodedString())
')
plutil -replace SUPublicEDKey -string "$pub" "$plist"
bash scripts/make-update.sh
feed=dist/appcast.xml
archive="dist/Shtrafinator_2000_$VERSION.zip"
query() { xmllint --xpath "string($1)" "$feed"; }
[[ $(query '//*[local-name()="version"]') == "$VERSION" ]]
[[ $(query '//enclosure/@url') == "https://github.com/ilodezis/shtrafinator2000/releases/download/v$VERSION/${archive##*/}" ]]
[[ $(query '//enclosure/@length') == $(stat -f %z "$archive") ]]
signature=$(query '//enclosure/@*[local-name()="edSignature"]')
verify() { printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$SIGN_UPDATE" --ed-key-file - --verify "$@"; }
verify "$archive" "$signature"
verify "$feed"
printf x >> "$archive"
sed -i '' 's/<sparkle:version>/<sparkle:version>99./' "$feed"
if verify "$archive" "$signature" 2>/dev/null || verify "$feed" 2>/dev/null; then
    echo "Accepted a modified update"
    exit 1
fi
echo "Sparkle signing and tamper checks passed"
