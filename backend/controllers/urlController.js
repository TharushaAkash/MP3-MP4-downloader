import { spawn } from "child_process";
import fs from "fs";
import os from "os";
import path from "path";

const YTDLP_BIN = process.env.YTDLP_PATH?.trim() || 'yt-dlp';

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
        // Handle single-line env vars where newlines were entered as literal "\n"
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
        // Enable Deno (primary) and Node.js (fallback) runtimes for YouTube's EJS challenge solver
        '--js-runtimes', 'deno',
        '--js-runtimes', 'node',
        // Fallback to remote challenge solver scripts if bundled ones need updating
        '--remote-components', 'ejs:github',
    ];

    if (cookiesPath) {
        args.push('--cookies', cookiesPath);
    }

    if (process.env.YTDLP_PROXY?.trim()) {
        args.push('--proxy', process.env.YTDLP_PROXY.trim());
    }

    // Let yt-dlp choose its up-to-date default player clients unless explicitly overridden.
    // Hardcoding legacy clients like tv,mweb causes HTTP 403 Forbidden errors on YouTube API pages.
    const youtubeExtractorArgs = [];
    if (process.env.YTDLP_PLAYER_CLIENTS?.trim()) {
        youtubeExtractorArgs.push(`player_client=${process.env.YTDLP_PLAYER_CLIENTS.trim()}`);
    }
    if (process.env.YTDLP_PO_TOKEN?.trim()) {
        youtubeExtractorArgs.push(`po_token=${process.env.YTDLP_PO_TOKEN.trim()}`);
    }
    if (youtubeExtractorArgs.length > 0) {
        args.push('--extractor-args', `youtube:${youtubeExtractorArgs.join(';')}`);
    }

    return args;
}

