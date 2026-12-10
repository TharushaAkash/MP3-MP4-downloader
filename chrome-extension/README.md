# VeloGrab Chrome / Edge / Brave Extension (v1.1.0)

IDM-style live HD stream sniffer and 1-click companion for **VeloGrab Desktop** — auto-captures protected `.m3u8`, `.mpd`, and `.mp4` streams with browser `Referer` & `User-Agent` headers, or sends any page/playlist directly into VeloGrab Desktop.

## Features
- **IDM-Style Live HD Stream Capture:** Passively monitors playing videos in the background (`webRequest`), lights up a live count badge on the toolbar icon, and lists every captured `HLS MASTER`, `HLS`, `DASH`, and `MP4` stream with 1-click **Grab HD** buttons (automatically passing `Referer`, `User-Agent`, and page title to VeloGrab Desktop!).
- **1-Click Toolbar Popup:** Detects the active tab & embedded videos, shows live Desktop connection status.
- **Right-Click Context Menu:** Right-click any page, hyperlink, or video element → **Send link to VeloGrab Desktop**.
- **Keyboard Shortcut:** Press `Alt+Shift+V` on any video page to send it straight to VeloGrab Desktop.
- **Auto-Launch:** Uses `http://127.0.0.1:47391` when VeloGrab is open and falls back to `velograb://` protocol to auto-launch VeloGrab when closed.

## How to Install / Update (15 seconds)
1. Install or open **VeloGrab Desktop** once (this automatically registers the `velograb://` protocol).
2. Open Chrome (or Edge / Brave) and go to `chrome://extensions` (or `edge://extensions`).
3. Turn **ON** **Developer mode** (top-right toggle).
4. Click **Load unpacked** and select this `chrome-extension` folder (`D:\projects\MP3_downloader\chrome-extension`).
   - *Updating from v1.0.0?* Just click the **Reload (↻)** icon on the VeloGrab card in `chrome://extensions`.
5. Pin **VeloGrab** to your toolbar and enjoy!
