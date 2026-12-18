#!/usr/bin/env bash
# Sign both the version metadata and the exact archive served by GitHub Releases.
set -euo pipefail
cd "$(dirname "$0")/.."
app=dist/Shtrafinator_2000.app
plist="$app/Contents/Info.plist"
tool="${SIGN_UPDATE:-.build/artifacts/sparkle/Sparkle/bin/sign_update}"
version="${VERSION:?Missing VERSION}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "$(plutil -extract CFBundleShortVersionString raw "$plist")" == "$version" ]]
[[ "$(plutil -extract CFBundleVersion raw "$plist")" == "$version" ]]
bundle=$(plutil -extract CFBundleIdentifier raw "$plist")
[[ "$bundle" == com.cloudpayments.shtrafinator2000 ]]
public_key=$(plutil -extract SUPublicEDKey raw "$plist")
: "${SPARKLE_PRIVATE_KEY:?Missing update signing key}"
# The seed stays on stdin, never in a process argument or the release directory.
unset_key="$SPARKLE_PRIVATE_KEY"
unset SPARKLE_PRIVATE_KEY
actual=$(printf '%s' "$unset_key" | swift -e '
import CryptoKit
import Foundation
let seed = Data(base64Encoded: readLine() ?? "") ?? Data()
let key = try Curve25519.Signing.PrivateKey(rawRepresentation: seed)
print(key.publicKey.rawRepresentation.base64EncodedString())
')
[[ "$public_key" == "$actual" ]] || { echo "Unexpected Sparkle signing key" >&2; exit 1; }
sign_update() { printf '%s\n' "$unset_key" | "$tool" --ed-key-file - "$@"; }

name="Shtrafinator_2000_$version.zip"
archive="dist/$name"
feed=dist/appcast.xml
ditto -c -k --keepParent "$app" "$archive"
signature=$(sign_update -p "$archive")
sign_update --verify "$archive" "$signature"
length=$(stat -f %z "$archive")
url="https://github.com/ilodezis/shtrafinator2000/releases/download/v$version/$name"
cat > "$feed" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
  <title>Штрафинатор 2000</title>
  <sparkle:bundleIdentifier>$bundle</sparkle:bundleIdentifier>
  <item>
    <title>Штрафинатор 2000 $version</title>
    <description sparkle:format="plain-text"><![CDATA[$(cat Resources/release-notes.txt)]]></description>
    <sparkle:version>$version</sparkle:version>
    <sparkle:shortVersionString>$version</sparkle:shortVersionString>
    <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
    <enclosure url="$url" length="$length" type="application/octet-stream" sparkle:edSignature="$signature"/>
  </item>
</channel>
</rss>
EOF
xmllint --noout "$feed"
sign_update "$feed"
sign_update --verify "$feed"
