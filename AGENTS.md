# Bantam

A macOS menu-bar app (Swift, macOS 13+, Apple Silicon). The user selects images in Finder and presses ⌥/. A bubble menu then lets them downsize, convert (JPG/PNG/HEIC/WebP), hit a target file size, strip metadata, or open an editor. Originals are backed up for 24 h so changes can be undone. The UI is web pages in WKWebViews: the bubble menu is React + liquid-gooey; the editor pages are plain HTML. There is no Xcode project: `build.sh` calls `swiftc`. Details are in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md); read it only when you need it.

## Commands
- `./build.sh` builds `build/Bantam.app`. One-time setup: `brew install webp`, then `cd ui && npm install`.
- `./package.sh` builds the `.dmg` and `.zip` in `dist/`. The version comes from `Resources/Info.plist`.
- There are no tests. Instead, use `build/Bantam.app/Contents/MacOS/Bantam --selftest <img-folder>` (also `--show <folder>`, `--settings`, `--undo`). To preview a page in a browser, open it with `?mock`.

## Map
- `Sources/main.swift`: app entry, menu bar, Finder selection, debug flags
- `Sources/Hotkey.swift`: the hotkey, armed only while Finder is in front
- `Sources/Settings.swift`: the Settings window and theme
- `Sources/Panel.swift`: the bubble-menu panel and its `dz` bridge
- `Sources/Engine.swift`: resize, encode, target-size solver, estimates
- `Sources/Backups.swift`: backups, undo, replace or copy output
- `Sources/Editor.swift`: the editor window (`ed` bridge, `dzimg://` scheme)
- `Sources/Advanced.swift`: the metadata editor (`adv` bridge)
- `Sources/KeyWeb.swift`: routes ⌘Z to web pages
- `Sources/CWebP/`: the libwebp module map
- `ui/src/main.jsx` and `ui/src/app.css`: the bubble menu (the only bundled file)
- `ui/editor.html` and `ui/advanced.html`: self-contained editor pages
- `Resources/`: `Info.plist` and the app icon
- `docs/`: `ARCHITECTURE.md`, plus `render.sh`, which renders the README images

These are generated and git-ignored: `build/`, `dist/` and `ui/node_modules/`.

## Gotchas
- Don't rename `dz` / `DZ` identifiers (left from the old name, Downsizer). They are the bridge protocol.
- A new UI file must be added to the `cp` lines in `build.sh`. `editor.html` must stay self-contained, because `dzimg://` serves only the page itself and images.
- Some values must change in Swift and JS together:
  - `PanelController.size`/`edge` ↔ `STAGE`/`EDGE`
  - `Engine.presetPx` ↔ `SIZES`
  - `OutFormat`/`Engine.exts` ↔ `FORMATS`
- Every rebuild is ad-hoc signed, so macOS asks again for Finder permission. That is expected.
- The repo is public, so keep personal paths and emails out of committed files.
