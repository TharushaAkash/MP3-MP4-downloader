import { spawn } from "child_process";
import fs from "fs";
import os from "os";
import path from "path";

const YTDLP_BIN = process.env.YTDLP_PATH?.trim() || 'yt-dlp';
const BGUTIL_SCRIPT = '/opt/bgutil/server/build/main.js';
const HAS_BGUTIL = fs.existsSync(BGUTIL_SCRIPT);

// In-memory LRU-style metadata cache (15 min TTL, max 100 URLs) for instant repeat lookups
const INFO_CACHE_TTL_MS = 15 * 60 * 1000;
const INFO_CACHE_MAX_SIZE = 100;
const infoCache = new Map();

function getCachedInfo(url) {
    const entry = infoCache.get(url);
    if (!entry) return null;
    if (Date.now() > entry.expiresAt) {
        infoCache.delete(url);
        return null;
    }
    // Refresh recency
    infoCache.delete(url);
    infoCache.set(url, entry);
    return entry.data;
}

function setCachedInfo(url, data) {
    if (infoCache.size >= INFO_CACHE_MAX_SIZE) {
        const oldestKey = infoCache.keys().next().value;
        infoCache.delete(oldestKey);
    }
    infoCache.set(url, { data, expiresAt: Date.now() + INFO_CACHE_TTL_MS });
}

/**
 * Resolves YouTube cookies from environment variables, Render Secret Files, or local cookies.txt,
 * and writes a writable per-invocation copy in os.tmpdir() so read-only secret mounts and
 * concurrent yt-dlp processes never conflict.
 */
function prepareTempCookiesFile() {
    let cookieContent = null;

    if (process.env.YOUTUBE_COOKIES_BASE64?.trim()) {
        cookieContent = Buffer.from(process.env.YOUTUBE_COOKIES_BASE64.trim(), 'base64').toString('utf8');
    } else if (process.env.YOUTUBE_COOKIES?.trim()) {
        const raw = process.env.YOUTUBE_COOKIES;
        cookieContent = raw.includes('\n') ? raw : raw.replace(/\\n/g, '\n').replace(/\\t/g, '\t');
    } else {
        const candidatePaths = [
            process.env.YTDLP_COOKIES_PATH?.trim(),
            '/etc/secrets/cookies.txt',
            path.join(process.cwd(), 'cookies.txt'),
        ].filter(Boolean);

        for (const candidate of candidatePaths) {
            if (fs.existsSync(candidate)) {
                cookieContent = fs.readFileSync(candidate, 'utf8');
                break;
            }
        }
    }

    if (!cookieContent || !cookieContent.trim()) {
        return { cookiesPath: null, cleanup: () => {} };
    }

    const tempCookiesPath = path.join(
        os.tmpdir(),
        `ytdlp_cookies_${process.pid}_${Date.now()}_${Math.random().toString(36).slice(2)}.txt`
    );
    fs.writeFileSync(tempCookiesPath, cookieContent, { mode: 0o600 });

    let cleaned = false;
    const cleanup = () => {
        if (cleaned) return;
        cleaned = true;
        try {
            if (fs.existsSync(tempCookiesPath)) {
                fs.unlinkSync(tempCookiesPath);
            }
        } catch (err) {
            console.error("Failed to remove temp cookies file:", err.message);
        }
    };

    return { cookiesPath: tempCookiesPath, cleanup };
}

