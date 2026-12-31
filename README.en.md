<p align="center">
  <img src="docs/images/icon.png" width="80" height="80" alt="Ferry Icon">
</p>

<h1 align="center">Ferry (渡舟)</h1>

<p align="center">
  Local-first, strictly read-only phone file &amp; photo exporter and offline album organizer for macOS.
</p>

<p align="center">
  <a href="https://github.com/vampire-locker/ferry/releases"><img src="https://img.shields.io/github/v/release/vampire-locker/ferry?display_name=tag&style=flat-square&color=10b981" alt="Release"></a>
  <a href="https://github.com/vampire-locker/ferry/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/vampire-locker/ferry/ci.yml?branch=main&label=CI&style=flat-square" alt="CI"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555555?style=flat-square" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B-3b82f6?style=flat-square" alt="macOS 14+">
</p>

<p align="center">
  <a href="README.md">简体中文</a> ·
  <strong>English</strong>
</p>

<p align="center">
  <a href="docs/usage.md">Usage Guide (zh-Hans)</a> ·
  <a href="docs/usb-access.md">USB Access</a> ·
  <a href="docs/architecture.md">Architecture</a> ·
  <a href="docs/validation.md">Validation Status</a> ·
  <a href="CHANGELOG.md">Changelog</a> ·
  <a href="SECURITY.md">Security</a>
</p>

Ferry brings **Android USB MTP file export**, **native iPhone / iPad photo & video export (`ImageCaptureCore`)**, and **eight offline Mac photo/video organizer tools** together in one native macOS app: **no mobile companion app, no Android USB debugging, strictly read-only on your phone**, completely offline with zero telemetry.

> **Current version: `0.2.0` local preview** for macOS 14+. Default builds use local ad-hoc signing without Developer ID or Apple notarization (optional formal signing and notarization are supported via environment variables). See [Validation Status](docs/validation.md) for tested scope and boundaries.

<p align="center">
  <img src="docs/images/en-browser.jpg" width="900" alt="Ferry — Android USB MTP file browsing and batch export">
</p>

---

## Screenshots

<table>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/en-ios-live.jpg" alt="iPhone Photo Library with Live Photo export"><br>
      <sub><b>iOS Photo Library</b>: Native preview grid with automatic Live Photo pairing and companion <code>.MOV</code> export</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/en-tools.jpg" alt="Eight offline Mac photo and video organizer tools"><br>
      <sub><b>Offline Local Tools</b>: Date repair, dedup, archiving, rename, batch compressor, format converter, Motion Photos &amp; cleanup</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="50%">
      <img src="docs/images/en-motion-tool.jpg" alt="Motion Photos local converter and extractor"><br>
      <sub><b>Motion Photos Tool</b>: Convert Android Motion Photo JPGs to Mac Live Photo pairs or extract raw MP4 clips losslessly</sub>
    </td>
    <td align="center" width="50%">
      <img src="docs/images/en-settings-dark.jpg" alt="Dark mode and embedded settings"><br>
      <sub><b>Dark Mode &amp; Settings</b>: Live Light / Dark / System appearance preview with instant Chinese &amp; English switching</sub>
    </td>
  </tr>
</table>

---

## Key Highlights

- **Strictly Read-Only Dual-Platform Export (Android + iPhone / iPad)**:
  - **Android (USB MTP)**: Runs inside an isolated serial Go helper (`ferry-engine`). Always attempts a plain unprivileged connection first; if macOS's `ptpcamerad` holds USB and no iOS session is active, automatically releases only the current user's camera daemon without prompting for a password and recovers stale sessions (one-time macOS administrator authorization remains available as a fallback).
  - **iPhone / iPad (`ImageCaptureCore`)**: Unlock and tap *Trust This Computer* to browse and export your Photo Library natively — **no administrator prompts and no USB driver capture**. Easily switch between multiple attached phones under a single-active-session guarantee.
- **End-to-End Live Photo & Android Motion Photo Support**:
  - **iPhone Live Photos**: Automatically pairs `.HEIC` stills with companion `.MOV` clips under a unified `LIVE` badge; exports both matching files into the same folder by default (synchronized across year/month archiving and conflict numbering, toggleable from the browser or Settings), and plays them natively via `PHLivePhotoView` on Spacebar preview.
  - **Android Motion Photos**: Exports single-file Motion Photo `.JPG` files byte-for-byte losslessly (supporting Xiaomi HyperOS / Google Motion Photo V2, MicroVideo V1, and Samsung `MotionPhoto_Data`), plays embedded motion clips directly in Spacebar preview, and converts them to macOS Photos–compatible Live Photo pairs or extracts raw `.mp4` clips offline.
- **Fast Large-Folder Browsing & Cooperative Download Queue**:
  - Native AppKit `NSTableView` (fixed row height, retained across tabs, instant filtering and filter clearing on 45,000+ entries), 3-step progressive Android large-folder loading (instant listing, visible-row sizes & dates first, automatic background dates & sizes with caching), centered thumbnail grid, single-pass category breakdown bar, year/month/media filters, Frequently Visited shortcuts, and zoomable Spacebar preview for photos, Live/Motion Photos, video, audio, documents, and plain text.
  - Cooperative file-boundary queue with concurrent browsing, 64 MiB free-space reserve, atomic no-overwrite APFS commits + SHA-256 verified exFAT copy fallback, interactive Keep Both / Skip / Replace dialogs, manual recovery after cancel or reconnect, and a structured Transfer Report viewer (Overview/Raw toggle, search & status filter, one-click SHA-256 copy, and Reveal in Finder).
- **8 Offline Mac Organizer Tools (No Phone Required)**:
  - Unified drag-and-drop read-only scan preview before making any changes, automatically skipping hidden files, symlinks, hardlinks, app bundles, and Photos libraries.
