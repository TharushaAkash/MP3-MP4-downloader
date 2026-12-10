<div align="center">
  <img src="flutter-app/assets/logo.png" alt="VeloGrab Logo" width="110" />

  <h1>VeloGrab — Cross-Platform Media Studio</h1>

  <p>
    <strong>100% On-Device 4K Video, Playlist &amp; 320 kbps MP3 Downloader Ecosystem</strong><br/>
    Windows Desktop • Android Mobile • Chrome / Edge / Brave Companion Extension
  </p>

  <p>
    <a href="https://github.com/TharushaAkash/MP3-MP4-downloader/releases/latest">
      <img src="https://img.shields.io/github/v/release/TharushaAkash/MP3-MP4-downloader?style=for-the-badge&color=6366F1&label=Latest%20Release" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/Windows-Desktop%20App-06B6D4?style=for-the-badge&logo=windows" alt="Windows Desktop" />
    <img src="https://img.shields.io/badge/Android-Mobile%20App-10B981?style=for-the-badge&logo=android" alt="Android Mobile" />
    <img src="https://img.shields.io/badge/Chrome%20%7C%20Edge%20%7C%20Brave-MV3%20Extension-A855F7?style=for-the-badge&logo=googlechrome" alt="Chrome Extension" />
    <img src="https://img.shields.io/badge/Engine-100%25%20On--Device%20yt--dlp%20%2B%20FFmpeg-F59E0B?style=for-the-badge" alt="On-Device Engine" />
  </p>

  <p>
    <a href="#-download">Download</a> •
    <a href="#-key-features">Key Features</a> •
    <a href="#-chrome-extension">Chrome Extension</a> •
    <a href="#-2-way-wi-fi-file-beam">Wi-Fi Beam</a> •
    <a href="#-project-structure">Project Structure</a> •
    <a href="#-build-from-source">Build from Source</a>
  </p>
</div>

---

## 🚀 Why VeloGrab?

**VeloGrab** is a modern, privacy-first media downloader ecosystem built with **Flutter** and powered **100% on-device** by `yt-dlp` and `FFmpeg` — meaning **no cloud bottlenecks, no speed caps, and no third-party server tracking your links**.

Windows Desktop, Android Mobile, and the Chrome Extension work together seamlessly: capture live HD streams in your browser, send them straight into VeloGrab Desktop, follow your favorite creators for new uploads, and beam finished files between your PC and phone over local Wi-Fi with **zero internet data and zero USB cables**.

---

## 📦 Download

