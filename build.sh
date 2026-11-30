#!/bin/bash
# Builds build/Downsizer.app (UI bundle + Swift binary with libwebp linked statically).
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Downsizer.app
WEBP=/opt/homebrew/opt/webp
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/ui"

echo "› UI"
(cd ui && npx esbuild src/main.jsx --bundle --minify --jsx=automatic --target=safari16 \
  --define:process.env.NODE_ENV='"production"' --outfile="../$APP/Contents/Resources/ui/app.js")
cp ui/index.html ui/advanced.html ui/editor.html "$APP/Contents/Resources/ui/"
cp ui/src/app.css "$APP/Contents/Resources/ui/"

echo "› Swift"
# Command Line Tools 16.2 ships two modulemaps that both define SwiftBridging, which breaks
# every framework import. A VFS overlay hides the duplicate without touching the system.
VFS="$PWD/build/vfs"; mkdir -p "$VFS"
echo 'module EmptyShim {}' > "$VFS/empty.modulemap"
cat > "$VFS/overlay.yaml" <<EOF
{ "version": 0, "case-sensitive": "false", "roots": [
 { "name": "/Library/Developer/CommandLineTools/usr/include/swift", "type": "directory",
   "contents": [ { "name": "module.modulemap", "type": "file", "external-contents": "$VFS/empty.modulemap" } ] } ] }
EOF
swiftc -O -swift-version 5 -wmo -vfsoverlay "$VFS/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$VFS/overlay.yaml" \
  -I Sources/CWebP -Xcc -I/opt/homebrew/include \
  Sources/*.swift \
  "$WEBP/lib/libwebp.a" "$WEBP/lib/libsharpyuv.a" \
  -o "$APP/Contents/MacOS/Downsizer"
strip -x "$APP/Contents/MacOS/Downsizer"

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "✓ $APP"
du -sh "$APP"
