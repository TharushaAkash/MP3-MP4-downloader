import { spawn } from "child_process";
import fs from "fs";
import os from "os";
import path from "path";

export default async function getInfo(req, res){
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
            // Pretend to be a mobile device to bypass YouTube's strict web-player bot protections (only works WITHOUT cookies)
            baseArgs.push('--extractor-args', 'youtube:player_client=android,ios');
        } else {
            // If using cookies, we must use web clients
            baseArgs.push('--extractor-args', 'youtube:player_client=web');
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
                    
                    // CRITICAL: Skip video-only streams (where video exists but audio is 'none')
                    // Because we stream directly to the browser, we cannot merge separated video and audio on the fly.
                    if (f.vcodec !== 'none' && f.acodec === 'none') return;

                    let type = f.vcodec === 'none' ? 'Audio' : 'Video';
                    let quality = f.format_note || f.resolution || 'unknown';

                    availableFormats.push({
                        format_id: f.format_id,
                        quality: quality,
                        ext: f.ext,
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

    }catch(err){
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
        
        // If the user requested MP3, we must use the extraction commands and save to a temp file
        // because yt-dlp cannot extract to mp3 directly to stdout natively.
        if (ext === 'mp3') {
            const tempFileName = `audio_${Date.now()}`;
            const tempFilePathTemplate = path.join(os.tmpdir(), tempFileName + '.%(ext)s');
            const finalFilePath = path.join(os.tmpdir(), tempFileName + '.mp3');

            // If a cookies.txt file exists, use it
            const cookiesPath = path.join(process.cwd(), 'cookies.txt');
            const hasCookies = fs.existsSync(cookiesPath);
            const baseArgs = hasCookies ? ['--cookies', cookiesPath] : [];
            baseArgs.push('--js-runtimes', 'node');
            baseArgs.push('--remote-components', 'ejs:github');
            
            if (!hasCookies) {
                baseArgs.push('--extractor-args', 'youtube:player_client=android,ios');
            } else {
                baseArgs.push('--extractor-args', 'youtube:player_client=web');
            }

            // The relevant yt-dlp command to download and convert to mp3
            const args = [...baseArgs, '-x', '--audio-format', 'mp3', '--audio-quality', '0', '-o', tempFilePathTemplate, url];
            const ytDlp = spawn('yt-dlp', args);

            ytDlp.stderr.on('data', (data) => console.log(`yt-dlp: ${data}`));

            ytDlp.on('close', (code) => {
                if (code === 0 && fs.existsSync(finalFilePath)) {
                    res.setHeader("Content-Disposition", `attachment; filename="${asciiTitle}.mp3"; filename*=UTF-8''${encodedTitle}.mp3`);
                    res.setHeader("Content-Type", "audio/mpeg");
                    
                    const fileStream = fs.createReadStream(finalFilePath);
                    fileStream.pipe(res);
                    fileStream.on('close', () => {
                        // Clean up the temp file after sending it
                        fs.unlinkSync(finalFilePath);
                    });
                } else {
                    if (!res.headersSent) {
                        res.status(500).json({ error: "Failed to convert to MP3" });
                    }
                }
            });

            ytDlp.on('error', (err) => {
                console.error(`Subprocess error: ${err}`);
                if (!res.headersSent) {
                    res.status(500).json({message: err.message});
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
            baseArgs.push('--extractor-args', 'youtube:player_client=android,ios');
        } else {
            baseArgs.push('--extractor-args', 'youtube:player_client=web');
        }

        // Use the specific format_id so yt-dlp doesn't try to merge to stdout (which causes it to fail)
        const args = format_id ? [...baseArgs, '-f', format_id, '-o', '-', url] : [...baseArgs, '-o', '-', url];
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
                res.status(500).json({message: err.message});
            }
        });

    }catch(err){
        console.error(err.message);
        if (!res.headersSent) {
            res.status(500).json({message: err.message});
        }
    }
}