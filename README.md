# VoidCat (次元猫)

A lightweight, zero-dependency native **macOS 13+** screen-edge magnetic drop shelf built with **Swift + SwiftUI + AppKit**.

Drag files, images, animated GIFs, URLs, or text snippets to the edge of your screen—VoidCat opens a pocket void and swallows them whole. Click the cat whenever you need them, and your items float out along a frameless semicircle as miniature physical objects ready to drag into Finder, browsers, Slack, WeChat, Cursor, or any app.

[简体中文说明 (README.zh-CN.md)](./README.zh-CN.md)

## Features

### Unified Full-Body Vector Cat Mascot
- **Two Built-in Skins**: **Classic Black** (default, crisp silhouette with moonlit contour for light & dark wallpapers) and **Orange Tabby** (warm stripes, cream belly, dark ink outlines).
- **Live Physics & Expressive Interactions**:
  - **6-Move Mouse-Hunting Repertoire**: When your cursor teases nearby, VoidCat cycles through ambush pounces, rapid flurries, curious taps, overhead slaps, scoop sweeps, and feint flutters with comic paw-swish VFX.
  - **Petting Smile & Purr**: Stroke back and forth across the cat's body to make it smile and purr.
  - **Scruff-Carry & Multi-Monitor Dragging**: Pull VoidCat out from the screen edge to reveal its full dangling body, carry it seamlessly across multi-monitor seams, turn smoothly near the opposite outer bezel, shake it mid-air for `@_@` dizzy stars, or release it in open air for a comedic vertical free-fall and side-edge re-emergence.
  - **Growing Belly, Burp & Synthesized Audio**: Its belly rounds out as items accumulate (fullest at 6 items, triggering a burp the first time it fills up) and plays a satisfied digest wiggle on clear—paired with gentle synthesized sounds (`AVAudioEngine`, auto-pauses after 2.5s of silence).
  - **Idle Sleep & Power Saving**: Gets drowsy after 18s of cursor stillness and curls into deep sleep at 25s (`◡ ◡` eyes, floating `Z z z`, drops to 20fps / 15Hz); completely pauses rendering and timers (0fps / 0Hz) when hidden, display asleep, screen locked, or system asleep.
  - **Empty-Pocket Auto-Tuck & Click-Through**: When the pocket is empty, moving your cursor close tucks its paw in and ducks **solid (100% opaque)** into the edge with click-through and a minimal translucent `⌥` keycap (`⌥ Option` to interact; dragging files wakes it instantly). Configurable in Settings.

### Practical Cross-App Drop Shelf
- **Frameless Orbiting Miniatures**: No toolbars or heavy card chrome—up to 6 miniature items float around the cat at once (scroll wheel rotates through more with a compact pager indicator), auto-collapsing on outside click or drag-out (configurable).
- **Universal Inputs & True GIF Preservation**: Stores local files/folders (by path reference—no unnecessary copies, with duplicate promotion to top and broken-link indicators), images (async downsampled `ThumbnailCache`), URLs, plain text, and animated GIFs—preserving raw GIF bytes and automatically resolving dragged X GIF poster thumbnails (`tweet_video_thumb`) or `tweet_video` clips into looping `.gif` animations.
- **Multi-Select & Native Batch Drag-Out**:
  - Native AppKit `NSDraggingSource` drag-out compatible with Finder, browsers, chat apps, and IDEs;
  - **`⌘ + Click` Multi-Select**: Select multiple floating items, then drag any selected item or the **Drag Selected / Drag All** pill to export them together with a real stacked miniature preview—or batch-delete them;
  - **Quick Context Actions**: Native **Quick Look**, **Reveal in Finder**, offline Apple `Vision` OCR (auto language detection), **Compress to JPEG**, Pin (keep after drag-out), and Remove.
- **Optional Auto-Catch Screenshots**: Off by default; when enabled, captures both macOS screenshot files and clipboard screenshots (QQ, WeChat, Snipaste, system screenshot shortcuts).
- **Menu Bar & 12 Languages**: Menu bar icon with live count, instant switching across Follow System + 12 languages (including RTL Arabic), Launch at Login (`SMAppService`), and temporary hide/show toggle.

## Download (macOS 13+, Apple Silicon & Intel)

Download the latest Universal installer (**`VoidCat.dmg`**) or zipped app bundle (**`VoidCat-macOS.zip`**) from [**GitHub Releases**](https://github.com/wantlvm-lab/voidcat/releases/latest):

1. Open `VoidCat.dmg` and drag **VoidCat.app** into **Applications**.
2. Launch **VoidCat** from Applications (on first open of an ad-hoc signed build, right-click → **Open** or allow in *System Settings → Privacy & Security*).

## Build & Run (macOS 13+)

```bash
git clone https://github.com/wantlvm-lab/voidcat.git
cd voidcat
./scripts/build_app.sh
open dist/VoidCat.app
```

To package a Universal `.dmg` disk image (`arm64` + `x86_64`):

```bash
./scripts/build_app.sh --universal --dmg
```

## Tests & Visual Snapshots

```bash
# Run XCTest suite
swift test

# Render offscreen verification snapshots to dist/snapshots (standalone tool, excluded from release app)
bash Tools/VoidCatMedia/render.sh snapshots dist/snapshots
```

## License

**Source-Available · All Rights Reserved** — Copyright (c) 2026 wantlvm-lab. See [LICENSE](./LICENSE) for full terms.

- ✅ Free for personal, non-commercial use and viewing/studying the source code on GitHub.
- ❌ **No commercial use**, and **no copying, plagiarism, reskinning, derivative distribution, or store republishing** without prior written permission from the author.
