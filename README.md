# VoidCat (次元猫)

A lightweight, zero-dependency native **macOS 13+** screen-edge magnetic pocket-dimension shelf built with **Swift + SwiftUI + AppKit**.

Drag files, images, URLs, or text to your screen edge—VoidCat opens a spiral void and swallows them whole. Click VoidCat whenever you need them, and it sits politely and spits them out as floating cards ready to drag into X, WeChat, Slack, Cursor, Finder, or any app.

[简体中文说明 (README.zh-CN.md)](./README.zh-CN.md)

## Features

- **3-State Pure Vector VoidCat Mascot**:
  - **Idle / Peeking**: Peeks quietly from the right (or left) screen edge with deadpan half-closed eyes, subtle blinking, ear twitch, and a minimal item badge.
  - **Swallowing**: Slides out with startled wide eyes and a rotating spiral void black hole whenever you drag items over it (with toggleable synthesized pop/swallow sound via `AVAudioEngine`).
  - **Spitting / Shelf Open**: Transitions into its sitting pose with a tiny `o` mouth and pops out floating item cards.
- **Floating Non-Activating Edge Panel**: Floats across all Spaces and full-screen apps without stealing focus. Drag VoidCat vertically along the edge to reposition, or switch between Right and Left edges.
- **Universal Storage & Native Drag-Out**:
  - Swallows local files/folders, images, web URLs, and text snippets (persisted in `~/Library/Application Support/VoidCat/`).
  - Native AppKit `NSDraggingSource` drag-out so Finder, browsers, X, WeChat, Slack, and Cursor accept dragged files & images reliably, plus **Drag All** for batch dragging.
  - **Swallow Clipboard** action from the shelf or menu bar.
- **Auto-Catch New Screenshots**: Automatically detects new macOS screenshots (respecting `com.apple.screencapture` custom location or `~/Desktop`) and swallows them into the void.
- **One-Click Card Actions**:
  - **Images**: Copy image, Offline OCR (Apple `Vision`, Chinese + English) to clipboard, Compress/Convert to JPEG, Open/Preview.
  - **Text & URLs**: Copy clean plain text, Open URL in browser.
  - **All items**: Pin toggle (keep after dragging out), Remove, Clear Void.
- **Menu Bar App (`LSUIElement`)**: Minimalist black-cat template icon with item count, edge switch, screenshot watcher toggle, sound toggle, and Launch at Login (`SMAppService`).

## Build & Run (macOS 13+)

```bash
git clone https://github.com/wantlvm-lab/voidcat.git
cd voidcat
./scripts/build_app.sh
open dist/VoidCat.app
```

To also package a `.dmg` disk image:

```bash
./scripts/build_app.sh --dmg
```

Run unit tests:

```bash
swift test
```
