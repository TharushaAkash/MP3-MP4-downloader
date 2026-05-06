import { spawn } from "child_process";

const ytDlpBin = process.env.YTDLP_PATH || "yt-dlp";

const ytDlpMissingMessage =
  "yt-dlp not found. Install yt-dlp and ensure it is in PATH, or set YTDLP_PATH in backend/.env";

const normalizeFormats = (formats = []) => {
  return formats
    .filter((f) => f?.format_id)
    .map((f) => {
      const isAudioOnly = f.vcodec === "none" && f.acodec !== "none";
      const hasVideo = f.vcodec && f.vcodec !== "none";
      const qualityLabel = f.format_note || (f.height ? `${f.height}p` : "unknown");

      return {
        format_id: f.format_id,
        ext: f.ext,
        quality: qualityLabel,
        height: f.height || null,
        abr: f.abr || null,
        filesize: f.filesize || f.filesize_approx || null,
        isAudioOnly,
        hasVideo,
      };
    });
};

export default async function getInfo(req, res) {
  try {
    const { url } = req.body;

    if (!url) {
      return res.status(400).json({ error: "url is required" });
    }

    const yt = spawn(ytDlpBin, ["-J", url]);
    let stdout = "";
    let stderr = "";
    let didRespond = false;

    yt.on("error", (error) => {
      if (didRespond) return;
      didRespond = true;
      if (error.code === "ENOENT") {
        return res.status(500).json({ error: ytDlpMissingMessage });
      }
      return res.status(500).json({ error: error.message });
    });

    yt.stdout.on("data", (chunk) => {
      stdout += chunk.toString();
    });

    yt.stderr.on("data", (chunk) => {
      stderr += chunk.toString();
    });

    yt.on("close", (code) => {
      if (didRespond) return;
      didRespond = true;
      if (code !== 0) {
        return res.status(500).json({ error: stderr || "Failed to fetch media info" });
      }

      try {
        const data = JSON.parse(stdout);
        const formats = normalizeFormats(data.formats);

        res.status(200).json({
          title: data.title,
          formats,
        });
      } catch (parseError) {
        res.status(500).json({ error: parseError.message });
      }
    });
  } catch (err) {
    res.status(500).json({ message: err.message });
  }
}

export async function downlaod(req, res) {
  try {
    const { url, format_id, type = "mp4" } = req.query;

    if (!url) {
      return res.status(400).json({ message: "url is required" });
    }

    if (!format_id) {
      return res.status(400).json({ message: "format_id is required" });
    }

    const isMp3 = String(type).toLowerCase() === "mp3";
    const args = isMp3
      ? ["-f", String(format_id), "-x", "--audio-format", "mp3", "--audio-quality", "0", "-o", "-", url]
      : ["-f", String(format_id), "-o", "-", url];

    const yt = spawn(ytDlpBin, args);
    const extension = isMp3 ? "mp3" : "mp4";

    res.setHeader("Content-Disposition", `attachment; filename=download.${extension}`);
    res.setHeader("Content-Type", isMp3 ? "audio/mpeg" : "video/mp4");

    yt.stderr.on("data", () => {
      // yt-dlp logs progress to stderr; ignored on purpose for streaming response.
    });

    yt.on("error", (error) => {
      if (!res.headersSent) {
        if (error.code === "ENOENT") {
          return res.status(500).json({ message: ytDlpMissingMessage });
        }
        res.status(500).json({ message: error.message });
      }
    });

    yt.stdout.pipe(res);
  } catch (err) {
    res.status(500).json({ message: err.message });
  }
}
