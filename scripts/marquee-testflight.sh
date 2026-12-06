#!/bin/sh
# Archives Marquee for tvOS and uploads it to App Store Connect for TestFlight.
#
# Usage: scripts/marquee-testflight.sh [build number]   (defaults to a timestamp)
#
# Needs Xcode signed in to the team below. The archive is built unsigned and signed for
# distribution on export, because development signing needs an Apple TV registered with
# the team and App Store signing does not.
set -eu

TEAM=ZRBRMNV4P2
BUILD=${1:-$(date +%y%m%d%H%M)}
WORK=$(mktemp -d)
ARCHIVE="$WORK/Marquee.xcarchive"

export DEVELOPER_DIR=${DEVELOPER_DIR:-$(ls -d /Applications/Xcode*.app | grep -v Xcodes.app | sort | tail -1)/Contents/Developer}

cd "$(dirname "$0")/.."

echo "Archiving Marquee build $BUILD…"
xcodebuild archive -project Ruddarr.xcodeproj -scheme Marquee -configuration Release \
  -destination 'generic/platform=tvOS' -archivePath "$ARCHIVE" -derivedDataPath "$WORK/dd" \
  -skipPackagePluginValidation -skipMacroValidation -quiet \
  CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$BUILD"

# Without signing at build time, Sentry's linker signature names it "Sentry" instead of its
# bundle identifier, and App Store Connect rejects the re-signed framework for the mismatch.
codesign -f -s - -i io.sentry.Sentry "$ARCHIVE/Products/Applications/Marquee.app/Frameworks/Sentry.framework"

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

echo "Uploading…"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$WORK/upload" \
  -exportOptionsPlist "$WORK/ExportOptions.plist" -allowProvisioningUpdates

echo "Uploaded build $BUILD. It appears in TestFlight once App Store Connect has processed it."
