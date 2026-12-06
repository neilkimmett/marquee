#!/bin/sh
# Builds Tailscale's TailscaleKit.xcframework (iOS device and simulator) into Vendor/,
# for the iPhone build of Marquee. It's ~70 MB, so it's built rather than committed.
#
# Needs Go (brew install go). Usage: scripts/build-tailscalekit.sh
set -eu

# libtailscale commit to build, bump deliberately
REVISION=da5e102031f151a30e3534766ac23a903cc6f79d

cd "$(dirname "$0")/.."
ROOT=$(pwd)
WORK=$(mktemp -d)

export DEVELOPER_DIR=${DEVELOPER_DIR:-$(ls -d /Applications/Xcode*.app | grep -v Xcodes.app | sort | tail -1)/Contents/Developer}

git clone --quiet https://github.com/tailscale/libtailscale.git "$WORK/libtailscale"
git -C "$WORK/libtailscale" checkout --quiet "$REVISION"

make -C "$WORK/libtailscale/swift" ios-fat

mkdir -p Vendor
/bin/rm -rf Vendor/TailscaleKit.xcframework
cp -R "$WORK/libtailscale/swift/build/Build/Products/Release-iphonefat/TailscaleKit.xcframework" Vendor/

echo "Built $ROOT/Vendor/TailscaleKit.xcframework"
