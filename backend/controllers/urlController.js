import { spawn } from "child_process";
import crypto from "crypto";
import fs from "fs";
import os from "os";
import path from "path";

const YTDLP_BIN = process.env.YTDLP_PATH?.trim() || 'yt-dlp';
const BGUTIL_SCRIPT = '/opt/bgutil/server/build/main.js';
const HAS_BGUTIL = fs.existsSync(BGUTIL_SCRIPT);

// If YouTube reports that the configured cookies were rotated/invalidated, skip them temporarily
// and let bgutil PO Token provider handle requests cleanly instead of failing with 403.
const INVALID_COOKIES_COOLDOWN_MS = 30 * 60 * 1000;
let invalidCookiesHash = null;
let invalidCookiesUntil = 0;

function markCookiesInvalid(cookieHash) {
    if (!cookieHash) return;
    invalidCookiesHash = cookieHash;
    invalidCookiesUntil = Date.now() + INVALID_COOKIES_COOLDOWN_MS;
}

function areCookiesMarkedInvalid(cookieHash) {
    if (!cookieHash || cookieHash !== invalidCookiesHash) return false;
    if (Date.now() > invalidCookiesUntil) {
        invalidCookiesHash = null;
        invalidCookiesUntil = 0;
        return false;
    }
    return true;
}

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

function isYouTubeUrl(rawUrl = '') {
    try {
        const host = new URL(rawUrl).hostname.toLowerCase();
        return host === 'youtu.be' || host.endsWith('.youtube.com') || host === 'youtube.com';
    } catch {
        return /youtube\.com|youtu\.be/i.test(rawUrl);
    }
}

function isPrivateHost(hostname = '') {
    const h = hostname.toLowerCase();
    if (h === 'localhost' || h === '::1' || h.endsWith('.local') || h.endsWith('.internal')) return true;
    if (/^127\./.test(h) || /^10\./.test(h) || /^192\.168\./.test(h) || /^169\.254\./.test(h)) return true;
    const match172 = h.match(/^172\.(\d+)\./);
    if (match172 && Number(match172[1]) >= 16 && Number(match172[1]) <= 31) return true;
    return false;
}

/**
 * Resolves cookies from environment variables, Render Secret Files, or local cookies.txt,
 * and writes a writable per-invocation copy in os.tmpdir() so read-only secret mounts and
 * concurrent yt-dlp processes never conflict.
 */
function prepareTempCookiesFile({ skipCookies = false } = {}) {
    if (skipCookies) {
        return { cookiesPath: null, cookieHash: null, usedCookies: false, cleanup: () => {} };
    }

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
        return { cookiesPath: null, cookieHash: null, usedCookies: false, cleanup: () => {} };
    }

    const cookieHash = crypto.createHash('sha256').update(cookieContent).digest('hex');
    if (areCookiesMarkedInvalid(cookieHash)) {
        return { cookiesPath: null, cookieHash, usedCookies: false, cleanup: () => {} };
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

    return { cookiesPath: tempCookiesPath, cookieHash, usedCookies: true, cleanup };
}

let proxyRoundRobin = 0;

function pickProxy() {
    const listRaw = process.env.YTDLP_PROXIES?.trim();
    if (listRaw) {
        const proxies = listRaw.split(/[\n,]+/).map((p) => p.trim()).filter(Boolean);
        if (proxies.length > 0) {
            const chosen = proxies[proxyRoundRobin % proxies.length];
            proxyRoundRobin += 1;
            return chosen;
        }
    }
    return process.env.YTDLP_PROXY?.trim() || null;
}

