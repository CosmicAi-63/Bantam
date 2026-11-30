#!/bin/bash
# Builds Downsizer.app and packages it as dist/Downsizer-<version>.dmg and .zip.
# The app is self-contained (libwebp is linked in, the UI is bundled): users download nothing else.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
./build.sh
rm -rf dist
mkdir -p dist/stage
cp -R build/Downsizer.app dist/stage/
ln -s /Applications dist/stage/Applications
hdiutil create -volname "Downsizer" -srcfolder dist/stage -ov -format UDZO "dist/Downsizer-$VERSION.dmg" >/dev/null
ditto -c -k --keepParent build/Downsizer.app "dist/Downsizer-$VERSION.zip"
rm -rf dist/stage
(cd dist && shasum -a 256 "Downsizer-$VERSION.dmg" "Downsizer-$VERSION.zip" | tee SHA256SUMS.txt)
echo "✓ dist/"