- **Native macOS Craftsmanship**:
  - Monochrome Zinc `FerryTheme` (Light / Dark / System), hidden-titlebar chrome, collapsible sidebar (`⌘\`) with edge hover peek, embedded Settings (`⌘,`), live Simplified Chinese / English switching synced across UI and helper, and one-click redacted diagnostics copy.

---

## Quick Start: What You Can Do

| Goal | Entry Point |
| --- | --- |
| Export files from Android or photos/videos from iPhone / iPad to Mac | Connect and download; enable year/month archiving in **Settings → Browsing & Downloads** |
| Export iPhone Live Photos with full motion playback intact | Keep **Also export Live Photo video (.MOV)** checked, then drag both matching files into macOS Photos |
| Play exported Android Motion Photo JPGs in macOS Photos | **Local Tools → Motion Photos** (convert to Live Photo pairs or extract `.mp4`; originals untouched) |
| Fix file creation dates (and optionally modification dates) on Mac media | **Local Tools → Photo / Video Date Repair** (EXIF / video metadata first, supports 13-digit WeChat timestamps, filenames preserved) |
| Organize existing photos & videos into `2026/01月/` | **Local Tools → Photo / Video Archive** (keeps Live Photo pairs together; recognizes existing year/month roots cleanly) |
| Rename media to `IMG_` / `VID_` by capture time & sync dates | **Local Tools → Rename by Capture Time** (keeps Live Photo `.MOV` paired with `IMG_`, supports WeChat timestamps & preserves EXIF) |
| Find byte-identical duplicate photos & videos safely | **Local Tools → Duplicate Media Organizer** (full SHA-256, read-only preview, smart keep rules; copies moved to macOS Trash only) |
| Batch convert HEIC / WebP for Windows, USB drives, or older apps | **Local Tools → Format Converter** (high-quality JPG or lossless PNG, preserves EXIF & dates; originals untouched) |
| Batch compress photos for blogs, CDNs, and photo galleries with EXIF control | **Local Tools → Batch Image Compressor** (one-click presets, AVIF/WebP/JPG/Original, 3-tier EXIF privacy & live zoom comparison; originals untouched) |
| Clean up leftover empty folders and `.DS_Store` / `Thumbs.db` junk | **Local Tools → Folder & Junk Cleanup** (re-verifies emptiness deepest-first, unchecked by default; Trash-only) |

### Try Without a Phone (Demo Mode)

Enable **Demo mode (sample data)** under **Settings → Demo**, or launch directly:

```bash
open dist/Ferry.app --args --demo
```

---

## Installation & Requirements

- **Requirements**: macOS 14.0+ (pre-built Apple Silicon preview packages on GitHub Releases; Intel Macs can build natively from source).
- **Download**: Grab `Ferry-<version>-macos-apple-silicon-local.zip`, the matching `libusb-1.0.29-source.tar.bz2`, and `SHA256SUMS` from [GitHub Releases](https://github.com/vampire-locker/ferry/releases).
- **Verify & First Launch**:
  1. Verify integrity before extracting:
     ```bash
     shasum -a 256 -c SHA256SUMS
     ```
  2. Default preview releases are locally ad-hoc signed (not Apple notarized). If macOS Gatekeeper blocks launch, verify `SHA256SUMS` and follow **System Settings → Privacy & Security** to allow opening.
- **Default Destination**: Saves to `~/Downloads` until you pick another folder. Once chosen, Ferry remembers your location and never silently redirects if an external drive is unmounted.

---

## Security, Privacy & Uninstall

- **100% Offline at Runtime**: Zero accounts, zero analytics, zero unsolicited network calls, no listening ports. Redacted diagnostics exclude usernames, paths, filenames, device names, and serial numbers.
- **Process Isolation & Least Privilege**: The UI process never loads native USB/MTP libraries. Fallback administrator capture uses a one-time macOS prompt over a `getpeereid`-authenticated private Unix socket and permanently drops privileges before any browsing or transfer — no persistent daemon is installed and no password is stored.
- **Local Data & Uninstall**: Quit and delete `Ferry.app`. Preferences live in the `local.ferry.app` user defaults domain, and transfer reports / recovery manifests live in `~/Library/Application Support/Ferry/`. Deleting the app leaves your exported files and reports intact. See [SECURITY.md](SECURITY.md) for the full security boundary and vulnerability reporting policy.

---

## Build & Test From Source

Requires macOS 14+, Xcode / Swift toolchain, Go 1.26+, `pkg-config`, and Python 3:

```bash
xcode-select --install
brew install go pkg-config
```

From the repository root:

```bash
# Full check suite (localization, versions, Go race/vet/vendored MTP, 300+ Swift tests, engine smoke)
./scripts/test.sh

# Build host-architecture .app, ZIP, libusb source tarball & SHA256SUMS (with leak & signature checks)
./scripts/build-app.sh

# Launch
open dist/Ferry.app
```

---

## Documentation, Contributing & License

- [Chinese README](README.md) · [Changelog](CHANGELOG.md) · [Security](SECURITY.md) · [Contributing](CONTRIBUTING.md)
- [Usage Guide (zh-Hans)](docs/usage.md) · [USB Access (zh-Hans)](docs/usb-access.md) · [Architecture (zh-Hans)](docs/architecture.md) · [Localization (zh-Hans)](docs/localization.md) · [Validation Status (zh-Hans)](docs/validation.md)

First-party source code is licensed under the [MIT License](LICENSE). Releases bundle dynamically linked `libusb` (LGPL-2.1-or-later) along with its matching source tarball and third-party notices ([ThirdPartyNotices/README.txt](ThirdPartyNotices/README.txt)).
