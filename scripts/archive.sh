#!/usr/bin/env bash
# Archives Smart Teleprompter and exports an App Store Connect .ipa to build/export.
# It never uploads: ExportOptions.plist uses destination "export", and this script
# refuses to run if that changes. Uploading to TestFlight is a separate, human step.
#
# Usage (on a Mac with Xcode 16+ and a signing team):
#   DEVELOPMENT_TEAM=ABCDE12345 scripts/archive.sh [build-number]
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ "$(/usr/libexec/PlistBuddy -c 'Print :destination' ExportOptions.plist)" != "export" ]]; then
  echo "ExportOptions.plist must keep destination=export. This script does not upload." >&2
  exit 1
fi
: "${DEVELOPMENT_TEAM:?Set DEVELOPMENT_TEAM to your Apple team id}"

BUILD_NUMBER="${1:-$(date +%Y%m%d%H%M)}"
ARCHIVE="build/SmartTeleprompter.xcarchive"

xcodebuild \
  -project SmartTeleprompter.xcodeproj \
  -scheme SmartTeleprompter \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" \
  archive

xcodebuild \
  -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportOptionsPlist ExportOptions.plist \
  -exportPath build/export \
  -allowProvisioningUpdates

echo "Exported build $BUILD_NUMBER to build/export. Not uploaded."