export default async function getInfo(req, res) {
    let cleanupCookies = () => {};
    try {
        const { url } = req.body;
        console.log("BODY RECEIVED:", req.body);

        const cookies = prepareTempCookiesFile();
        cleanupCookies = cookies.cleanup;
        const baseArgs = buildYtDlpArgs(cookies.cookiesPath);

        // Using spawn prevents command injection vulnerabilities
        const ytDlp = spawn(YTDLP_BIN, [...baseArgs, '-J', url]);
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

                const availableFormats = [];

                // Add the Best Video option at the top!
                availableFormats.push({
                    format_id: 'best', // 'best' always grabs the highest quality pre-merged video + audio stream
                    quality: 'Best Quality (Video + Audio)',
                    ext: 'mp4',
                    type: 'Video'
                });

                // Add the MP3 option!
                availableFormats.push({
                    format_id: 'bestaudio', // yt-dlp will pull the best audio to convert
                    quality: 'High Quality',
                    ext: 'mp3',
                    type: 'Audio'
                });

                (data.formats || []).forEach(f => {
                    // Skip storyboards
                    if (f.ext === 'mhtml' || (f.format_note && f.format_note.includes('storyboard'))) return;
                    // Skip if neither audio nor video
                    if (f.vcodec === 'none' && f.acodec === 'none') return;

                    // INSTEAD OF SKIPPING silent videos (which removes YouTube 1080p+),
                    // we keep them, but flag them with _merged so the backend knows to download audio too!
                    const needsMerge = f.vcodec !== 'none' && f.acodec === 'none';
                    const customFormatId = needsMerge ? `${f.format_id}_merged` : f.format_id;

                    let type = f.vcodec === 'none' ? 'Audio' : 'Video';
                    let quality = f.format_note || f.resolution || 'unknown';

                    availableFormats.push({
                        format_id: customFormatId,
                        quality: quality + (needsMerge ? ' (HD Merged)' : ''),
                        ext: needsMerge ? 'mp4' : f.ext,
                        type: type
                    });
                });

                res.status(201).json({
                    url: url,
                    title: data.title,
                    formats: availableFormats
                });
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

export async function download(req, res) {
    let cleanupCookies = () => {};
    try {
        const { url, format_id, ext, title } = req.query;

        const safeTitle = title || 'download';
        const encodedTitle = encodeURIComponent(safeTitle);
        // Node.js strict header parser requires the basic filename="..." attribute to be purely ASCII.
        // We strip non-ASCII chars for the fallback filename, and use the encodedTitle for the proper UTF-8 filename.
        const asciiTitle = safeTitle.replace(/[^\x20-\x7E]/g, '').replace(/["\\]/g, '').trim() || 'download';

        // Check if this format requires merging
        const needsMerge = format_id && format_id.endsWith('_merged');
        const realFormatId = needsMerge ? format_id.replace('_merged', '') : format_id;

        const cookies = prepareTempCookiesFile();
        cleanupCookies = cookies.cleanup;
        const baseArgs = buildYtDlpArgs(cookies.cookiesPath);

        // If the user requested MP3 or a merged video, we must use extraction and save to a temp file
        if (ext === 'mp3' || needsMerge) {
            const tempFileName = `media_${Date.now()}_${Math.random().toString(36).slice(2)}`;
            const tempFilePathTemplate = path.join(os.tmpdir(), tempFileName + '.%(ext)s');

            let finalExt;
            let args;

            if (ext === 'mp3') {
                finalExt = 'mp3';
                args = [...baseArgs, '-x', '--audio-format', 'mp3', '--audio-quality', '0', '-o', tempFilePathTemplate, url];
            } else {
                finalExt = 'mp4';
                // Merge video and best audio
                args = [...baseArgs, '-f', `${realFormatId}+bestaudio[ext=m4a]/bestaudio`, '--merge-output-format', 'mp4', '-o', tempFilePathTemplate, url];
            }

            const finalFilePath = path.join(os.tmpdir(), tempFileName + `.${finalExt}`);
            const ytDlp = spawn(YTDLP_BIN, args);

            ytDlp.stderr.on('data', (data) => console.log(`yt-dlp: ${data}`));

            ytDlp.on('close', (code) => {
                cleanupCookies();

                // Because yt-dlp might use mkv instead of mp4 if ffmpeg fails to merge mp4, let's gracefully fallback
                let actualFilePath = finalFilePath;
                if (!fs.existsSync(actualFilePath) && finalExt === 'mp4') {
                    if (fs.existsSync(path.join(os.tmpdir(), tempFileName + '.mkv'))) {
                        actualFilePath = path.join(os.tmpdir(), tempFileName + '.mkv');
                        finalExt = 'mkv';
                    } else if (fs.existsSync(path.join(os.tmpdir(), tempFileName + '.webm'))) {
                        actualFilePath = path.join(os.tmpdir(), tempFileName + '.webm');
                        finalExt = 'webm';
                    }
                }

                if (code === 0 && fs.existsSync(actualFilePath)) {
                    res.setHeader("Content-Disposition", `attachment; filename="${asciiTitle}.${finalExt}"; filename*=UTF-8''${encodedTitle}.${finalExt}`);
                    res.setHeader("Content-Type", ext === 'mp3' ? "audio/mpeg" : "video/mp4");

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
                    if (!res.headersSent) {
                        res.status(500).json({ error: "Failed to process media file." });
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

            return; // We stop execution here so it doesn't run the standard stream below
        }

        // Use the specific format_id so yt-dlp doesn't try to merge to stdout (which causes it to fail)
        const args = realFormatId ? [...baseArgs, '-f', realFormatId, '-o', '-', url] : [...baseArgs, '-o', '-', url];
        const ytDlp = spawn(YTDLP_BIN, args);

        const currentExt = ext || 'mp4';
        res.setHeader("Content-Disposition", `attachment; filename="${asciiTitle}.${currentExt}"; filename*=UTF-8''${encodedTitle}.${currentExt}`);
        res.setHeader("Content-Type", "application/octet-stream");

        ytDlp.stdout.pipe(res);

        ytDlp.stderr.on('data', (data) => {
            // yt-dlp outputs progress to stderr, so we can log it if we want
            console.log(`yt-dlp: ${data}`);
        });

        ytDlp.on('close', () => {
            cleanupCookies();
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