function buildYtDlpArgs(cookiesPath) {
    const args = [
        '--no-update',
        '--no-playlist',
        '--socket-timeout', '15',
        // Enable Deno (primary) and Node.js (fallback) runtimes for YouTube's EJS challenge solver
        '--js-runtimes', 'deno',
        '--js-runtimes', 'node',
        // Cached locally after first fetch; ensures solver stays current if YouTube updates its player
        '--remote-components', 'ejs:github',
    ];

    if (cookiesPath) {
        args.push('--cookies', cookiesPath);
    }

    if (process.env.YTDLP_PROXY?.trim()) {
        args.push('--proxy', process.env.YTDLP_PROXY.trim());
    }

    const youtubeExtractorArgs = [];
    if (process.env.YTDLP_PLAYER_CLIENTS?.trim()) {
        youtubeExtractorArgs.push(`player_client=${process.env.YTDLP_PLAYER_CLIENTS.trim()}`);
    } else if (HAS_BGUTIL) {
        // With bgutil PO Token provider running locally, default + mweb unlocks full HD (480p-4K) & audio streams
        youtubeExtractorArgs.push('player_client=default,mweb');
    }

    if (process.env.YTDLP_PO_TOKEN?.trim()) {
        youtubeExtractorArgs.push(`po_token=${process.env.YTDLP_PO_TOKEN.trim()}`);
    }

    if (youtubeExtractorArgs.length > 0) {
        args.push('--extractor-args', `youtube:${youtubeExtractorArgs.join(';')}`);
    }

    return args;
}

function formatDuration(seconds) {
    const total = Math.floor(Number(seconds) || 0);
    if (total <= 0) return '';
    const hrs = Math.floor(total / 3600);
    const mins = Math.floor((total % 3600) / 60);
    const secs = total % 60;
    const pad = (n) => String(n).padStart(2, '0');
    return hrs > 0 ? `${hrs}:${pad(mins)}:${pad(secs)}` : `${mins}:${pad(secs)}`;
}

function normalizePlatform(extractorKey = '') {
    const key = String(extractorKey).toLowerCase();
    if (key.includes('youtube')) return 'YouTube';
    if (key.includes('facebook')) return 'Facebook';
    if (key.includes('instagram')) return 'Instagram';
    if (key.includes('tiktok')) return 'TikTok';
    if (key.includes('twitter') || key.includes('x')) return 'X / Twitter';
    if (key.includes('vimeo')) return 'Vimeo';
    if (key.includes('reddit')) return 'Reddit';
    return extractorKey || 'Web';
}

function friendlyCodec(codec = '') {
    const c = String(codec).toLowerCase();
    if (!c || c === 'none') return '';
    if (c.startsWith('avc1') || c.includes('h264')) return 'H.264';
    if (c.startsWith('vp9') || c.startsWith('vp09')) return 'VP9';
    if (c.startsWith('av01')) return 'AV1';
    if (c.startsWith('hev1') || c.startsWith('hvc1') || c.includes('h265')) return 'HEVC';
    if (c.startsWith('mp4a') || c.includes('aac')) return 'AAC';
    if (c.includes('opus')) return 'Opus';
    if (c.includes('mp3')) return 'MP3';
    return c.split('.')[0].toUpperCase();
}

