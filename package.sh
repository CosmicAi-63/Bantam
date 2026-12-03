#!/bin/bash
# Builds Bantam.app and packages it as dist/Bantam-<version>.dmg and .zip.
# The app is self-contained (libwebp is linked in, the UI is bundled): users download nothing else.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
./build.sh
rm -rf dist
mkdir -p dist/stage
cp -R build/Bantam.app dist/stage/
ln -s /Applications dist/stage/Applications
hdiutil create -volname "Bantam" -srcfolder dist/stage -ov -format UDZO "dist/Bantam-$VERSION.dmg" >/dev/null
ditto -c -k --keepParent build/Bantam.app "dist/Bantam-$VERSION.zip"
rm -rf dist/stage
(cd dist && shasum -a 256 "Bantam-$VERSION.dmg" "Bantam-$VERSION.zip" | tee SHA256SUMS.txt)
echo "✓ dist/"
