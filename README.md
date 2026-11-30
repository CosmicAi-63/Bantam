<p align="center">
  <img src="docs/images/banner.png" alt="Downsizer: shrink, convert, crop and clean up images from anywhere on your Mac" width="100%">
</p>

<p align="center">
  <a href="../../releases/latest"><b>Download</b></a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="LICENSE">MIT license</a>
</p>

# Downsizer

A tiny, fast menu-bar app for macOS that shrinks and edits images without opening a big app. Select pictures in Finder, press **⌥ /**, and a small liquid menu opens right around the file.

It is HandBrake for photos, minus the settings maze. Everything runs on your Mac. Nothing is uploaded.

![Downsize, convert, target size and metadata menus](docs/images/cards.png)

## Features

| | |
|---|---|
| **Downsize** | Small / Medium / Large (1280 / 1920 / 2560 px). Every option shows its real file size, measured by actually encoding a sample. |
| **Convert** | JPG, PNG, HEIC and WebP. Handles PNG, JPEG, HEIC and WebP in, any of those out. |
| **Target size** | "Make it under 500 KB". Downsizer finds the best quality that fits (100 KB to 2 MB). |
| **Metadata** | Keep it, strip location only, strip everything, or open **Advanced** to view and edit every tag. |
| **Editor** | Crop (Free, 1:1, 4:3, 3:2, 16:9, 9:16, 4:5), rotate, flip, straighten, adjust, and annotate with boxes, arrows, text and pixelate. |
| **Undo** | Originals are backed up for 24 hours. ⌘Z in the editors, or "Undo last downsize" in Settings. |
| **Replace or copy** | Replace asks first. Save copy writes `name-downsized.ext` next to the original. |

Under 25 MB of memory while idle. It is native Swift with no Electron, and the web view only exists while a menu is open.

## Install

1. Download **Downsizer-1.0.0.dmg** from the [latest release](../../releases/latest).
2. Open it and drag **Downsizer** into **Applications**.
3. Open Downsizer. A small icon appears in the menu bar.
4. The first time, macOS may say it cannot verify the developer. **Right-click the app → Open → Open**, or go to *System Settings → Privacy & Security → Open Anyway*.
5. When asked, let Downsizer control Finder. That is how it knows which images you selected.

There is nothing else to download or install. The WebP encoder and the interface are inside the app.

**Requirements:** macOS 13 or later on a Mac with Apple Silicon.

## How it works

1. Select one or more images in Finder (PNG, JPEG, HEIC, WebP).
2. Press **⌥ /**. The menu opens around the file, or at your cursor in a Finder window. It flips downward near the top of the screen.
3. Tap an icon, pick an option, then tap **✓** to replace the original or the copy icon to save a copy.

The shortcut only fires while Finder is in front, so it never gets in the way of other apps. You can change it in **Settings** (⌥ /, ⌥ \`, ⌃⌥ Space, or record your own), and choose a Light, Dark or System look there too.

### Editor and metadata

<p align="center">
  <img src="docs/images/editor.png" alt="The Downsizer image editor" width="78%">
</p>

The editor opens as its own window. Step through several images with the arrows, and each one keeps its own edits and undo history. Closing with unsaved changes asks you first.

<p align="center">
  <img src="docs/images/metadata.png" alt="The Downsizer metadata editor" width="58%">
</p>

Metadata edits are written losslessly, without re-encoding the picture, so quality never changes. Remove background is on the way.

## Privacy

Downsizer never touches the network. Images stay on your Mac. Backups live in `~/Library/Application Support/Downsizer/Backups/` and delete themselves after 24 hours.

## Build from source

You need Xcode Command Line Tools, Node.js, and Homebrew's `webp` (it is linked statically, so users never need it).

```bash
brew install webp
cd ui && npm install && cd ..
./build.sh        # builds build/Downsizer.app
./package.sh      # builds dist/Downsizer-<version>.dmg and .zip
```

To regenerate the pictures in `docs/images`, run `./docs/render.sh` (needs Google Chrome and Node).

### Project layout

```
Sources/     Swift: menu bar, hotkey, panel, image engine, backups, editors
ui/          React + liquid-gooey bubble menu, plus the editor and metadata pages
Resources/   Info.plist and app icon
docs/        design notes and the scripts that render the images
```

See [docs/DESIGN.md](docs/DESIGN.md) for the original design decisions.

## Credits

Built with [liquid-gooey](https://www.npmjs.com/package/liquid-gooey) for the liquid bubbles, and libwebp for WebP. See [NOTICE.md](NOTICE.md).

## License

[MIT](LICENSE) © 2026 CosmicAi-63
