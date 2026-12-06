#!/bin/bash
# Archives Marquee and uploads it to App Store Connect for TestFlight.
#
# Usage: scripts/marquee-testflight.sh [tvos|ios|all] [build number]
#   platform defaults to all, build number to a timestamp
#
# Needs Xcode signed in to the team below, and for iOS, Vendor/TailscaleKit.xcframework
# (scripts/build-tailscalekit.sh). Archives are built unsigned and signed for distribution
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

# Some prebuilt frameworks claim a minimum OS above the app's (Sentry's tvOS build says 100.0).
# The upload accepts that, but App Store Connect's processing then drops the build (ITMS-90208)
# and it never shows in TestFlight. Lower them to the app's minimum.
lower_minimum_os() {
  local app=$1 platform=$2 sdk=$3
  local minimum sdk_version
  minimum=$(plutil -extract MinimumOSVersion raw "$app/Info.plist")
  sdk_version=$(xcrun --sdk "$sdk" --show-sdk-version)

  for framework in "$app"/Frameworks/*.framework; do
    [ -e "$framework" ] || continue

    local name claimed binary
    name=$(basename "$framework" .framework)
    claimed=$(plutil -extract MinimumOSVersion raw "$framework/Info.plist" 2>/dev/null || echo 0)
    binary="$framework/$name"

    if [ "$(printf '%s\n%s\n' "$claimed" "$minimum" | sort -V | tail -1)" = "$minimum" ]; then
      continue
    fi

    echo "Lowering $name's minimum $platform from $claimed to $minimum"
    plutil -replace MinimumOSVersion -string "$minimum" "$framework/Info.plist"

    # vtool can't rewrite fat files, and the app only ships arm64
    lipo "$binary" -thin arm64 -output "$WORK/thin" 2>/dev/null || cp "$binary" "$WORK/thin"
    xcrun vtool -set-build-version "$platform" "$minimum" "$sdk_version" -replace -output "$WORK/patched" "$WORK/thin"
    mv "$WORK/patched" "$binary"
  done
}

upload() {
  local destination=$1 platform=$2 sdk=$3
  local archive="$WORK/Marquee-$platform.xcarchive"
  local app="$archive/Products/Applications/Marquee.app"

  echo "Archiving Marquee for $platform, build ${BUILD}…"
  xcodebuild archive -project Ruddarr.xcodeproj -scheme Marquee -configuration Release \
    -destination "generic/platform=$destination" -archivePath "$archive" -derivedDataPath "$WORK/dd" \
    -skipPackagePluginValidation -skipMacroValidation -quiet \
    CODE_SIGNING_ALLOWED=NO CURRENT_PROJECT_VERSION="$BUILD"

  lower_minimum_os "$app" "$platform" "$sdk"

  # Without signing at build time, Sentry's linker signature names it "Sentry" instead of its
  # bundle identifier, and App Store Connect rejects the re-signed framework for the mismatch.
  codesign -f -s - -i io.sentry.Sentry "$app/Frameworks/Sentry.framework"

  echo "Uploading ${platform}…"
  xcodebuild -exportArchive -archivePath "$archive" -exportPath "$WORK/upload-$platform" \
    -exportOptionsPlist "$WORK/ExportOptions.plist" -allowProvisioningUpdates
}

case "$PLATFORMS" in
  tvos) upload tvOS tvos appletvos ;;
  ios) upload iOS ios iphoneos ;;
  all) upload tvOS tvos appletvos; upload iOS ios iphoneos ;;
  *) echo "usage: $0 [tvos|ios|all] [build number]" >&2; exit 64 ;;
esac

echo "Uploaded build $BUILD. It appears in TestFlight once App Store Connect has processed it."
