#!/bin/zsh
# Build a notarized, stapled LayoutFlip disk image for a GitHub release.
#
# Usage: scripts/release.sh
# Env:   NOTARY_PROFILE  notarytool keychain profile (default: layoutflip-notary)
#        OUTPUT_DIR      where artifacts go (default: build/release)
#
# Version and build number come from Configuration/Base.xcconfig.
set -euo pipefail

ROOT="${0:A:h:h}"
cd "$ROOT"

TEAM_ID="4WYV4L7JJ8"
SCHEME="LayoutFlip"
APP_NAME="LayoutFlip"
NOTARY_PROFILE="${NOTARY_PROFILE:-layoutflip-notary}"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT/build/release}"

xcconfig_value() {
  sed -n "s/^$1[[:space:]]*=[[:space:]]*//p" Configuration/Base.xcconfig | head -1
}
VERSION="$(xcconfig_value MARKETING_VERSION)"
BUILD="$(xcconfig_value CURRENT_PROJECT_VERSION)"
[[ -n "$VERSION" && -n "$BUILD" ]] || { echo "error: version not found in Configuration/Base.xcconfig" >&2; exit 1; }

if [[ -n "$(git status --porcelain)" ]]; then
  echo "error: working tree is not clean; release from a committed state" >&2
  exit 1
fi

security find-identity -v -p codesigning | grep -q "Developer ID Application: .*($TEAM_ID)" || {
  echo "error: no local 'Developer ID Application ($TEAM_ID)' identity in the keychain" >&2
  exit 1
}

ARCHIVE="$OUTPUT_DIR/$APP_NAME.xcarchive"
EXPORT_DIR="$OUTPUT_DIR/export"
APP="$EXPORT_DIR/$APP_NAME.app"
DMG="$OUTPUT_DIR/$APP_NAME-$VERSION.dmg"

echo "==> LayoutFlip $VERSION ($BUILD) from $(git rev-parse --short HEAD)"
rm -rf "$OUTPUT_DIR"
mkdir -p "$OUTPUT_DIR"

echo "==> Archive"
xcodebuild -project "$APP_NAME.xcodeproj" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" archive -quiet

# Manual signing with the local certificate: Xcode's cloud signing returned
# invalid signatures for this app on 2026-12-03.
echo "==> Export with Developer ID"
cat > "$OUTPUT_DIR/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>manual</string>
  <key>signingCertificate</key><string>Developer ID Application</string>
  <key>destination</key><string>export</string>
</dict></plist>
EOF
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$OUTPUT_DIR/ExportOptions.plist" -quiet

notarize() {
  echo "==> Notarize $(basename "$1")"
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

# Staple the app itself too, so a copy dragged out of the disk image
# passes Gatekeeper offline.
APP_ZIP="$OUTPUT_DIR/$APP_NAME-notarize.zip"
ditto -c -k --keepParent "$APP" "$APP_ZIP"
notarize "$APP_ZIP"
xcrun stapler staple "$APP"
rm "$APP_ZIP"

echo "==> Disk image"
STAGING="$OUTPUT_DIR/dmg"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "$APP_NAME $VERSION" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG" -quiet
rm -rf "$STAGING"
codesign --sign "Developer ID Application" --timestamp "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"

echo "==> Verify"
xcrun stapler validate "$APP"
xcrun stapler validate "$DMG"
spctl -a -vv -t execute "$APP"
spctl -a -vv -t open --context context:primary-signature "$DMG"

(cd "$OUTPUT_DIR" && shasum -a 256 "${DMG:t}" | tee "${DMG:t}.sha256")
echo "==> Done: $DMG"