function buildYtDlpArgs(cookiesPath, url = '', options = {}) {
    const args = [
        '--no-update',
        '--no-playlist',
        '--socket-timeout', '15',
        // Enable Deno (primary) and Node.js (fallback) runtimes for JS challenges
        '--js-runtimes', 'deno',
        '--js-runtimes', 'node',
        '--remote-components', 'ejs:github',
    ];

    if (cookiesPath) {
        args.push('--cookies', cookiesPath);
    }

    const proxy = pickProxy();
    if (proxy) {
        args.push('--proxy', proxy);
    }

    // Only apply YouTube-specific extractor args for YouTube URLs so other platforms stay untouched
    if (isYouTubeUrl(url)) {
        const youtubeExtractorArgs = [];
        if (options.playerClients) {
            youtubeExtractorArgs.push(`player_client=${options.playerClients}`);
        } else if (process.env.YTDLP_PLAYER_CLIENTS?.trim()) {
            youtubeExtractorArgs.push(`player_client=${process.env.YTDLP_PLAYER_CLIENTS.trim()}`);
        } else if (HAS_BGUTIL) {
            // Use 2 lean clients (mweb + default) with bgutil PO Token to unlock HD formats while minimizing 429 rate limits
            youtubeExtractorArgs.push('player_client=mweb,default');
        }

        if (process.env.YTDLP_PO_TOKEN?.trim()) {
            youtubeExtractorArgs.push(`po_token=${process.env.YTDLP_PO_TOKEN.trim()}`);
        }

        if (youtubeExtractorArgs.length > 0) {
            args.push('--extractor-args', `youtube:${youtubeExtractorArgs.join(';')}`);
        }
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

function normalizePlatform(extractorKey = '', url = '') {
    const key = String(extractorKey || '').toLowerCase();
    if (key.includes('youtube')) return 'YouTube';
    if (key.includes('facebook')) return 'Facebook';
    if (key.includes('instagram')) return 'Instagram';
    if (key.includes('tiktok')) return 'TikTok';
    if (key.includes('twitter') || key === 'x') return 'X / Twitter';
    if (key.includes('vimeo')) return 'Vimeo';
    if (key.includes('reddit')) return 'Reddit';
    if (key.includes('twitch')) return 'Twitch';
    if (key.includes('soundcloud')) return 'SoundCloud';
    if (key.includes('dailymotion')) return 'Dailymotion';
    if (key.includes('pinterest')) return 'Pinterest';
    if (key.includes('linkedin')) return 'LinkedIn';
    if (extractorKey && extractorKey.toLowerCase() !== 'generic') return extractorKey;
    try {
        return new URL(url).hostname.replace(/^www\./, '');
    } catch {
        return 'Web';
    }
}

function friendlyCodec(codec = '') {
    const c = String(codec || '').toLowerCase();
    if (!c || c === 'none') return '';
    if (c.startsWith('avc1') || c.includes('h264')) return 'H.264';
    if (c.startsWith('vp9') || c.startsWith('vp09')) return 'VP9';
    if (c.startsWith('av01')) return 'AV1';
    if (c.startsWith('hev1') || c.startsWith('hvc1') || c.includes('h265') || c.includes('hevc')) return 'HEVC';
    if (c.startsWith('mp4a') || c.includes('aac')) return 'AAC';
    if (c.includes('opus')) return 'Opus';
    if (c.includes('vorbis')) return 'Vorbis';
    if (c.includes('mp3')) return 'MP3';
    if (c.includes('flac')) return 'FLAC';
    return c.split('.')[0].toUpperCase();
}

function pickBestThumbnail(data) {
    if (Array.isArray(data.thumbnails) && data.thumbnails.length > 0) {
        const httpsThumbs = data.thumbnails.filter(
            (t) => t?.url && /^https?:\/\//i.test(t.url) && !/\.webp\?.*sqp=/i.test(t.url)
        );
        const pool = httpsThumbs.length > 0
            ? httpsThumbs
            : data.thumbnails.filter((t) => t?.url && /^https?:\/\//i.test(t.url));
        const sorted = [...pool].sort((a, b) => {
            const areaA = (a.width || 0) * (a.height || 0);
            const areaB = (b.width || 0) * (b.height || 0);
            if (areaB !== areaA) return areaB - areaA;
            return (b.preference || 0) - (a.preference || 0);
        });
        if (sorted[0]?.url) return sorted[0].url;
    }
    return data.thumbnail || null;
}

function getFormatSizeInfo(format, duration) {
    if (format.filesize && format.filesize > 0) {
        return { bytes: Math.round(format.filesize), estimated: false };
    }
    if (format.filesize_approx && format.filesize_approx > 0) {
        return { bytes: Math.round(format.filesize_approx), estimated: true };
    }
    const bitrateKbps = format.tbr || format.vbr || format.abr;
    if (bitrateKbps && duration > 0) {
        return { bytes: Math.round((bitrateKbps * 1000 * duration) / 8), estimated: true };
    }
    return { bytes: null, estimated: true };
}

function parseHeight(format) {
    if (format.height && format.height > 0) return Number(format.height);
    const note = `${format.format_note || ''} ${format.resolution || ''} ${format.format || ''}`;
    const match = note.match(/(\d{3,4})p/i) || note.match(/\d+x(\d{3,4})/i);
    return match ? Number(match[1]) : 0;
}

function videoTierInfo(height) {
    if (height >= 4320) return { label: '8K Ultra HD', badge: '8K' };
    if (height >= 2160) return { label: '4K Ultra HD', badge: '4K' };
    if (height >= 1440) return { label: '2K Quad HD', badge: '2K' };
    if (height >= 1080) return { label: 'Full HD', badge: 'Full HD' };
    if (height >= 720) return { label: 'HD', badge: 'HD' };
    if (height >= 480) return { label: 'Standard', badge: 'SD' };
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
    else if (vcodec.startsWith('hev1') || vcodec.startsWith('hvc1') || vcodec.includes('hevc')) score += 20;
    else if (vcodec.startsWith('av01')) score += 15;

    if (format.ext === 'mp4') score += 10;
    if (hasAudio) score += 12; // Progressive stream starts instantly without merging
    if (format.fps) score += Math.min(Number(format.fps), 60) / 10;
    if (format.tbr) score += Math.min(Number(format.tbr), 20000) / 5000;
    if (format.filesize || format.filesize_approx) score += 2;

    return score;
}

const AUDIO_ONLY_EXTS = new Set(['mp3', 'm4a', 'aac', 'opus', 'ogg', 'wav', 'flac', 'weba']);

function isAudioOnlyFormat(f) {
    if (f.vcodec === 'none') return true;
    if (typeof f.resolution === 'string' && /audio only/i.test(f.resolution)) return true;
    if (!f.vcodec && !f.height && !f.width && AUDIO_ONLY_EXTS.has(String(f.ext || '').toLowerCase())) return true;
    return false;
}

function isVideoFormat(f) {
    if (isAudioOnlyFormat(f)) return false;
    if (f.vcodec && f.vcodec !== 'none') return true;
    if (f.height || f.width || f.fps) return true;
    return !AUDIO_ONLY_EXTS.has(String(f.ext || '').toLowerCase());
}

function buildCuratedResponse(data, url) {
    const duration = Number(data.duration) || 0;

    // Some sites return a single direct media object without a formats[] array
    const rawFormats = Array.isArray(data.formats) && data.formats.length > 0
        ? data.formats
        : (data.url
            ? [{
                format_id: data.format_id || 'best',
                ext: data.ext || 'mp4',
                vcodec: data.vcodec || (AUDIO_ONLY_EXTS.has(String(data.ext || '').toLowerCase()) ? 'none' : 'h264'),
                acodec: data.acodec || 'aac',
                height: data.height,
                width: data.width,
                fps: data.fps,
                tbr: data.tbr,
                vbr: data.vbr,
                abr: data.abr,
                filesize: data.filesize,
                filesize_approx: data.filesize_approx,
                format_note: data.format_note || data.resolution,
                resolution: data.resolution,
                protocol: data.protocol,
            }]
            : []);

    // Filter out storyboards, image-only, and DRM-protected streams.
    // Note: Many non-YouTube extractors omit vcodec/acodec (undefined, not 'none'), so never drop undefined codecs!
    const usableFormats = rawFormats.filter((f) => {
        if (!f || !f.format_id) return false;
        if (f.ext === 'mhtml' || f.ext === 'jpg' || f.ext === 'jpeg' || f.ext === 'png' || f.ext === 'webp') return false;
        if (f.format_note && /storyboard/i.test(f.format_note)) return false;
        if (f.has_drm) return false;
        if (f.vcodec === 'none' && f.acodec === 'none') return false;
        return true;
    });

    // Separate native audio streams to estimate merged sizes & offer fastest native audio options
    const nativeAudioStreams = usableFormats
        .filter((f) => isAudioOnlyFormat(f) && f.acodec !== 'none')
        .sort((a, b) => (b.abr || b.tbr || 0) - (a.abr || a.tbr || 0));

    const bestM4aAudio = nativeAudioStreams.find((f) => f.ext === 'm4a' || String(f.acodec || '').startsWith('mp4a'));
    const bestAudioForMerge = bestM4aAudio || nativeAudioStreams[0] || null;
    const bestAudioSize = bestAudioForMerge ? getFormatSizeInfo(bestAudioForMerge, duration) : { bytes: null, estimated: true };

    // Group video formats by height + high-fps tier (e.g. keep both 1080p60 and 1080p if present, or every unique resolution)
    const videoBuckets = new Map();
    const unheightedVideos = [];

    for (const f of usableFormats) {
        if (!isVideoFormat(f)) continue;
        const height = parseHeight(f);
        if (height > 0) {
            const fpsTier = f.fps && Number(f.fps) >= 50 ? 'highfps' : 'std';
            const bucketKey = `${height}_${fpsTier}`;
            const existing = videoBuckets.get(bucketKey);
            if (!existing || scoreVideoCandidate(f) > scoreVideoCandidate(existing)) {
                videoBuckets.set(bucketKey, f);
            }
        } else {
            unheightedVideos.push(f);
        }
    }

    const sortedBucketEntries = [...videoBuckets.entries()].sort((a, b) => {
        const heightA = parseHeight(a[1]);
        const heightB = parseHeight(b[1]);
        if (heightB !== heightA) return heightB - heightA;
        return (Number(b[1].fps) || 0) - (Number(a[1].fps) || 0);
    });

    const videoFormats = [];

    for (const [, f] of sortedBucketEntries) {
        const height = parseHeight(f);
        const needsMerge = f.acodec === 'none' && nativeAudioStreams.length > 0;
        const isHls = /m3u8/i.test(String(f.protocol || ''));
        const fps = f.fps ? Math.round(Number(f.fps)) : null;
        const videoSize = getFormatSizeInfo(f, duration);
        const totalBytes = videoSize.bytes
            ? videoSize.bytes + (needsMerge && bestAudioSize.bytes ? bestAudioSize.bytes : 0)
            : null;
        const filesizeEstimated = videoSize.estimated || (needsMerge && bestAudioSize.estimated);
        const tier = videoTierInfo(height);
        const qualityTag = fps && fps >= 50 ? `${height}p${fps}` : `${height}p`;
        const bitrateKbps = f.tbr ? Math.round(f.tbr) : (f.vbr ? Math.round(f.vbr) : null);

        const formatId = needsMerge
            ? `${f.format_id}_merged`
            : (isHls ? `${f.format_id}_hls` : f.format_id);

        videoFormats.push({
            format_id: formatId,
            quality: qualityTag,
            label: `${tier.label} (${qualityTag})`,
            badge: tier.badge,
            resolution: f.width && f.height ? `${f.width}x${f.height}` : `${height}p`,
            height,
            fps,
            bitrate: bitrateKbps,
            ext: needsMerge || isHls ? 'mp4' : (f.ext || 'mp4'),
            type: 'Video',
            vcodec: friendlyCodec(f.vcodec) || 'H.264',
            acodec: needsMerge ? (friendlyCodec(bestAudioForMerge?.acodec) || 'AAC') : (friendlyCodec(f.acodec) || 'AAC'),
            filesize: totalBytes,
            filesizeEstimated,
            hasAudio: true,
            needsMerge: needsMerge || isHls,
            instant: !needsMerge && !isHls,
        });
    }

    // Include ALL distinct non-heighted video qualities (common on Facebook HD/SD, TikTok, Instagram, X/Twitter, HLS sites)
    const seenUnheightedKeys = new Set();
    unheightedVideos
        .sort((a, b) => scoreVideoCandidate(b) - scoreVideoCandidate(a))
        .forEach((f, idx) => {
            const labelBase = (f.format_note || f.resolution || f.format_id || `Quality ${idx + 1}`).trim();
            const dedupeKey = `${labelBase.toLowerCase()}_${f.ext || 'mp4'}_${f.acodec === 'none' ? 'm' : 'p'}`;
            if (seenUnheightedKeys.has(dedupeKey)) return;
            seenUnheightedKeys.add(dedupeKey);

            const needsMerge = f.acodec === 'none' && nativeAudioStreams.length > 0;
            const isHls = /m3u8/i.test(String(f.protocol || ''));
            const sizeInfo = getFormatSizeInfo(f, duration);
            const totalBytes = sizeInfo.bytes
                ? sizeInfo.bytes + (needsMerge && bestAudioSize.bytes ? bestAudioSize.bytes : 0)
                : null;
            const formatId = needsMerge
                ? `${f.format_id}_merged`
                : (isHls ? `${f.format_id}_hls` : f.format_id);

            videoFormats.push({
                format_id: formatId,
                quality: labelBase,
                label: labelBase,
                badge: idx === 0 ? 'HD' : (labelBase.toUpperCase() === 'SD' ? 'SD' : ''),
                resolution: f.width && f.height ? `${f.width}x${f.height}` : (f.resolution || ''),
                height: 0,
                fps: f.fps ? Math.round(Number(f.fps)) : null,
                bitrate: f.tbr ? Math.round(f.tbr) : null,
                ext: needsMerge || isHls ? 'mp4' : (f.ext || 'mp4'),
                type: 'Video',
                vcodec: friendlyCodec(f.vcodec) || 'H.264',
                acodec: needsMerge ? (friendlyCodec(bestAudioForMerge?.acodec) || 'AAC') : (friendlyCodec(f.acodec) || 'AAC'),
                filesize: totalBytes,
                filesizeEstimated: sizeInfo.estimated,
                hasAudio: true,
                needsMerge: needsMerge || isHls,
                instant: !needsMerge && !isHls,
            });
        });

    // Prepend a convenient "Best Quality (Auto)" card when multiple video qualities exist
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
            bitrate: top.bitrate,
            ext: 'mp4',
            type: 'Video',
            vcodec: top.vcodec || 'H.264',
            acodec: top.acodec || 'AAC',
            filesize: top.filesize,
            filesizeEstimated: top.filesizeEstimated,
            hasAudio: true,
            needsMerge: top.needsMerge,
            instant: top.instant,
        });
    }

    // Curated Audio formats: 4 instant-streaming MP3 bitrates + ALL distinct native audio codecs/ext
    const estimateMp3Bytes = (kbps) => (duration > 0 ? Math.round((duration * kbps * 1000) / 8) : null);

    const audioFormats = [
        {
            format_id: 'mp3_320',
            quality: '320 kbps',
            label: 'MP3 Studio Quality (320 kbps)',
            badge: 'Best MP3',
            abr: 320,
            bitrate: 320,
            ext: 'mp3',
            type: 'Audio',
            acodec: 'MP3',
            filesize: estimateMp3Bytes(320),
            filesizeEstimated: true,
            instant: true,
        },
        {
            format_id: 'mp3_256',
            quality: '256 kbps',
            label: 'MP3 Ultra High (256 kbps)',
            badge: 'High',
            abr: 256,
            bitrate: 256,
            ext: 'mp3',
            type: 'Audio',
            acodec: 'MP3',
            filesize: estimateMp3Bytes(256),
            filesizeEstimated: true,
            instant: true,
        },
        {
            format_id: 'mp3_192',
            quality: '192 kbps',
            label: 'MP3 High Quality (192 kbps)',
            badge: 'Recommended',
            abr: 192,
            bitrate: 192,
            ext: 'mp3',
            type: 'Audio',
            acodec: 'MP3',
            filesize: estimateMp3Bytes(192),
            filesizeEstimated: true,
            instant: true,
        },
        {
            format_id: 'mp3_128',
            quality: '128 kbps',
            label: 'MP3 Standard (128 kbps)',
            badge: 'Compact',
            abr: 128,
            bitrate: 128,
            ext: 'mp3',
            type: 'Audio',
            acodec: 'MP3',
            filesize: estimateMp3Bytes(128),
            filesizeEstimated: true,
            instant: true,
        },
    ];

    // Add best native audio stream per (ext + codec) pair so users can also grab original zero-reencode audio
    const seenAudioKeys = new Set();
    for (const a of nativeAudioStreams) {
        const ext = (a.ext || 'm4a').toLowerCase();
        const codec = friendlyCodec(a.acodec) || ext.toUpperCase();
        const abr = Math.round(a.abr || a.tbr || 0);
        const key = `${ext}_${codec}_${abr > 96 ? 'hi' : 'lo'}`;
        if (seenAudioKeys.has(key)) continue;
        seenAudioKeys.add(key);

        const sizeInfo = getFormatSizeInfo(a, duration);
        audioFormats.push({
            format_id: a.format_id,
            quality: abr > 0 ? `${abr} kbps` : 'Original',
            label: `Original ${ext.toUpperCase()} Audio${abr > 0 ? ` (${abr} kbps)` : ''}`,
            badge: seenAudioKeys.size === 1 ? 'Fastest' : 'Original',
            abr: abr || null,
            bitrate: abr || null,
            ext,
            type: 'Audio',
            acodec: codec,
            filesize: sizeInfo.bytes,
            filesizeEstimated: sizeInfo.estimated,
            instant: true,
        });
    }

    const topRealVideo = videoFormats.find((v) => v.format_id !== 'best') || videoFormats[0] || null;
    const rawDescription = typeof data.description === 'string' ? data.description.trim() : '';
    const shortDescription = rawDescription.length > 500
        ? `${rawDescription.slice(0, 500).trim()}…`
        : rawDescription;

    return {
        url,
        webpage_url: data.webpage_url || url,
        id: data.id || null,
        title: data.title || 'Untitled Media',
        thumbnail: pickBestThumbnail(data),
        duration,
        duration_string: data.duration_string || formatDuration(duration),
        uploader: data.uploader || data.channel || data.creator || '',
        channel_url: data.channel_url || data.uploader_url || '',
        view_count: typeof data.view_count === 'number' ? data.view_count : null,
        like_count: typeof data.like_count === 'number' ? data.like_count : null,
        comment_count: typeof data.comment_count === 'number' ? data.comment_count : null,
        upload_date: data.upload_date || null,
        description: shortDescription || null,
        max_resolution: topRealVideo?.quality || null,
        is_live: Boolean(data.is_live),
        platform: normalizePlatform(data.extractor_key || data.extractor, url),
        // Combined array preserved for backward compatibility with mobile app & existing clients
        formats: [...videoFormats, ...audioFormats],
        videoFormats,
        audioFormats,
    };
}

