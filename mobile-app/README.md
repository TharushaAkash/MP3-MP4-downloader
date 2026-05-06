# Mobile App (React Native / Expo)

This folder contains a new React Native frontend (JSX) connected to your existing backend.

## 1) Install dependencies

```bash
cd mobile-app
npm install
```

## 2) Configure backend URL

Copy `.env.example` to `.env` and set your LAN IP:

```env
EXPO_PUBLIC_API_BASE=http://YOUR_PC_IP:5000
```

Use your computer's IPv4, not localhost, when testing on a physical phone.

## 3) Run app

```bash
npm start
```

Then open with Expo Go (Android/iOS) or emulator.

## Backend endpoints used

- `POST /api/url` for formats
- `GET /api/url?url=...&format_id=...&type=mp3|mp4` for download
- `GET /api/health` for connectivity checks

## Notes

- Backend must be running on port `5000`.
- Keep `yt-dlp` configured in backend `.env` (`YTDLP_PATH`).
