# MP3 & MP4 Downloader (Flutter — Android & Desktop)

Cross-platform **on-device** media downloader built with Flutter. Runs `yt-dlp` + `FFmpeg` directly on the user's device using their own internet connection — **no backend server, no YouTube cookies, no cloud IP 429 blocks.**

## Supported Platforms
- **Android** — Powered by bundled `youtubedl-android` (`yt-dlp` + `FFmpeg` + `Aria2c`), supports Android Share Sheet (share directly from YouTube app), MediaStore gallery scanning, and in-app `yt-dlp` updates.
- **Windows / macOS / Linux Desktop** — Runs local `yt-dlp` + `FFmpeg` + `Deno` via `Process.start`, with a **one-click Auto-Install Tools** button built right into the app.

## Features
- Works with **YouTube, Facebook, Instagram, TikTok, X/Twitter, Vimeo, Reddit, SoundCloud & 1,000+ sites**
- Rich video preview: thumbnail, platform badge, max resolution, duration, channel, views, likes, comments, upload date, description
- All available video qualities (`8K`, `4K`, `2K`, `1080p60`, `1080p`, `720p`, `480p`, `360p`, etc.) + **MP3 (320 / 256 / 192 / 128 kbps)** & **Original M4A / Opus**
- Clear download size, resolution, FPS, bitrate, and codecs per quality
- Live download manager with `%` progress bar, speed (`MB/s`), ETA, cancellation, and saved history
- 15-minute metadata cache for instant repeat lookups

## Build & Run

### Android APK
```bash
cd flutter-app
flutter pub get
flutter build apk --release
# Output: build/app/outputs/flutter-apk/app-release.apk
```
*(Or connect an Android phone with USB debugging and run `flutter run`.)*

### Windows Desktop `.exe`
Requires **Visual Studio 2022** with the **"Desktop development with C++"** workload installed.
```bash
cd flutter-app
flutter pub get
flutter run -d windows
# Or build release bundle:
flutter build windows --release
```
On first launch on Windows, click **"Auto-Install Tools"** in the app banner or Settings — it automatically downloads `yt-dlp.exe`, `deno.exe`, and `ffmpeg.exe`.
