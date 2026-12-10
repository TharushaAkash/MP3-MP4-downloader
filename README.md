<div align="center">
  <img src="flutter-app/assets/logo.png" alt="VeloGrab Logo" width="110" />

  <h1>VeloGrab — Cross-Platform Media &amp; Local Share Studio</h1>

  <p>
    <strong>100% On-Device 4K Video, Playlist, 320 kbps MP3 Downloader &amp; High-Speed LAN File Share Ecosystem</strong><br/>
    Windows Desktop • Android Mobile • Chrome / Edge / Brave Companion Extension
  </p>

  <p>
    <a href="https://github.com/TharushaAkash/MP3-MP4-downloader/releases/latest">
      <img src="https://img.shields.io/github/v/release/TharushaAkash/MP3-MP4-downloader?style=for-the-badge&color=6366F1&label=Latest%20Release" alt="Latest Release" />
    </a>
    <img src="https://img.shields.io/badge/Windows-Desktop%20App-06B6D4?style=for-the-badge&logo=windows" alt="Windows Desktop" />
    <img src="https://img.shields.io/badge/Android-Mobile%20App-10B981?style=for-the-badge&logo=android" alt="Android Mobile" />
    <img src="https://img.shields.io/badge/Chrome%20%7C%20Edge%20%7C%20Brave-MV3%20v1.2.0-A855F7?style=for-the-badge&logo=googlechrome" alt="Chrome Extension" />
    <img src="https://img.shields.io/badge/Security-SHA--256%20%2B%20Token%20Auth-10B981?style=for-the-badge&logo=shield" alt="Security Verified" />
    <img src="https://img.shields.io/badge/Engine-100%25%20On--Device%20yt--dlp%20%2B%20FFmpeg-F59E0B?style=for-the-badge" alt="On-Device Engine" />
  </p>

  <p>
    <a href="#-download">Download</a> •
    <a href="#-security--integrity-architecture">Security</a> •
    <a href="#-key-features">Key Features</a> •
    <a href="#-veloshare-device-files--clipboard-share">VeloShare</a> •
    <a href="#-chrome-extension-setup">Extension</a> •
    <a href="#-project-structure">Structure</a> •
    <a href="#-build-from-source">Build</a>
  </p>
</div>

---

## 🚀 Why VeloGrab?

**VeloGrab** is a modern, security-hardened, privacy-first media downloader & local file-sharing ecosystem built with **Flutter** and powered **100% on-device** by `yt-dlp` and `FFmpeg` — meaning **no cloud bottlenecks, no speed caps, and no third-party servers tracking your links or files**.

Windows Desktop, Android Mobile, and the hardened Chrome Extension work together seamlessly: capture live HD streams in your browser with token-authenticated local bridging, schedule off-peak downloads, verify every saved file with automatic **SHA-256 cryptographic hashing**, follow favorite creators, and beam media or any device files & clipboard text between PC and phone over local Wi-Fi with **zero internet data and zero USB cables**.

---

## 📦 Download

