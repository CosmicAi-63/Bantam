# Downsizer: plan

Mac menu-bar app. Select images in Finder, press **⌥ /**, a Gooey blob bursts open at the cursor, pick a size, done.

## Decisions (from Q&A)
- **Trigger:** global hotkey, armed only while Finder is frontmost. Default ⌥/. Changeable from the menu bar (presets + record your own).
- **Stack:** native Swift menu-bar app (hotkey, Finder selection, image engine, undo) + `liquid-gooey` React UI in a transparent `WKWebView` panel.
- **Controls:** S / M / L presets (1280 / 1920 / 2560 px longest side), Target file size (100 KB to 2 MB), Convert to (Keep, JPEG, PNG, HEIC, WebP). Every preset shows its real estimated size, measured by encoding.
- **Output:** replaces the original. Always asks to confirm first ("Replace" then "Yes"), or "Save copy" next to the original with no prompt.
- **Undo:** each original is backed up to `~/Library/Application Support/Downsizer/Backups/`. ⌘Z in the panel or "Undo last downsize" in the menu bar restores it. Backups are deleted after 24 h.

## Architecture
```
Sources/main.swift        app entry, menu bar, hotkey gating
Sources/Hotkey.swift      Carbon hotkey, Finder-only arming, settings window
Sources/Panel.swift       transparent floating NSPanel + WKWebView bridge
Sources/Engine.swift      ImageIO resize/convert, libwebp, target-size solver, estimates
Sources/Backup.swift      backup, undo, 24 h cleanup
ui/                       React + liquid-gooey, bundled with esbuild into Resources/
build.sh                  builds UI, compiles Swift (libwebp linked statically), makes Downsizer.app
```
Bridge: JS to Swift `webkit.messageHandlers.dz.postMessage`, Swift to JS `window.dz.receive(msg)`.

## Edge cases
- Nothing image-like selected: panel shows "Select images in Finder first".
- Never upscales. EXIF orientation is baked in. Original metadata is kept (except orientation). Modified date is preserved.
- Format change in replace mode writes the new extension and backs up the old file.
- First use asks macOS for permission to control Finder.
