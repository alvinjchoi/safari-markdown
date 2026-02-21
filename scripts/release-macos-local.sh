#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <version> [team_id]" >&2
  echo "Example: $0 1.0.0 ABCD123456" >&2
  exit 1
fi

VERSION="$1"
TEAM_ID="${2:-}"

PROJECT="Safari Markdown/Safari Markdown.xcodeproj"
SCHEME="Safari Markdown (macOS)"
CONFIG="Release"
BUILD_DIR="$(pwd)/build"
ARCHIVE_PATH="$BUILD_DIR/SafariMarkdown.xcarchive"
EXPORT_PATH="$BUILD_DIR/export"
APP_PATH="$EXPORT_PATH/Safari Markdown.app"
ZIP_UNSIGNED="$BUILD_DIR/Safari-Markdown-${VERSION}-unsigned.zip"
ZIP_FINAL="$BUILD_DIR/Safari-Markdown-${VERSION}-macOS.zip"

: "${DEVELOPER_ID_APPLICATION:?Set DEVELOPER_ID_APPLICATION (e.g. 'Developer ID Application: Name (TEAMID)')}"
: "${APPLE_ID:?Set APPLE_ID}"
: "${APPLE_APP_SPECIFIC_PASSWORD:?Set APPLE_APP_SPECIFIC_PASSWORD}"

if [[ -z "$TEAM_ID" ]]; then
  if [[ -n "${APPLE_TEAM_ID:-}" ]]; then
    TEAM_ID="$APPLE_TEAM_ID"
  else
    echo "Missing team ID. Pass as arg2 or set APPLE_TEAM_ID." >&2
    exit 1
  fi
fi

mkdir -p "$BUILD_DIR"
rm -rf "$ARCHIVE_PATH" "$EXPORT_PATH" "$ZIP_UNSIGNED" "$ZIP_FINAL"

EXPORT_OPTS="$BUILD_DIR/ExportOptions.plist"
cat > "$EXPORT_OPTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>developer-id</string>
  <key>destination</key>
  <string>export</string>
  <key>signingStyle</key>
  <string>manual</string>
  <key>stripSwiftSymbols</key>
  <true/>
</dict>
</plist>
PLIST

echo "[1/5] Archiving"
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration "$CONFIG" \
  -archivePath "$ARCHIVE_PATH" \
  clean archive \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$DEVELOPER_ID_APPLICATION"

echo "[2/5] Exporting app"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE_PATH" \
  -exportPath "$EXPORT_PATH" \
  -exportOptionsPlist "$EXPORT_OPTS"

echo "[3/5] Creating unsigned zip"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_UNSIGNED"

echo "[4/5] Notarizing zip"
xcrun notarytool submit "$ZIP_UNSIGNED" \
  --apple-id "$APPLE_ID" \
  --password "$APPLE_APP_SPECIFIC_PASSWORD" \
  --team-id "$TEAM_ID" \
  --wait

echo "[5/5] Stapling + creating final zip"
xcrun stapler staple "$APP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_FINAL"

echo

echo "Done. Distribution artifact:"
echo "  $ZIP_FINAL"

echo "Verify notarization:"
echo "  spctl -a -vv \"$APP_PATH\""