function pickBestThumbnail(data) {
    if (Array.isArray(data.thumbnails) && data.thumbnails.length > 0) {
        const httpsThumbs = data.thumbnails.filter((t) => t?.url && /^https?:\/\//i.test(t.url));
        const sorted = [...httpsThumbs].sort((a, b) => {
            const areaA = (a.width || 0) * (a.height || 0);
            const areaB = (b.width || 0) * (b.height || 0);
            if (areaB !== areaA) return areaB - areaA;
            return (b.preference || 0) - (a.preference || 0);
        });
        if (sorted[0]?.url) return sorted[0].url;
    }
    return data.thumbnail || null;
}

function estimateFormatBytes(format, duration) {
    if (format.filesize && format.filesize > 0) return Math.round(format.filesize);
    if (format.filesize_approx && format.filesize_approx > 0) return Math.round(format.filesize_approx);
    const bitrateKbps = format.tbr || format.vbr || format.abr;
    if (bitrateKbps && duration > 0) {
        return Math.round((bitrateKbps * 1000 * duration) / 8);
    }
    return null;
}

function parseHeight(format) {
    if (format.height && format.height > 0) return Number(format.height);
    const note = `${format.format_note || ''} ${format.resolution || ''}`;
    const match = note.match(/(\d{3,4})p/i) || note.match(/\d+x(\d{3,4})/i);
    return match ? Number(match[1]) : 0;
}

function videoTierInfo(height) {
    if (height >= 2160) return { label: '4K Ultra HD', badge: '4K' };
    if (height >= 1440) return { label: '2K Quad HD', badge: '2K' };
    if (height >= 1080) return { label: 'Full HD', badge: 'Full HD' };
    if (height >= 720) return { label: 'HD', badge: 'HD' };
    if (height >= 480) return { label: 'Standard HD', badge: 'SD' };
    if (height > 0) return { label: 'Data Saver', badge: 'Low' };
    return { label: 'Video', badge: '' };
}

function scoreVideoCandidate(format) {
    let score = 0;
    const vcodec = String(format.vcodec || '').toLowerCase();
    const hasAudio = format.acodec && format.acodec !== 'none';

    // Prefer H.264 in MP4 for universal playback & fast stream-copy merging
    if (vcodec.startsWith('avc1') || vcodec.includes('h264')) score += 45;
    else if (vcodec.startsWith('vp9') || vcodec.startsWith('vp09')) score += 25;
    else if (vcodec.startsWith('av01')) score += 15;

    if (format.ext === 'mp4') score += 10;
    if (hasAudio) score += 12; // Progressive stream starts instantly without merging
    if (format.fps) score += Math.min(Number(format.fps), 60) / 10;
    if (format.tbr) score += Math.min(Number(format.tbr), 20000) / 5000;
    if (format.filesize || format.filesize_approx) score += 2;

    return score;
}

function buildCuratedResponse(data, url) {
    const duration = Number(data.duration) || 0;
    const rawFormats = Array.isArray(data.formats) ? data.formats : [];

    // Filter out storyboards, image-only, and DRM-protected streams
    const usableFormats = rawFormats.filter((f) => {
        if (!f || !f.format_id) return false;
        if (f.ext === 'mhtml') return false;
        if (f.format_note && /storyboard/i.test(f.format_note)) return false;
        if (f.has_drm) return false;
        if ((!f.vcodec || f.vcodec === 'none') && (!f.acodec || f.acodec === 'none')) return false;
        return true;
    });

    // Separate native audio streams to estimate merged sizes & offer fastest native audio options
    const nativeAudioStreams = usableFormats
        .filter((f) => (!f.vcodec || f.vcodec === 'none') && f.acodec && f.acodec !== 'none')
        .sort((a, b) => (b.abr || b.tbr || 0) - (a.abr || a.tbr || 0));

    const bestM4aAudio = nativeAudioStreams.find((f) => f.ext === 'm4a' || String(f.acodec).startsWith('mp4a'));
    const bestOpusAudio = nativeAudioStreams.find((f) => f.ext === 'webm' || String(f.acodec).includes('opus'));
    const bestAudioForMerge = bestM4aAudio || nativeAudioStreams[0] || null;
    const bestAudioBytes = bestAudioForMerge ? estimateFormatBytes(bestAudioForMerge, duration) : null;

    // Group video formats by height and select the cleanest best stream per resolution
    const videoByHeight = new Map();
    const unheightedVideos = [];

    for (const f of usableFormats) {
        if (!f.vcodec || f.vcodec === 'none') continue;
        const height = parseHeight(f);
        if (height > 0) {
            const existing = videoByHeight.get(height);
            if (!existing || scoreVideoCandidate(f) > scoreVideoCandidate(existing)) {
                videoByHeight.set(height, f);
            }
        } else {
            unheightedVideos.push(f);
        }
    }

    const sortedHeights = [...videoByHeight.keys()].sort((a, b) => b - a);
    const videoFormats = [];

    for (const height of sortedHeights) {
        const f = videoByHeight.get(height);
        const needsMerge = !f.acodec || f.acodec === 'none';
        const fps = f.fps ? Math.round(Number(f.fps)) : null;
        const videoBytes = estimateFormatBytes(f, duration);
        const totalBytes = videoBytes ? videoBytes + (needsMerge && bestAudioBytes ? bestAudioBytes : 0) : null;
        const tier = videoTierInfo(height);
        const qualityTag = fps && fps >= 50 ? `${height}p${fps}` : `${height}p`;

        videoFormats.push({
            format_id: needsMerge ? `${f.format_id}_merged` : f.format_id,
            quality: qualityTag,
            label: `${tier.label} (${qualityTag})`,
            badge: tier.badge,
            resolution: f.width && f.height ? `${f.width}x${f.height}` : `${height}p`,
            height,
            fps,
            ext: needsMerge ? 'mp4' : (f.ext || 'mp4'),
            type: 'Video',
            vcodec: friendlyCodec(f.vcodec),
            acodec: needsMerge ? (friendlyCodec(bestAudioForMerge?.acodec) || 'AAC') : friendlyCodec(f.acodec),
            filesize: totalBytes,
            hasAudio: true,
            needsMerge,
            instant: !needsMerge,
        });
    }

    // Fallback for non-YouTube sites (e.g., Facebook/Instagram) that omit pixel height
    if (videoFormats.length === 0 && unheightedVideos.length > 0) {
        unheightedVideos.slice(0, 4).forEach((f, idx) => {
            const needsMerge = !f.acodec || f.acodec === 'none';
            videoFormats.push({
                format_id: needsMerge ? `${f.format_id}_merged` : f.format_id,
                quality: f.format_note || f.resolution || (idx === 0 ? 'HD' : `Quality ${idx + 1}`),
                label: f.format_note || (idx === 0 ? 'Best Video' : `Video Option ${idx + 1}`),
                badge: idx === 0 ? 'HD' : '',
                resolution: f.resolution || '',
                height: 0,
                fps: f.fps ? Math.round(Number(f.fps)) : null,
                ext: needsMerge ? 'mp4' : (f.ext || 'mp4'),
                type: 'Video',
                vcodec: friendlyCodec(f.vcodec),
                acodec: needsMerge ? 'AAC' : friendlyCodec(f.acodec),
                filesize: estimateFormatBytes(f, duration),
                hasAudio: true,
                needsMerge,
                instant: !needsMerge,
            });
        });
    }

    // Add a convenient top "Best Quality (Auto)" card when multiple video resolutions exist
    if (videoFormats.length > 1) {
        const top = videoFormats[0];
        videoFormats.unshift({
            format_id: 'best',
            quality: `Best (${top.quality})`,
            label: `Best Quality • ${top.label}`,
            badge: 'Recommended',
            resolution: top.resolution,
            height: top.height,
            fps: top.fps,
            ext: 'mp4',
            type: 'Video',
            vcodec: top.vcodec || 'H.264',
            acodec: top.acodec || 'AAC',
            filesize: top.filesize,
            hasAudio: true,
            needsMerge: top.needsMerge,
            instant: top.instant,
        });
    } else if (videoFormats.length === 0) {
        videoFormats.push({
            format_id: 'best',
            quality: 'Best Quality',
            label: 'Best Available Video (MP4)',
            badge: 'Auto',
            resolution: '',
            height: 0,
            fps: null,
            ext: 'mp4',
            type: 'Video',
            vcodec: 'Auto',
            acodec: 'AAC',
            filesize: null,
            hasAudio: true,
            needsMerge: true,
            instant: false,
        });
    }

    // Curated Audio formats: 3 instant-streaming MP3 presets + fastest native original audio streams
    const estimateMp3Bytes = (kbps) => (duration > 0 ? Math.round((duration * kbps * 1000) / 8) : null);

    const audioFormats = [
        {
            format_id: 'mp3_320',
            quality: '320 kbps',
            label: 'MP3 Studio Quality (320 kbps)',
            badge: 'Best MP3',
            abr: 320,
            ext: 'mp3',
            type: 'Audio',
            acodec: 'MP3',
            filesize: estimateMp3Bytes(320),
            instant: true,
        },
        {
            format_id: 'mp3_192',
            quality: '192 kbps',
            label: 'MP3 High Quality (192 kbps)',
            badge: 'Recommended',
            abr: 192,
            ext: 'mp3',
            type: 'Audio',
            acodec: 'MP3',
            filesize: estimateMp3Bytes(192),
            instant: true,
        },
        {
            format_id: 'mp3_128',
            quality: '128 kbps',
            label: 'MP3 Standard (128 kbps)',
            badge: 'Compact',
            abr: 128,
            ext: 'mp3',
            type: 'Audio',
            acodec: 'MP3',
            filesize: estimateMp3Bytes(128),
            instant: true,
        },
    ];

    if (bestM4aAudio) {
        const abr = Math.round(bestM4aAudio.abr || bestM4aAudio.tbr || 128);
        audioFormats.push({
            format_id: bestM4aAudio.format_id,
            quality: `${abr} kbps`,
            label: `Original M4A Audio (${abr} kbps)`,
            badge: 'Fastest',
            abr,
            ext: bestM4aAudio.ext || 'm4a',
            type: 'Audio',
            acodec: friendlyCodec(bestM4aAudio.acodec) || 'AAC',
            filesize: estimateFormatBytes(bestM4aAudio, duration),
            instant: true,
        });
    }

    if (bestOpusAudio && bestOpusAudio.format_id !== bestM4aAudio?.format_id) {
        const abr = Math.round(bestOpusAudio.abr || bestOpusAudio.tbr || 160);
        audioFormats.push({
            format_id: bestOpusAudio.format_id,
            quality: `${abr} kbps`,
            label: `Original Opus Audio (${abr} kbps)`,
            badge: 'Original',
            abr,
            ext: bestOpusAudio.ext || 'webm',
            type: 'Audio',
            acodec: friendlyCodec(bestOpusAudio.acodec) || 'Opus',
            filesize: estimateFormatBytes(bestOpusAudio, duration),
            instant: true,
        });
    }

    return {
        url,
        id: data.id || null,
        title: data.title || 'Untitled Media',
        thumbnail: pickBestThumbnail(data),
        duration,
        duration_string: data.duration_string || formatDuration(duration),
        uploader: data.uploader || data.channel || data.creator || '',
        channel_url: data.channel_url || data.uploader_url || '',
        view_count: typeof data.view_count === 'number' ? data.view_count : null,
        upload_date: data.upload_date || null,
        platform: normalizePlatform(data.extractor_key || data.extractor),
        // Combined array preserved for backward compatibility with mobile app & existing clients
        formats: [...videoFormats, ...audioFormats],
        videoFormats,
        audioFormats,
    };
}

export default async function getInfo(req, res) {
    let cleanupCookies = () => {};
    try {
        const rawUrl = req.body?.url;
        const forceRefresh = Boolean(req.body?.forceRefresh);
        const url = typeof rawUrl === 'string' ? rawUrl.trim() : '';

        if (!url || !/^https?:\/\//i.test(url)) {
            return res.status(400).json({ error: "Please enter a valid http/https video URL." });
        }

        console.log("BODY RECEIVED:", { url, forceRefresh });

        if (!forceRefresh) {
            const cached = getCachedInfo(url);
            if (cached) {
                return res.status(201).json({ ...cached, cached: true });
            }
        }

        const cookies = prepareTempCookiesFile();
        cleanupCookies = cookies.cleanup;
        const baseArgs = buildYtDlpArgs(cookies.cookiesPath);

        // Using spawn prevents command injection vulnerabilities
        const ytDlp = spawn(YTDLP_BIN, [...baseArgs, '--skip-download', '-J', url]);
        let stdoutData = '';
        let stderrData = '';

        ytDlp.on('error', (err) => {
            cleanupCookies();
            console.error(`Subprocess error: ${err}`);
            if (!res.headersSent) {
                res.status(500).json({ error: "Failed to start yt-dlp. Is it installed on the server?", details: String(err) });
            }
        });

        ytDlp.stdout.on('data', (data) => {
            stdoutData += data.toString();
        });

        ytDlp.stderr.on('data', (data) => {
            stderrData += data.toString();
        });

        ytDlp.on('close', (code) => {
            cleanupCookies();
            if (res.headersSent) return;

            if (code !== 0) {
                console.error("yt-dlp error:", stderrData);
                const isBotBlocked = /Sign in to confirm you'?re not a bot/i.test(stderrData);
                const errorMessage = isBotBlocked
                    ? "YouTube blocked this request (bot check). Server cookies are missing or expired — please update YouTube cookies on the server."
                    : "yt-dlp failed to fetch video info";
                return res.status(500).json({ error: errorMessage, details: stderrData });
            }

            try {
                const data = JSON.parse(stdoutData);
                const payload = buildCuratedResponse(data, url);
                setCachedInfo(url, payload);
                res.status(201).json({ ...payload, cached: false });
            } catch (err) {
                console.error("JSON Parse Error:", err);
                res.status(500).json({ error: "Failed to parse video data" });
            }
        });

    } catch (err) {
        cleanupCookies();
        console.log(err.message);
        if (!res.headersSent) {
            res.status(500).json({ message: err.message });
        }
    }
}

function setDownloadHeaders(res, asciiTitle, encodedTitle, ext, contentType, contentLength) {
    res.setHeader(
        "Content-Disposition",
        `attachment; filename="${asciiTitle}.${ext}"; filename*=UTF-8''${encodedTitle}.${ext}`
    );
    res.setHeader("Content-Type", contentType);
    if (contentLength) {
        res.setHeader("Content-Length", String(contentLength));
    }
}

export async function download(req, res) {
    let cleanupCookies = () => {};
    try {
        const { url, format_id, ext, title } = req.query;

        if (!url || !/^https?:\/\//i.test(String(url))) {
            return res.status(400).json({ error: "Missing or invalid url query parameter." });
        }

        const safeTitle = (title || 'download').replace(/[\\/:*?"<>|]/g, '').trim() || 'download';
        const encodedTitle = encodeURIComponent(safeTitle);
        const asciiTitle = safeTitle.replace(/[^\x20-\x7E]/g, '').replace(/["\\]/g, '').trim() || 'download';

        const formatIdStr = String(format_id || '');
        const mp3Match = formatIdStr.match(/^mp3_(\d+)$/i);
        const isMp3Request = Boolean(mp3Match) || ext === 'mp3' || formatIdStr === 'bestaudio';
        const needsMerge = formatIdStr.endsWith('_merged') || formatIdStr === 'best';
        const realFormatId = formatIdStr.endsWith('_merged')
            ? formatIdStr.replace(/_merged$/, '')
            : formatIdStr;

        const cookies = prepareTempCookiesFile();
        cleanupCookies = cookies.cleanup;
        const baseArgs = buildYtDlpArgs(cookies.cookiesPath);

        // FAST PATH 1: Live-streamed MP3 conversion (yt-dlp -> ffmpeg -> HTTP response)
        // Starts downloading in the browser within ~1-2s with zero temp disk usage!
        if (isMp3Request) {
            const requestedBitrate = mp3Match ? Number(mp3Match[1]) : 192;
            const bitrate = [128, 192, 256, 320].includes(requestedBitrate) ? requestedBitrate : 192;

            const ytArgs = [
                ...baseArgs,
                '-N', '4',
                '--buffer-size', '16K',
                '-f', 'bestaudio/best',
                '-o', '-',
                url,
            ];
            const ffmpegArgs = [
                '-hide_banner',
                '-loglevel', 'error',
                '-i', 'pipe:0',
                '-vn',
                '-c:a', 'libmp3lame',
                '-b:a', `${bitrate}k`,
                '-threads', '0',
                '-f', 'mp3',
                'pipe:1',
            ];

            const ytDlp = spawn(YTDLP_BIN, ytArgs);
            const ffmpeg = spawn('ffmpeg', ffmpegArgs);

            let ytStderr = '';
            let ffStderr = '';
            let headersSent = false;

            const cleanupAll = () => {
                cleanupCookies();
                if (!ytDlp.killed && ytDlp.exitCode === null) ytDlp.kill();
                if (!ffmpeg.killed && ffmpeg.exitCode === null) ffmpeg.kill();
            };

            ytDlp.stdout.pipe(ffmpeg.stdin);
            ffmpeg.stdin.on('error', () => { /* Ignore EPIPE if ffmpeg exits early */ });

            ytDlp.stderr.on('data', (d) => { ytStderr += d.toString(); });
            ffmpeg.stderr.on('data', (d) => { ffStderr += d.toString(); });

            ffmpeg.stdout.once('data', (firstChunk) => {
                if (res.headersSent) return;
                headersSent = true;
                setDownloadHeaders(res, asciiTitle, encodedTitle, 'mp3', 'audio/mpeg');
                res.write(firstChunk);
                ffmpeg.stdout.pipe(res);
            });

            ffmpeg.on('close', (code) => {
                cleanupCookies();
                if (!headersSent && !res.headersSent) {
                    console.error('MP3 stream failed:', ytStderr || ffStderr);
                    res.status(500).json({ error: "Failed to convert audio to MP3.", details: ytStderr || ffStderr });
                } else if (!res.writableEnded) {
                    res.end();
                }
            });

            ytDlp.on('error', (err) => {
                cleanupAll();
                if (!res.headersSent) {
                    res.status(500).json({ error: "Failed to start yt-dlp.", details: err.message });
                }
            });

            ffmpeg.on('error', (err) => {
                cleanupAll();
                if (!res.headersSent) {
                    res.status(500).json({ error: "Failed to start ffmpeg.", details: err.message });
                }
            });

            res.on('close', () => {
                if (!res.writableEnded) {
                    cleanupAll();
                }
            });

            return;
        }

        // FAST PATH 2: HD Video + Audio Merge (4 concurrent fragments + faststart MP4 remux)
        if (needsMerge) {
            const tempFileName = `media_${Date.now()}_${Math.random().toString(36).slice(2)}`;
            const tempFilePathTemplate = path.join(os.tmpdir(), tempFileName + '.%(ext)s');
            let finalExt = 'mp4';

            const formatSelector = formatIdStr === 'best'
                ? 'bestvideo[vcodec^=avc1]+bestaudio[ext=m4a]/bestvideo[ext=mp4]+bestaudio[ext=m4a]/bestvideo+bestaudio/best'
                : `${realFormatId}+bestaudio[ext=m4a]/${realFormatId}+bestaudio/best`;

            const args = [
                ...baseArgs,
                '-N', '4',
                '--http-chunk-size', '10M',
                '-f', formatSelector,
                '--merge-output-format', 'mp4',
                '--postprocessor-args', 'Merger+ffmpeg:-movflags +faststart',
                '-o', tempFilePathTemplate,
                url,
            ];

            const finalFilePath = path.join(os.tmpdir(), `${tempFileName}.mp4`);
            const ytDlp = spawn(YTDLP_BIN, args);
            let stderrData = '';

            ytDlp.stderr.on('data', (data) => {
                stderrData += data.toString();
            });

            ytDlp.on('close', (code) => {
                cleanupCookies();

                let actualFilePath = finalFilePath;
                if (!fs.existsSync(actualFilePath)) {
                    for (const altExt of ['mkv', 'webm', 'mp4']) {
                        const candidate = path.join(os.tmpdir(), `${tempFileName}.${altExt}`);
                        if (fs.existsSync(candidate)) {
                            actualFilePath = candidate;
                            finalExt = altExt;
                            break;
                        }
                    }
                }

                if (code === 0 && fs.existsSync(actualFilePath)) {
                    const stat = fs.statSync(actualFilePath);
                    const mimeType = finalExt === 'webm' ? 'video/webm' : (finalExt === 'mkv' ? 'video/x-matroska' : 'video/mp4');
                    setDownloadHeaders(res, asciiTitle, encodedTitle, finalExt, mimeType, stat.size);

                    const removeTempMedia = () => {
                        try {
                            if (fs.existsSync(actualFilePath)) {
                                fs.unlinkSync(actualFilePath);
                            }
                        } catch (err) {
                            console.error("Failed to remove temp media file:", err.message);
                        }
                    };

                    const fileStream = fs.createReadStream(actualFilePath);
                    fileStream.pipe(res);
                    fileStream.on('close', removeTempMedia);
                    fileStream.on('error', removeTempMedia);
                } else {
                    console.error("Merged download failed:", stderrData);
                    if (!res.headersSent) {
                        res.status(500).json({ error: "Failed to process HD video file.", details: stderrData });
                    }
                }
            });

            ytDlp.on('error', (err) => {
                cleanupCookies();
                console.error(`Subprocess error: ${err}`);
                if (!res.headersSent) {
                    res.status(500).json({ message: err.message });
                }
            });

            res.on('close', () => {
                if (!res.writableEnded && !ytDlp.killed && ytDlp.exitCode === null) {
                    ytDlp.kill();
                }
            });

            return;
        }

        // FAST PATH 3: Direct progressive video or native audio stream (instant browser download)
        const args = [
            ...baseArgs,
            '-N', '4',
            '--buffer-size', '16K',
            ...(realFormatId ? ['-f', realFormatId] : []),
            '-o', '-',
            url,
        ];
        const ytDlp = spawn(YTDLP_BIN, args);
        let stderrData = '';
        let headersSent = false;

        const currentExt = String(ext || 'mp4').toLowerCase();
        const mimeMap = {
            mp4: 'video/mp4',
            webm: 'video/webm',
            m4a: 'audio/mp4',
            mp3: 'audio/mpeg',
            opus: 'audio/opus',
        };
        const contentType = mimeMap[currentExt] || 'application/octet-stream';

        ytDlp.stdout.once('data', (firstChunk) => {
            if (res.headersSent) return;
            headersSent = true;
            setDownloadHeaders(res, asciiTitle, encodedTitle, currentExt, contentType);
            res.write(firstChunk);
            ytDlp.stdout.pipe(res);
        });

        ytDlp.stderr.on('data', (data) => {
            stderrData += data.toString();
        });

        ytDlp.on('close', (code) => {
            cleanupCookies();
            if (!headersSent && !res.headersSent) {
                console.error('Direct stream failed:', stderrData);
                res.status(500).json({ error: "Failed to stream media file.", details: stderrData });
            } else if (!res.writableEnded) {
                res.end();
            }
        });

        ytDlp.on('error', (err) => {
            cleanupCookies();
            console.error(`Subprocess error: ${err}`);
            if (!res.headersSent) {
                res.status(500).json({ message: err.message });
            }
        });

        res.on('close', () => {
            if (!res.writableEnded && !ytDlp.killed && ytDlp.exitCode === null) {
                ytDlp.kill();
            }
        });

    } catch (err) {
        cleanupCookies();
        console.error(err.message);
        if (!res.headersSent) {
            res.status(500).json({ message: err.message });
        }
    }
}