export async function proxyThumbnail(req, res) {
    try {
        const src = typeof req.query.src === 'string' ? req.query.src.trim() : '';
        if (!src || !/^https?:\/\//i.test(src)) {
            return res.status(400).send('Invalid thumbnail URL');
        }

        const parsed = new URL(src);
        if (isPrivateHost(parsed.hostname)) {
            return res.status(403).send('Blocked host');
        }

        const controller = new AbortController();
        const timeout = setTimeout(() => controller.abort(), 10000);

        const upstream = await fetch(src, {
            signal: controller.signal,
            headers: {
                'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36',
                'Accept': 'image/avif,image/webp,image/apng,image/*,*/*;q=0.8',
            },
        });
        clearTimeout(timeout);

        if (!upstream.ok) {
            return res.status(502).send('Failed to fetch thumbnail');
        }

        const contentType = upstream.headers.get('content-type') || 'image/jpeg';
        if (!contentType.toLowerCase().startsWith('image/')) {
            return res.status(415).send('Unsupported content type');
        }

        const buffer = Buffer.from(await upstream.arrayBuffer());
        res.setHeader('Content-Type', contentType);
        res.setHeader('Cache-Control', 'public, max-age=3600');
        res.send(buffer);
    } catch (err) {
        console.error('Thumbnail proxy error:', err.message);
        if (!res.headersSent) {
            res.status(502).send('Thumbnail unavailable');
        }
    }
}

