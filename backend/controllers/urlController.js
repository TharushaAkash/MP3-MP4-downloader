import { spawn } from "child_process";
import fs from "fs";
import os from "os";
import path from "path";

export default async function getInfo(req, res) {
    try {
        const { url } = req.body;
        console.log("BODY RECEIVED:", req.body);

        // If a cookies.txt file exists in the backend folder, automatically use it to bypass YouTube bot protection
        const cookiesPath = path.join(process.cwd(), 'cookies.txt');
        const hasCookies = fs.existsSync(cookiesPath);
        const baseArgs = hasCookies ? ['--cookies', cookiesPath] : [];

        // Explicitly enable Node.js runtime for YouTube's new JS challenge
        baseArgs.push('--js-runtimes', 'node');
        // Enable downloading remote component for challenge solver
        baseArgs.push('--remote-components', 'ejs:github');

        if (!hasCookies) {
            // Using 'tv' and 'mweb' clients is the current best way to get 1080p on datacenter IPs without getting blocked
            baseArgs.push('--extractor-args', 'youtube:player_client=tv,mweb');
        } else {
            // With cookies, we can include 'web' but still prioritize 'tv' for better compatibility
            baseArgs.push('--extractor-args', 'youtube:player_client=tv,mweb,web');
        }

        // Using spawn prevents command injection vulnerabilities
        const ytDlp = spawn('yt-dlp', [...baseArgs, '-J', url]);
        let stdoutData = '';
        let stderrData = '';

        ytDlp.on('error', (err) => {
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
            if (code !== 0) {
                console.error("yt-dlp error:", stderrData);
                return res.status(500).json({ error: "yt-dlp failed to fetch video info", details: stderrData });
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

                data.formats.forEach(f => {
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
        console.log(err.message);
        res.status(500).json({ message: err.message });
    }
}

export async function download(req, res) {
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
        
        // If the user requested MP3 or a merged video, we must use extraction and save to a temp file
        if (ext === 'mp3' || needsMerge) {
            const tempFileName = `media_${Date.now()}`;
            const tempFilePathTemplate = path.join(os.tmpdir(), tempFileName + '.%(ext)s');
            
            let finalExt;
            let args;

            // If a cookies.txt file exists, use it
            const cookiesPath = path.join(process.cwd(), 'cookies.txt');
            const hasCookies = fs.existsSync(cookiesPath);
            const baseArgs = hasCookies ? ['--cookies', cookiesPath] : [];
            baseArgs.push('--js-runtimes', 'node');
            baseArgs.push('--remote-components', 'ejs:github');
            
            if (!hasCookies) {
                baseArgs.push('--extractor-args', 'youtube:player_client=tv,mweb');
            } else {
                baseArgs.push('--extractor-args', 'youtube:player_client=tv,mweb,web');
            }

            if (ext === 'mp3') {
                finalExt = 'mp3';
                args = [...baseArgs, '-x', '--audio-format', 'mp3', '--audio-quality', '0', '-o', tempFilePathTemplate, url];
            } else {
                finalExt = 'mp4';
                // Merge video and best audio
                args = [...baseArgs, '-f', `${realFormatId}+bestaudio[ext=m4a]/bestaudio`, '--merge-output-format', 'mp4', '-o', tempFilePathTemplate, url];
            }
            
            const finalFilePath = path.join(os.tmpdir(), tempFileName + `.${finalExt}`);
            const ytDlp = spawn('yt-dlp', args);

            ytDlp.stderr.on('data', (data) => console.log(`yt-dlp: ${data}`));

            ytDlp.on('close', (code) => {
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
                    
                    const fileStream = fs.createReadStream(actualFilePath);
                    fileStream.pipe(res);
                    fileStream.on('close', () => {
                        fs.unlinkSync(actualFilePath);
                    });
                } else {
                    if (!res.headersSent) {
                        res.status(500).json({ error: "Failed to process media file." });
                    }
                }
            });

            ytDlp.on('error', (err) => {
                console.error(`Subprocess error: ${err}`);
                if (!res.headersSent) {
                    res.status(500).json({ message: err.message });
                }
            });

            return; // We stop execution here so it doesn't run the standard stream below
        }

        // If a cookies.txt file exists, use it
        const cookiesPath = path.join(process.cwd(), 'cookies.txt');
        const hasCookies = fs.existsSync(cookiesPath);
        const baseArgs = hasCookies ? ['--cookies', cookiesPath] : [];
        baseArgs.push('--js-runtimes', 'node');
        baseArgs.push('--remote-components', 'ejs:github');

        if (!hasCookies) {
            baseArgs.push('--extractor-args', 'youtube:player_client=tv,mweb');
        } else {
            baseArgs.push('--extractor-args', 'youtube:player_client=tv,mweb,web');
        }

        // Use the specific format_id so yt-dlp doesn't try to merge to stdout (which causes it to fail)
        const args = realFormatId ? [...baseArgs, '-f', realFormatId, '-o', '-', url] : [...baseArgs, '-o', '-', url];
        const ytDlp = spawn('yt-dlp', args);

        const currentExt = ext || 'mp4';
        res.setHeader("Content-Disposition", `attachment; filename="${asciiTitle}.${currentExt}"; filename*=UTF-8''${encodedTitle}.${currentExt}`);
        res.setHeader("Content-Type", "application/octet-stream");

        ytDlp.stdout.pipe(res);

        ytDlp.stderr.on('data', (data) => {
            // yt-dlp outputs progress to stderr, so we can log it if we want
            console.log(`yt-dlp: ${data}`);
        });

        ytDlp.on('error', (err) => {
            console.error(`Subprocess error: ${err}`);
            if (!res.headersSent) {
                res.status(500).json({ message: err.message });
            }
        });

    } catch (err) {
        console.error(err.message);
        if (!res.headersSent) {
            res.status(500).json({ message: err.message });
        }
    }
}