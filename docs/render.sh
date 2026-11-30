#!/bin/bash
# Re-renders every image in docs/images from the real UI (needs a built app: ./build.sh) and Google Chrome.
set -euo pipefail
cd "$(dirname "$0")/.."
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
T=$(mktemp -d); trap 'kill $SRV 2>/dev/null; rm -rf "$T"' EXIT
cp -R build/Downsizer.app/Contents/Resources/ui "$T/ui"; cp docs/src/* "$T/"
(cd "$T" && python3 -m http.server 8799 >/dev/null 2>&1) & SRV=$!; sleep 1
shot() { # name url width height [transparent]
  node docs/shot.mjs "$2" $3 $4 "$PWD/docs/images/$1.png" "${5:-}" 4500
}
U=http://localhost:8799
shot icon-1024 $U/icon.html 1024 1024 t
mkdir -p "$T/x"; cp docs/images/icon-1024.png "$T/icon.png"
shot banner $U/banner.html 1600 760
shot menu "$U/scene.html?ui=level=downsize%26pick=1%26preset=m" 1400 800
shot cards $U/cards.html 1800 640
shot editor "$U/window.html?src=ui/editor.html%3Fmock%26dark&w=1000&h=680&title=Edit%20image&bg=b" 1140 858
shot metadata "$U/window.html?src=ui/advanced.html%3Fmock%26dark&w=600&h=520&title=Edit%20metadata&bg=c" 740 698
