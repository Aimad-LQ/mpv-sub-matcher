# mpv-sub-matcher

Lightweight, pure-Lua automatic subtitle matcher for **mpv** with direct archive support (`ZIP`, `RAR`, `7Z`, `TAR`) and RAM caching.

> **Note:** Built for personal use with AI assistance and shared as-is under the MIT License, without guaranteed ongoing support.

## Features

- **Smart Episode & Movie Matching:** Automatically matches external subtitle files to the currently playing video even when filenames do not match exactly.
- **Direct Archive Support:** Reads subtitles directly inside `.zip`, `.rar`, `.7z`, and `.tar` archives via mpv's `archive://` protocol — no manual extraction required.
- **Format Priority:** Automatically prefers higher-quality subtitle formats (`ass` > `srt` > `vtt`).
- **Fast RAM Caching:** Caches directory scan results in memory to avoid repeated disk I/O across playlists.
- **Zero External Dependencies:** Pure Lua script using only mpv's built-in APIs.

## Supported Formats

- **Subtitles:** `.ass`, `.srt`, `.vtt`
- **Archives:** `.zip`, `.rar`, `.7z`, `.tar`
- **Videos:** `.mkv`, `.mp4`, `.webm`, `.avi`, `.mov`, `.flv`, `.wmv`, `.m4v`, `.ts`

## Requirements

- **mpv 0.35+** (minimum) / **mpv 0.42+** (recommended) — [Official Website](https://mpv.io/) · [Downloads / Installation](https://mpv.io/installation/) · [Direct Release v0.42.0](https://github.com/mpv-player/mpv/releases/tag/v0.42.0)

## Installation

1. Copy `Sub-Matcher.lua` into your mpv `scripts/` folder:
   - **Windows:** `%APPDATA%\mpv\scripts\`
   - **Linux / macOS:** `~/.config/mpv/scripts/`
2. Restart mpv. Subtitles in the video folder (including inside archives) will be matched and loaded automatically.

## Works Great With (Optional Companion Scripts)

- [**mpv-smart-drop**](https://github.com/Aimad-LQ/mpv-smart-drop) — Extends archive subtitle support to drag-and-drop workflows.

## License

MIT License — see [LICENSE](LICENSE).