Grab the latest ready-to-install builds from [**GitHub Releases**](https://github.com/TharushaAkash/MP3-MP4-downloader/releases/latest):

| Platform | Package | Notes |
| :--- | :--- | :--- |
| **Windows (64-bit)** | `VeloGrab-Setup-v1.0.1.exe` | Full installer with `velograb://` protocol, **Explorer Right-Click `Send with VeloGrab Share`**, native Drag & Drop, and auto-install for `yt-dlp`, `FFmpeg`, and `Deno` |
| **Android (64-bit)** | `VeloGrab-v1.0.1-Android-arm64.apk` | **Recommended** for all modern Android phones (Android 9–17) |
| **Android (32-bit)** | `VeloGrab-v1.0.1-Android-arm32.apk` | For older 32-bit Android devices |
| **Chrome / Edge / Brave** | `VeloGrab-Chrome-Extension-v1.2.0.zip` | **v1.2.0** hardened MV3 extension with pinned ID & `X-VeloGrab-Token` auth — unpack & load via `chrome://extensions` |

---

## 🛡️ Security & Integrity Architecture

Security and user privacy are engineered into every layer of VeloGrab — from browser-to-desktop communication to local Wi-Fi transfers and file integrity verification:

### 🔐 Hardened Localhost Desktop Bridge (`127.0.0.1:47391`)
- **Zero `CORS: *` — Strict Origin & Host Allow-List:** Rejects all regular website origins (`http://`, `https://`), spoofed `Host` headers, and unrecognized extensions. Only requests from the cryptographically pinned VeloGrab Extension ID (`oimgemffphakbnhemoefpefplidmfpgd`) are accepted.
- **256-Bit Token Authentication (`X-VeloGrab-Token`):** Generates a cryptographically secure random token stored locally (`bridge_token.key`) and verified in **constant time** on every `/extract` request (`401 Unauthorized` if missing or invalid). Includes **Copy**, **Regenerate**, and **Revoke** controls directly in Desktop Settings.
- **Rate Limiting & Payload Caps:** Sliding-window rate limiter (**1 req/sec**, **15 req/min** → `429 Too Many Requests`), strict **16 KB** JSON body cap (`413 Payload Too Large`), `POST`-only enforcement, and sanitized error messages that never leak stack traces or local file paths.
- **SSRF & Header Injection Defense:** Strictly validates submitted URLs (`http`/`https` only), blocks `localhost`, loopback, RFC-1918 private LAN, link-local, and cloud metadata IPs, and strips CRLF injection sequences from forwarded browser headers.
- **Loopback-Only Isolation:** Binds strictly to `127.0.0.1` (`shared: false`) — never `0.0.0.0` — so external devices on your network cannot reach the desktop bridge.

### ✅ Automatic SHA-256 Cryptographic File Verification
- **FIPS 180-4 Streaming Hasher:** Every completed media download, Downloads Wi-Fi Beam transfer, and VeloShare transfer is automatically hashed in a background Dart isolate using a zero-dependency streaming SHA-256 engine.
- **Instant `Verified` Badge & Live Re-Verify:** Verified files display an emerald **`Verified`** pill. Click it at any time to inspect the full SHA-256 digest, copy the hash, or run a live **Re-Verify** check against disk to confirm zero corruption or tampering.

### ⚡ Hardened Local Wi-Fi Transfers (VeloShare & Wi-Fi Beam)
- **Dual-Layer Session Auth:** Every VeloShare session requires both a **128-bit cryptographic route token** and a **48-bit `X-VeloShare-Key` header** verified in constant time.
- **Strict Staged-File Whitelisting:** Files are served strictly by staged index — arbitrary filesystem paths and directory traversal (`../`) are impossible.
- **Auto-Expiring Ephemeral Sessions:** Share sessions automatically expire after **10 minutes of inactivity**, enforce a **256 KB** clipboard payload cap, protect existing files from overwrites via safe unique numbering, and reject browser origins (`403`) on single-instance local `/share` forwarding.

### 🔒 100% On-Device Privacy & Biometric Private Vault
- **Zero Cloud Tracking:** No telemetry, no analytics, and no remote download proxies — your URLs, cookies, and files never leave your own devices.
- **PIN + Native Android Biometrics (`BiometricPrompt`):** Lock sensitive downloads inside the separate **Private Vault** with Fingerprint / Face Unlock, configurable auto-lock (**On Tab Leave**, **1 min**, **5 min**, **Minimize Only**), manual lock button, discreet OS notifications, and optional **Smart Auto-Vault**.

---

## ✨ Key Features

### ⚡ VeloShare — Device Files & Clipboard Share *(Dedicated Tab)*
A standalone, ultra-fast local file & clipboard transfer studio — **100% separate** from your Media Downloads and Wi-Fi Beam history:
- **Any Device Files & Multi-File Staging:** Share photos, videos, APKs, ZIPs, PDFs, or documents between **PC ↔ Phone** and **Phone ↔ PC** via QR scan with **0 MB internet data**.
- **Instant Clipboard & Text Share:** Send links, notes, or code snippets in either direction — received clipboard text is **automatically copied** to the receiving device's clipboard.
- **Windows Native Drag & Drop:** Drag and drop one or more files from anywhere in Windows straight onto the VeloGrab window to stage them immediately in VeloShare.
- **Windows Explorer Right-Click Menu:** Right-click any file in *This PC*, Desktop, or any folder → **`Send with VeloGrab Share`** to launch VeloGrab straight onto the Share tab (or seamlessly queue into the already-open window).
- **512 KB Zero-Buffer Streaming:** Raw unbuffered HTTP streaming (`bufferOutput = false`, `autoUncompress = false`) delivers full local Wi-Fi throughput with live `MB/s` speed, progress tracking, SHA-256 verification, dedicated `VeloShare/` output folder, and separate VeloShare History.

### 🎬 Universal 4K Video, Playlist, Scheduler & Studio MP3 Engine
- **Up to 4K / 8K & 60 FPS Video:** Automatically merges best video + AAC audio into faststart `.mp4` files using bundled `FFmpeg`.
- **Studio-Grade MP3 & Audio:** Extract **320 / 256 / 192 / 128 kbps MP3** or lossless `M4A`/`Opus`, with automatic **Album Cover Art & ID3 Music Tags** embedding.
- **Post-Extract Download Scheduler:** Queue any extracted video or playlist for later — pick **Night Off-Peak (12:05 AM)**, **+30m**, **+1h**, **+3h**, or any custom date & time, with live countdown pills and 1-tap **Start Now** / **Cancel**.
- **Smart YouTube Playlist Support:** Auto-detects playlist links, lets you tick/untick exact tracks, choose a quality preset, and batch-download in parallel.
- **1-Tap HD Thumbnail Saver & Per-Video Save Folder:** Save full-res `maxresdefault.jpg` thumbnails to your folder/Gallery and optionally override your default Settings download folder per video.
- **Smart Web Sniffer & Enhanced Social Cookies:** Unlocks protected HLS (`.m3u8`) and embedded HD streams on both Desktop and Android, featuring Desktop Chrome UA login and direct **`Import cookies.txt`** support on Android Settings for private Instagram & Facebook media.

### 🌐 IDM-Style Chrome / Edge / Brave Extension (`v1.2.0`)
- **Live Passive HD Stream Capture:** Monitors playing videos via Manifest V3 `webRequest`, lights up a live count badge on the toolbar icon, and lists captured **HLS Master**, **HLS**, **DASH**, and **MP4** streams with 1-click **Grab HD** buttons.
- **Token-Authenticated Local Bridge + Auto-Launch:** Sends links + exact `Referer`/`User-Agent`/title over the hardened `127.0.0.1:47391` bridge using your `X-VeloGrab-Token`, or auto-launches VeloGrab Desktop via `velograb://` when closed.
- **Right-Click Menu & Hotkey:** Right-click any page, link, or video element → **Send link to VeloGrab Desktop**, or press **`Alt+Shift+V`**.

### 📡 2-Way Downloads Wi-Fi File Beam *(Zero Data, Zero USB)*
- **PC ↔ Phone Media Beam:** Click **Beam** on any completed PC download or **Receive** on Desktop to beam downloaded media in both directions over local Wi-Fi with automatic SHA-256 verification.
- **Hotspot & Multi-Adapter Smart Detection:** Automatically resolves your active Wi-Fi / Phone Hotspot IP via Windows' default route (skipping VirtualBox / WSL adapters), offers live adapter IP chips, and provides a **1-click Windows Firewall Allow** button covering ports **`47392–47395`** (and clearing conflicting inbound block rules).
- **Browser Fallback:** Scanning with a regular phone camera opens a sleek built-in dark VeloGrab web transfer page.

### 🔔 Creator & Playlist Watchlist
- **Follow Creators & Playlists:** Pin any YouTube `@channel` or playlist from the **Watchlist** tab — or tap **Follow Creator / Follow Playlist** right after extracting any video on Home.
- **Auto-Check New Uploads & 1-Tap Quick Grab:** Automatically checks feeds on launch, highlights unseen uploads with glowing **`NEW`** badges, sends OS alerts, and grabs new drops in one tap using your preferred quality preset (`1080p MP4`, `720p MP4`, `MP3 320k`, `MP3 192k`).

### 📊 Modern Glassmorphism Download Center & Telemetry
- **Full Download Control:** Real **Pause & Resume** (`--continue`), filter pills (`All`, `Downloading`, `Scheduled`, `Paused`, `Completed`, `Cancelled`, `Failed`), live speed (`MB/s`), remaining time (`ETA`), simultaneous queue limit (`1–4`), and per-download speed caps.
- **Persistent Data Usage Tracker (`MB / GB`):** Tracks **This Month**, **All-Time Data**, **Files Saved**, and separate **Wi-Fi Beam (0 Data)** transfers in Download Center and Settings.
- **Portrait-Locked Custom QR Scanner (Android):** Upright dark viewfinder with animated scan beam, flashlight toggle, and haptic feedback — automatically routes Video Link QRs, Downloads Wi-Fi Beam QRs, and VeloShare QRs.
- **Customizable UI & Auto-Updates:** Smooth 60/120 FPS glassmorphism UI with **4 live Accent Themes** (*Indigo*, *Emerald*, *Rose*, *Amber*), Smart Clipboard Detection, Android Share-to-Extract, and built-in GitHub Releases update checking.

---

## 🧩 Chrome Extension Setup

1. Install and launch **VeloGrab Desktop** once (registers `velograb://`, Explorer `Send with VeloGrab Share`, and generates your unique 256-bit bridge token).
2. Open `chrome://extensions` (or `edge://extensions` / `brave://extensions`).
3. Enable **Developer mode** (top-right).
4. Click **Load unpacked** and select the [`chrome-extension/`](chrome-extension/) folder (pinned Extension ID: `oimgemffphakbnhemoefpefplidmfpgd`).
5. Pair once: in VeloGrab Desktop go to **Settings → Desktop Bridge Security → Copy Token**, click the **VeloGrab** toolbar icon, and paste the token into **Bridge Token → Save**.

---

## 🏗️ Project Structure

```text
MP3-MP4-downloader/
├── flutter-app/                  # Unified Flutter Desktop (Windows) & Android Mobile App
│   ├── lib/
│   │   ├── models/               # MediaInfo, DownloadTask, PlaylistInfo, WatchlistItem
│   │   ├── services/             # Desktop/Android engines, Hardened DesktopBridge,
│   │   │                         # VeloShareServer, LanBeamServer, Sha256Hasher,
│   │   │                         # SmartWebExtractor, FormatParser, UpdateChecker
│   │   ├── state/                # AppController (queue, scheduler, vault, VeloShare, watchlist)
│   │   └── ui/                   # Glassmorphic views (Extract, Downloads, VeloShare,
│   │                             # Watchlist, Settings, About, PIN/Biometric & QR dialogs)
│   ├── android/                  # Kotlin native bridge (youtubedl-android, BiometricPrompt,
│   │                             # Portrait QrScannerActivity, ForegroundService, Sniffer, Cookies)
│   ├── windows/
│   │   ├── runner/               # Native Win32 WM_DROPFILES Drag & Drop channel
│   │   └── installer/            # Inno Setup 6 script (VeloGrab.iss + Explorer context menu)
│   └── test/                     # Unit & loopback integration test suite (17 tests)
├── chrome-extension/             # Hardened Manifest V3 Extension v1.2.0 (pinned ID + token auth)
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
# Windows Desktop Release (preserves full Material Icons font)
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
