# Bantam architecture

This is the on-demand reference. Start with [AGENTS.md](../AGENTS.md).

## Flow
1. Pressing ⌥/ in Finder fires `HotkeyManager.onFire`.
2. That calls `AppDelegate.trigger()`. It reads the Finder selection through AppleScript, then calls `PanelController.show()`.
3. The panel is a floating NSPanel holding a WKWebView with `ui/index.html`. It talks to the page over the `dz` bridge.
4. The page's actions go to:
   - `Engine.estimate` and `Engine.run`, which write through `Backups.Job`
   - `EditorWindow`, for the image editor
   - `AdvancedWindow`, for the metadata editor

When idle, the app holds no web views: each one is created when its window opens and destroyed when it closes.

## Engine (`Engine.swift`)
- `Settings` (the apply payload) has these fields:
  - `mode`: `preset` or `target`
  - `preset`: `s`/`m`/`l`/`o` = 1280/1920/2560 px/original
  - `targetKB`
  - `format`: `same`/`jpeg`/`png`/`heic`/`webp`
  - `meta`: `keep`/`nogps`/`strip`
- Decoding uses ImageIO thumbnails. It downsamples as it decodes, bakes in the EXIF orientation, and never upscales.
- Encoding uses ImageIO; WebP goes through libwebp. JPEG flattens alpha onto white. Default quality is 0.82.
- The target-size solver tries quality from 0.2 to 0.92 in 6 binary-search steps. If no quality fits, it scales the image to 0.8× and retries, for up to 10 rounds.
- Estimates come from real encodes of up to 8 sample files, scaled to the total size.
- `run` writes a file only if its format or metadata changed, or the result is smaller.

## Backups (`Backups.swift`)
- Each batch is saved to `~/Library/Application Support/Bantam/Backups/<stamp>-<id>/manifest.json`. Folders are deleted after 24 h, at launch and each time the panel opens.
- **Copy mode** writes `<name>-downsized.<ext>` from the panel, or `-edited` from the editors. No backup is made.
- **Replace mode** backs up the original, then replaces it, or writes the new format and removes the original. The modification date is kept.
- `undoLast()` reverts the newest batch.

## Bridges
Pages send with `webkit.messageHandlers.<name>.postMessage({type,…})`. Native code replies with `window.<name>.receive({type,…})`.

| Bridge | Page → native | Native → page |
|---|---|---|
| `dz` (Panel ↔ main.jsx) | `ready`, `estimate{format}`, `apply{how,settings}`, `undo`, `editor`, `advanced`, `keepopen{value}`, `cancel` | `init{flip,origin,files}`, `estimates{format,sizes}`, `progress`, `done{before,after,failed}`, `undone`, `error{message}` |
| `ed` (Editor ↔ editor.html) | `ready`, `begin{how}`, `item{index,data(b64)}` (waits for `ack`), `finish`, `cancel` | `init{files}`, `ack`, `done{ok,failed}` |
| `adv` (Advanced ↔ advanced.html) | `ready`, `apply{how,edits}`, `cancel` | `init{count,name,tags}`, `done{ok,failed}` |

- **Page hooks:** native code calls `window.requestClose()` on the close button, which lets the page ask "Discard?" first. `window.__undo()` receives ⌘Z (see `KeyWeb.swift`).
- **`dzimg://` scheme** (Editor only) serves two paths:
  - `/editor.html`
  - `/img/<i>`: the image at up to 8192 px, as JPEG, or PNG if it has alpha
- **Metadata edits** are lossless, using `CGImageDestinationCopyImageSource`.

## State and build
- **UserDefaults** (`app.bantam.mac`): `hkCode`, `hkMods`, `hkLabel`, `theme`.
- **Build steps** (`build.sh`):
  1. esbuild bundles `main.jsx` into `app.js`.
  2. The HTML and CSS files are copied in.
  3. `swiftc` compiles `Sources/*.swift` and links libwebp statically from `/opt/homebrew/opt/webp`.
  4. The app is ad-hoc signed.

  The VFS overlay in `build.sh` works around a Command Line Tools 16.2 bug; keep it.
- **Releasing:** bump `CFBundleShortVersionString`, run `./package.sh`, then upload the `.dmg` to a GitHub release.
- **Browser preview:** serve `build/Bantam.app/Contents/Resources/ui/` and open a page with `?mock`. Add `&flip` or `&dark` as needed.
- `docs/DESIGN.md` is the original v1 plan. It is historical.
