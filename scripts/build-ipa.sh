#!/bin/bash
# Build an unsigned device IPA for subsequent signing with Sideloadly.
set -euo pipefail
cd "$(dirname "$0")/.."
dest="$PWD/build"
mkdir -p "$dest"
stage="$(mktemp -d "$dest/package.XXXXXXXX")"
trap 'rm -rf -- "$stage"' EXIT

settings=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
if [[ -n "${LISTAY_BUNDLE_ID:-}" ]]; then
  if ! [[ "$LISTAY_BUNDLE_ID" =~ ^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$ ]]; then
    echo "Expected a reverse-DNS bundle identifier." >&2
    exit 2
  fi
  settings+=("PRODUCT_BUNDLE_IDENTIFIER=$LISTAY_BUNDLE_ID")
fi

xcodebuild -project Listay.xcodeproj -scheme Listay -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath "$dest/DerivedData" \
  "${settings[@]}" build
app="$dest/DerivedData/Build/Products/Release-iphoneos/Listay.app"
test -x "$app/Listay"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Info.plist")"
identifier="$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
test "$(plutil -extract CFBundleSupportedPlatforms.0 raw "$app/Info.plist")" = iPhoneOS
[[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]]
mkdir -p "$stage/Payload"
ditto --norsrc "$app" "$stage/Payload/Listay.app"
(cd "$stage" && /usr/bin/zip -qrX "Listay-$version.ipa" Payload)
/usr/bin/unzip -tq "$stage/Listay-$version.ipa"
mv "$stage/Listay-$version.ipa" "$dest/Listay-$version.ipa"
printf '\nUnsigned IPA  %s/Listay-%s.ipa\nBundle ID     %s\n' "$dest" "$version" "$identifier"