Grab the latest ready-to-install builds from [**GitHub Releases**](https://github.com/TharushaAkash/MP3-MP4-downloader/releases/latest):

| Platform | Package | Notes |
| :--- | :--- | :--- |
| **Windows (64-bit)** | `VeloGrab-Setup-v1.0.0.exe` | Full installer with `velograb://` protocol & auto-install for `yt-dlp`, `FFmpeg`, and `Deno` |
| **Android (64-bit)** | `VeloGrab-v1.0.0-Android-arm64.apk` | **Recommended** for all modern Android phones (Android 9–17) |
| **Android (32-bit)** | `VeloGrab-v1.0.0-Android-arm32.apk` | For older 32-bit Android devices |
| **Chrome / Edge / Brave** | `VeloGrab-Chrome-Extension-v1.0.0.zip` | Unpack and load via `chrome://extensions` → **Load unpacked** |

---

## ✨ Key Features

### 🎬 Universal 4K Video, Playlist & Studio MP3 Engine
- **Up to 4K / 8K & 60 FPS Video:** Automatically merges best video + AAC audio into faststart `.mp4` files using bundled `FFmpeg`.
- **Studio-Grade MP3 & Audio:** Extract **320 / 256 / 192 / 128 kbps MP3** or lossless original `M4A`/`Opus`, with automatic **Album Cover Art & ID3 Music Tags** embedding.
- **Smart YouTube Playlist Support:** Paste any playlist link to auto-detect all tracks, tick/untick the exact items you want, pick a quality preset, and batch-download in parallel.
- **1-Tap HD Thumbnail Saver:** Downloads the highest-resolution cover image (automatically checking YouTube `maxresdefault.jpg`) straight to your folder & Android Gallery.
- **Smart Web & Browser HD Sniffer:** Unlocks protected/mirror HLS (`.m3u8`) and embedded HD streams automatically on both Desktop and Android, plus optional browser/in-app social login cookies for private Instagram & Facebook media.
- **Per-Video Save Folder Override:** Uses your default Settings folder automatically, with an optional per-video / per-playlist folder picker right before downloading.

### 🌐 IDM-Style Chrome / Edge / Brave Extension (`v1.1.0`)
- **Live Passive HD Stream Capture:** Monitors playing videos via Manifest V3 `webRequest`, lights up a live count badge on the toolbar icon, and lists captured **HLS Master**, **HLS**, **DASH**, and **MP4** streams with 1-click **Grab HD** buttons.
- **Automatic Header & Title Pass-Through:** Passes the exact browser `Referer`, `User-Agent`, and tab title straight into VeloGrab Desktop so protected streams download cleanly.
- **Instant Bridge + Auto-Launch:** Sends links instantly over local loopback (`127.0.0.1:47391`) when VeloGrab Desktop is open, or auto-launches VeloGrab via the `velograb://` Windows URI protocol when closed.
- **Right-Click Menu & Hotkey:** Right-click any page, link, or video element → **Send link to VeloGrab Desktop**, or press **`Alt+Shift+V`**.

### 📡 2-Way Local Wi-Fi File Beam *(Zero Data, Zero USB)*
- **PC → Phone Beam:** Click **Beam** on any completed PC download to start a temporary token-secured local Wi-Fi server and display a QR code — scan it with VeloGrab Mobile to transfer the file at full local Wi-Fi speed (**0 MB internet data**).
- **Phone → PC Beam:** Click **Receive** on VeloGrab Desktop to show a Receive QR, then tap **Beam** (or **Send to PC** for *any* file) on Android to stream files directly into your PC's Downloads folder.
- **Hotspot & Multi-Adapter Smart Detection:** Automatically detects your real active Wi-Fi / Phone Hotspot IP via Windows' default route (skipping VirtualBox / WSL virtual adapters), includes live adapter IP chips, and offers a **1-click Windows Firewall Allow** button.
- **Browser Fallback:** Scanning with a regular phone camera opens a sleek built-in dark VeloGrab web transfer page.

### 🔔 Creator & Playlist Watchlist
- **Follow Creators & Playlists:** Pin any YouTube `@channel` or playlist from the **Watchlist** tab — or tap **Follow Creator / Follow Playlist** right after extracting any video on Home.
- **Auto-Check New Uploads:** Checks followed feeds automatically on launch (or manually via **Check All**), highlights unseen uploads with glowing **`NEW`** badges, and sends OS alerts when new content drops.
- **1-Tap Quick Grab:** Choose a preferred quality preset (`1080p MP4`, `720p MP4`, `MP3 320k`, `MP3 192k`) and grab all new uploads in one tap.

### 🔒 Private Vault & Privacy Controls
- **PIN-Locked Separation:** Toggle **Save to Private Vault** right after extracting any video or playlist to keep it completely hidden from the normal Download Center, Home live banner, and active badge counts.
- **Android Biometrics (Fingerprint / Face Unlock):** Unlock Private Vault effortlessly using native Android `BiometricPrompt`, with seamless fallback to your 4–6 digit PIN.
- **Auto-Lock + Manual Lock:** Configure automatic locking (**On Tab Leave**, **After 1 min**, **After 5 min**, or **Minimize Only**) alongside a **Manual Lock Vault** button.
- **Discreet Notifications & Smart Auto-Vault:** Private downloads mask titles in OS notifications (`1 private file saved to Vault`) and offer optional **Smart Auto-Vault** pre-toggling in Settings.

### 📊 Modern Glassmorphism Download Center & Telemetry
- **Full Download Control:** Real **Pause & Resume** (preserves `.part` files with `--continue`), filter pills (`All`, `Downloading`, `Paused`, `Completed`, `Cancelled`, `Failed`), live speed (`MB/s`), remaining time (`ETA`), simultaneous queue limit (`1–4`), and per-download speed caps.
- **Persistent Data Usage Tracker (`MB / GB`):** Tracks **This Month**, **All-Time Data**, **Files Saved**, and separate **Wi-Fi Beam (0 Data)** transfers in both Download Center and Settings (with a reset option).
- **Portrait-Locked Custom QR Scanner (Android):** Upright dark viewfinder with animated scan beam, flashlight toggle, and haptic feedback — works for Video Link QRs, PC → Phone Beam QRs, and Phone → PC Receive QRs.
- **Customizable UI & Auto-Updates:** Smooth 60/120 FPS glassmorphism UI with **4 live Accent Themes** (*Indigo*, *Emerald*, *Rose*, *Amber*), Smart Clipboard Detection, Android Share-to-Extract, and built-in GitHub Releases update checking.

---

## 🧩 Chrome Extension Setup

1. Install and launch **VeloGrab Desktop** once (registers the `velograb://` protocol automatically).
2. Open `chrome://extensions` (or `edge://extensions` / `brave://extensions`).
3. Enable **Developer mode** (top-right).
4. Click **Load unpacked** and select the [`chrome-extension/`](chrome-extension/) folder.
5. Pin **VeloGrab** to your browser toolbar and enjoy 1-click sends + live HD stream capture!

---

## 🏗️ Project Structure

```text
MP3-MP4-downloader/
├── flutter-app/                  # Unified Flutter Desktop (Windows) & Android Mobile App
│   ├── lib/
│   │   ├── models/               # MediaInfo, DownloadTask, PlaylistInfo, WatchlistItem
│   │   ├── services/             # Desktop/Android engines, DesktopBridge, LanBeamServer,
│   │   │                         # SmartWebExtractor, FormatParser, UpdateChecker
│   │   ├── state/                # AppController (queue, vault, watchlist, data stats)
│   │   └── ui/                   # Glassmorphic views, PIN/Biometric & QR Beam dialogs
│   ├── android/                  # Kotlin native bridge (youtubedl-android, BiometricPrompt,
│   │                             # Portrait QrScannerActivity, ForegroundService, Sniffer)
│   ├── windows/installer/        # Inno Setup 6 script (VeloGrab.iss)
│   └── test/                     # Unit test suite
├── chrome-extension/             # Manifest V3 Chrome/Edge/Brave HD Stream Capture Extension
├── backend/                      # Optional legacy Node.js Express API server
└── frontend/                     # Optional legacy React + Vite web client
```

---

## 🛠️ Build from Source

### Prerequisites
- **Flutter SDK** (3.x / Dart 3.13+)
- **Windows:** Visual Studio with *Desktop development with C++* + [Inno Setup 6](https://jrsoftware.org/isinfo.php) (for `.exe` setup packaging)
- **Android:** Android SDK + JDK 17

### Run & Test
```bash
git clone https://github.com/TharushaAkash/MP3-MP4-downloader.git
cd MP3-MP4-downloader/flutter-app

flutter pub get
flutter analyze
flutter test
```

### Build Releases
```bash
# Windows Desktop Release (keeps full Material Icons font)
flutter build windows --release --no-tree-shake-icons

# Android Split APKs (arm64-v8a + armeabi-v7a)
flutter build apk --release --split-per-abi --no-tree-shake-icons
```

---

## 👤 Author & Contributors

- **Developer:** [Tharusha Akash (@TharushaAkash)](https://github.com/TharushaAkash)
- **Contributor:** [@nadeesh-d](https://github.com/nadeesh-d)

## 📝 License

Licensed under the **ISC License**. Issues, feature ideas, and pull requests are always welcome on [GitHub Issues](https://github.com/TharushaAkash/MP3-MP4-downloader/issues).
