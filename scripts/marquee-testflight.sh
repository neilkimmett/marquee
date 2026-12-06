#!/bin/bash
# Archives Marquee and uploads it to App Store Connect for TestFlight.
#
# Usage: scripts/marquee-testflight.sh [tvos|ios|all] [build number]
#   platform defaults to all, build number to a timestamp
#
# Needs Xcode signed in to the team below, and TailnetKit's TailscaleKit.xcframework
# (sh ../pantry/ios/TailnetKit/scripts/build-tailscalekit.sh). Archives are built unsigned and signed for distribution
# on export, because development signing needs a device registered with the team and
# App Store signing does not.
set -euo pipefail

TEAM=ZRBRMNV4P2
PLATFORMS=${1:-all}
BUILD=${2:-$(date +%y%m%d%H%M)}
WORK=$(mktemp -d)

export DEVELOPER_DIR=${DEVELOPER_DIR:-$(ls -d /Applications/Xcode*.app | grep -v Xcodes.app | sort | tail -1)/Contents/Developer}

cd "$(dirname "$0")/.."

cat > "$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>upload</string>
	<key>teamID</key><string>$TEAM</string>
	<key>signingStyle</key><string>automatic</string>
	<key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST

upload() {
  local destination=$1 platform=$2
  local archive="$WORK/Marquee-$platform.xcarchive"

  echo "Archiving Marquee for $platform, build ${BUILD}…"
  xcodebuild archive -project Ruddarr.xcodeproj -scheme Marquee -configuration Release \
    -destination "generic/platform=$destination" -archivePath "$archive" -derivedDataPath "$WORK/dd" \
    -skipPackagePluginValidation -skipMacroValidation -quiet \
    CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$BUILD"

  echo "Uploading ${platform}…"
  xcodebuild -exportArchive -archivePath "$archive" -exportPath "$WORK/upload-$platform" \
    -exportOptionsPlist "$WORK/ExportOptions.plist" -allowProvisioningUpdates
}

case "$PLATFORMS" in
  tvos) upload tvOS tvos ;;
  ios) upload iOS ios ;;
  all) upload tvOS tvos; upload iOS ios ;;
  *) echo "usage: $0 [tvos|ios|all] [build number]" >&2; exit 64 ;;
esac

echo "Uploaded build $BUILD. It appears in TestFlight once App Store Connect has processed it."
