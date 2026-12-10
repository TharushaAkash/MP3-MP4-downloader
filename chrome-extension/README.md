# VeloGrab Chrome / Edge / Brave Extension (v1.2.0)

IDM-style live HD stream sniffer and token-authenticated companion for **VeloGrab Desktop** — auto-captures protected `.m3u8`, `.mpd`, and `.mp4` streams with browser `Referer` & `User-Agent` headers, or sends any page/playlist directly into VeloGrab Desktop.

## Security & Features
- **Strict Bridge Security (v1.2.0):** Pinned official Extension ID (`oimgemffphakbnhemoefpefplidmfpgd`) + `X-VeloGrab-Token` authentication (`chrome.storage.local`) so unauthorized websites cannot inject links into VeloGrab Desktop.
- **IDM-Style Live HD Stream Capture:** Passively monitors playing videos in the background (`webRequest`), lights up a live count badge on the toolbar icon, and lists every captured `HLS MASTER`, `HLS`, `DASH`, and `MP4` stream with 1-click **Grab HD** buttons.
- **Right-Click Context Menu & Shortcut:** Right-click any page, link, or video → **Send link to VeloGrab Desktop**, or press `Alt+Shift+V`.

## How to Install & Pair (30 seconds)
1. Install and open **VeloGrab Desktop** once.
2. Open Chrome (or Edge / Brave) → `chrome://extensions` → enable **Developer mode** → **Load unpacked** → select this `chrome-extension` folder.
   - *Updating from an older version?* Click the **Reload (↻)** icon on the VeloGrab card.
3. In **VeloGrab Desktop → Settings → Browser Extension Bridge Security**, click **Copy Token**.
4. Click the **VeloGrab** toolbar icon in Chrome, paste the token, and click **Pair** — done!