function runYtDlpInfo(url, { skipCookies = false, playerClients = null } = {}) {
    return new Promise((resolve, reject) => {
        const cookies = prepareTempCookiesFile({ skipCookies });
        const baseArgs = buildYtDlpArgs(cookies.cookiesPath, url, { playerClients });

        const ytDlp = spawn(YTDLP_BIN, [...baseArgs, '--skip-download', '-J', url]);
        let stdoutData = '';
        let stderrData = '';

        ytDlp.on('error', (err) => {
            cookies.cleanup();
            reject(err);
        });

        ytDlp.stdout.on('data', (data) => {
            stdoutData += data.toString();
        });

        ytDlp.stderr.on('data', (data) => {
            stderrData += data.toString();
        });

        ytDlp.on('close', (code) => {
            cookies.cleanup();
            resolve({
                code,
                stdout: stdoutData,
                stderr: stderrData,
                usedCookies: cookies.usedCookies,
                cookieHash: cookies.cookieHash,
            });
        });
    });
}

export default async function getInfo(req, res) {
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

        let result;
        try {
            result = await runYtDlpInfo(url);
        } catch (err) {
            console.error(`Subprocess error: ${err}`);
            return res.status(500).json({ error: "Failed to start yt-dlp. Is it installed on the server?", details: String(err) });
        }

        // Automatic recovery for YouTube when cookies were rotated/expired or web/mweb clients hit 403/429
        if (result.code !== 0 && isYouTubeUrl(url)) {
            const cookiesRotated = /cookies are no longer valid|rotated in the browser/i.test(result.stderr);
            const rateLimited = /HTTP Error 429|Too Many Requests/i.test(result.stderr);
            const blockedClient = /HTTP Error 403|Failed to extract any player response/i.test(result.stderr);

            if (cookiesRotated && result.cookieHash) {
                console.warn("YouTube cookies rotated/invalid; temporarily bypassing cookies and trying alternative clients.");
                markCookiesInvalid(result.cookieHash);
            }

            if (cookiesRotated || blockedClient || rateLimited) {
                try {
                    const fallback = await runYtDlpInfo(url, {
                        skipCookies: true,
                        playerClients: 'android_vr,tv,web_embedded,ios',
                    });
                    if (fallback.code === 0) {
                        result = fallback;
                    } else {
                        result = {
                            ...fallback,
                            stderr: `${result.stderr}\n--- Alternative clients fallback ---\n${fallback.stderr}`,
                        };
                    }
                } catch (fallbackErr) {
                    console.error("Fallback yt-dlp error:", fallbackErr);
                }
            }
        }

        if (result.code !== 0) {
            console.error("yt-dlp error:", result.stderr);
            let errorMessage = "yt-dlp failed to fetch video info";
            if (/cookies are no longer valid|rotated in the browser/i.test(result.stderr)) {
                errorMessage = "YouTube rejected the server's cookies because they were rotated/expired. Please export fresh cookies from an incognito window and update Render.";
            } else if (/Sign in to confirm you'?re not a bot/i.test(result.stderr)) {
                errorMessage = "YouTube blocked this request (bot check). Server cookies are missing or expired — please update YouTube cookies on Render.";
            } else if (/HTTP Error 429|Too Many Requests/i.test(result.stderr)) {
                errorMessage = "YouTube temporarily rate-limited the server IP (HTTP 429). Please retry in a moment or refresh server cookies.";
            }
            return res.status(500).json({ error: errorMessage, details: result.stderr });
        }

        try {
            const data = JSON.parse(result.stdout);
            const payload = buildCuratedResponse(data, url);
            setCachedInfo(url, payload);
            res.status(201).json({ ...payload, cached: false });
        } catch (err) {
            console.error("JSON Parse Error:", err);
            res.status(500).json({ error: "Failed to parse video data" });
        }
    } catch (err) {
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
        const isHlsRemux = formatIdStr.endsWith('_hls');
        const needsMerge = formatIdStr.endsWith('_merged') || formatIdStr === 'best' || isHlsRemux;
        const realFormatId = formatIdStr.replace(/(_merged|_hls)$/, '');

        const cookies = prepareTempCookiesFile();
        cleanupCookies = cookies.cleanup;
        const baseArgs = buildYtDlpArgs(cookies.cookiesPath, String(url));

        // FAST PATH 1: Live-streamed MP3 conversion (yt-dlp -> ffmpeg -> HTTP response)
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
            ffmpeg.stdin.on('error', () => {});

            ytDlp.stderr.on('data', (d) => { ytStderr += d.toString(); });
            ffmpeg.stderr.on('data', (d) => { ffStderr += d.toString(); });

            ffmpeg.stdout.once('data', (firstChunk) => {
                if (res.headersSent) return;
                headersSent = true;
                setDownloadHeaders(res, asciiTitle, encodedTitle, 'mp3', 'audio/mpeg');
                res.write(firstChunk);
                ffmpeg.stdout.pipe(res);
            });

            ffmpeg.on('close', () => {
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
                : (isHlsRemux
                    ? `${realFormatId}/best`
                    : `${realFormatId}+bestaudio[ext=m4a]/${realFormatId}+bestaudio/best`);

            const args = [
                ...baseArgs,
                '-N', '4',
                '--http-chunk-size', '10M',
                '-f', formatSelector,
                ...(isHlsRemux ? ['--remux-video', 'mp4'] : ['--merge-output-format', 'mp4']),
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
            ogg: 'audio/ogg',
            flac: 'audio/flac',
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

        ytDlp.on('close', () => {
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
