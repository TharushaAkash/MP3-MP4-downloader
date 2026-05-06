import { useEffect, useMemo, useState } from "react";
import axios from "axios";

const ENV_API_URI = (import.meta.env.VITE_API_URI || "").replace(/\/$/, "");
const ENV_API_BASE = (import.meta.env.VITE_API_BASE || "").replace(/\/$/, "");
const API_ROOT = ENV_API_URI || (ENV_API_BASE ? `${ENV_API_BASE}/api/url` : "/api/url");

const formatBytes = (bytes) => {
  const value = Number(bytes);
  if (!value || Number.isNaN(value) || value <= 0) return "Unknown";
  const units = ["B", "KB", "MB", "GB"];
  let size = value;
  let idx = 0;
  while (size >= 1024 && idx < units.length - 1) {
    size /= 1024;
    idx += 1;
  }
  return `${size.toFixed(idx === 0 ? 0 : 2)} ${units[idx]}`;
};

const getTypeLabel = (format) => (format.isAudioOnly ? "MP3" : "MP4");

const getQualityLabel = (format) => {
  if (format.isAudioOnly) return `${format.abr || "Unknown"} kbps`;
  return `${format.quality || format.height || "Unknown"}`;
};

async function parseApiError(error, fallback) {
  if (error?.response?.data?.error) return error.response.data.error;
  if (error?.response?.data?.message) return error.response.data.message;
  if (error?.message) return error.message;
  return fallback;
}

export default function Home() {
  const [link, setLink] = useState("");
  const [showDetail, setShowDetail] = useState(false);
  const [title, setTitle] = useState("");
  const [formats, setFormats] = useState([]);
  const [selectedFormatId, setSelectedFormatId] = useState("");
  const [isLoading, setIsLoading] = useState(false);

  const [status, setStatus] = useState("idle");
  const [statusMessage, setStatusMessage] = useState("Paste URL and extract formats.");
  const [downloadedBytes, setDownloadedBytes] = useState(0);
  const [totalBytes, setTotalBytes] = useState(0);
  const [progressPercent, setProgressPercent] = useState(0);
  const [isPasting, setIsPasting] = useState(false);
  const [bookmarkCopied, setBookmarkCopied] = useState(false);

  const bookmarkletCode =
    "javascript:(()=>{const u=encodeURIComponent(location.href);location.href='http://localhost:5173/?url='+u;})();";

  const selectedFormat = useMemo(
    () => formats.find((f) => f.format_id === selectedFormatId) || null,
    [formats, selectedFormatId],
  );

  useEffect(() => {
    const params = new URLSearchParams(window.location.search);
    const sharedUrl = params.get("url");
    if (sharedUrl && !link) {
      setLink(sharedUrl);
      setStatus("ready");
      setStatusMessage("URL loaded from link. Click Extract Formats.");
    }
  }, [link]);

  const typeStats = useMemo(() => {
    const mp3Formats = formats.filter((f) => f.isAudioOnly);
    const mp4Formats = formats.filter((f) => !f.isAudioOnly && f.hasVideo);

    const bestMp3 = mp3Formats.reduce((acc, curr) => {
      if (!acc) return curr;
      return (curr.abr || 0) > (acc.abr || 0) ? curr : acc;
    }, null);

    const bestMp4 = mp4Formats.reduce((acc, curr) => {
      if (!acc) return curr;
      return (curr.height || 0) > (acc.height || 0) ? curr : acc;
    }, null);

    return {
      mp3Count: mp3Formats.length,
      mp4Count: mp4Formats.length,
      bestMp3Size: formatBytes(bestMp3?.filesize),
      bestMp4Size: formatBytes(bestMp4?.filesize),
    };
  }, [formats]);

  async function handleSubmit() {
    if (!link) return;
    try {
      setIsLoading(true);
      setShowDetail(false);
      setStatus("fetching");
      setStatusMessage("Fetching available formats...");
      setProgressPercent(0);
      setDownloadedBytes(0);
      setTotalBytes(0);

      const response = await axios.post(API_ROOT, { url: link });
      const receivedFormats = response.data.formats || [];

      setTitle(response.data.title || "Untitled");
      setFormats(receivedFormats);
      setSelectedFormatId(receivedFormats[0]?.format_id || "");
      setShowDetail(true);
      setStatus("ready");
      setStatusMessage("Formats loaded. Select option and download.");
    } catch (err) {
      const message = await parseApiError(err, "Failed to fetch formats.");
      setStatus("error");
      setStatusMessage(message);
      setShowDetail(false);
    } finally {
      setIsLoading(false);
    }
  }

  async function handlePasteFromClipboard() {
    if (!navigator.clipboard?.readText) {
      setStatus("error");
      setStatusMessage("Clipboard read is not supported in this browser.");
      return;
    }

    try {
      setIsPasting(true);
      const text = (await navigator.clipboard.readText()).trim();
      if (!text) {
        setStatus("error");
        setStatusMessage("Clipboard is empty.");
        return;
      }
      setLink(text);
      setStatus("ready");
      setStatusMessage("URL pasted from clipboard. Click Extract Formats.");
    } catch {
      setStatus("error");
      setStatusMessage("Clipboard permission denied. Allow clipboard access and try again.");
    } finally {
      setIsPasting(false);
    }
  }

  async function handleCopyBookmarklet() {
    if (!navigator.clipboard?.writeText) {
      setStatus("error");
      setStatusMessage("Clipboard write is not supported in this browser.");
      return;
    }

    try {
      await navigator.clipboard.writeText(bookmarkletCode);
      setBookmarkCopied(true);
      setStatus("ready");
      setStatusMessage("YouTube bookmarklet copied. Add it as a browser bookmark.");
      setTimeout(() => setBookmarkCopied(false), 2000);
    } catch {
      setStatus("error");
      setStatusMessage("Could not copy bookmarklet. Copy manually from the text box.");
    }
  }

  async function handleDownload() {
    if (!selectedFormat) return;

    try {
      setStatus("downloading");
      setStatusMessage("Preparing download...");
      setDownloadedBytes(0);
      setTotalBytes(Number(selectedFormat.filesize || 0));
      setProgressPercent(0);

      const params = new URLSearchParams({
        url: link,
        format_id: selectedFormat.format_id,
        type: selectedFormat.isAudioOnly ? "mp3" : "mp4",
      });

      const response = await fetch(`${API_ROOT}?${params.toString()}`);
      if (!response.ok) {
        let msg = "Download failed.";
        try {
          const data = await response.json();
          msg = data?.error || data?.message || msg;
        } catch {
          // no-op
        }
        throw new Error(msg);
      }

      const headerTotal = Number(response.headers.get("content-length") || 0);
      const sizeTotal = headerTotal > 0 ? headerTotal : Number(selectedFormat.filesize || 0);
      setTotalBytes(sizeTotal);

      const reader = response.body?.getReader();
      if (!reader) {
        throw new Error("Browser does not support streaming response.");
      }

      const chunks = [];
      let received = 0;

      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        chunks.push(value);
        received += value.length;
        setDownloadedBytes(received);

        if (sizeTotal > 0) {
          const percent = Math.min(99, Math.round((received / sizeTotal) * 100));
          setProgressPercent(percent);
          setStatusMessage(`Downloading... ${percent}% (${formatBytes(received)} / ${formatBytes(sizeTotal)})`);
        } else {
          setStatusMessage(`Downloading... ${formatBytes(received)} downloaded`);
        }
      }

      const mimeType = selectedFormat.isAudioOnly ? "audio/mpeg" : "video/mp4";
      const blob = new Blob(chunks, { type: mimeType });
      const blobUrl = window.URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = blobUrl;
      const safeTitle = (title || "download").replace(/[\\/:*?"<>|]/g, "_");
      a.download = `${safeTitle}.${selectedFormat.isAudioOnly ? "mp3" : "mp4"}`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      window.URL.revokeObjectURL(blobUrl);

      setProgressPercent(100);
      setStatus("success");
      setStatusMessage(`Completed. Total downloaded: ${formatBytes(received)}`);
    } catch (err) {
      const message = await parseApiError(err, "Download failed.");
      setStatus("error");
      setStatusMessage(message);
    }
  }

  return (
    <div className="min-h-screen bg-gray-950 flex justify-center items-center relative overflow-hidden font-sans">
      <div className="absolute top-[-10%] left-[-10%] w-96 h-96 bg-purple-600 rounded-full mix-blend-multiply filter blur-[128px] opacity-40 animate-blob" />
      <div className="absolute top-[20%] right-[-10%] w-96 h-96 bg-indigo-600 rounded-full mix-blend-multiply filter blur-[128px] opacity-40 animate-blob animation-delay-2000" />
      <div className="absolute bottom-[-20%] left-[20%] w-96 h-96 bg-blue-600 rounded-full mix-blend-multiply filter blur-[128px] opacity-40 animate-blob animation-delay-4000" />

      <div className="relative z-10 w-full max-w-lg p-8 mx-4 bg-white/5 backdrop-blur-2xl border border-white/10 rounded-3xl shadow-[0_8px_32px_0_rgba(0,0,0,0.37)]">
        <div className="flex flex-col items-center mb-8">
          <h1 className="text-2xl sm:text-3xl font-extrabold text-transparent bg-clip-text bg-gradient-to-r from-indigo-300 to-purple-300 tracking-tight">
            Media Downloader
          </h1>
          <p className="text-gray-400 text-sm mt-2 text-center">Download any video or audio in seconds</p>
        </div>

        <div className="space-y-4">
          <input
            type="text"
            placeholder="Paste your link here..."
            onChange={(e) => setLink(e.target.value)}
            value={link}
            className="w-full px-5 py-4 bg-black/20 border border-white/10 rounded-xl text-white placeholder-gray-500 focus:outline-none focus:ring-2 focus:ring-indigo-500 transition-all duration-300"
          />
          <button
            onClick={handlePasteFromClipboard}
            disabled={isPasting}
            className="w-full py-3 rounded-xl font-semibold text-white bg-white/10 border border-white/20 hover:bg-white/15 transition-all duration-300 disabled:opacity-50 disabled:cursor-not-allowed"
          >
            {isPasting ? "Reading Clipboard..." : "Paste URL From Clipboard"}
          </button>

          <button
            onClick={handleSubmit}
            disabled={isLoading || !link}
            className={`w-full py-4 rounded-xl font-semibold text-white tracking-wide transition-all duration-300 transform active:scale-[0.98] ${
              isLoading || !link
                ? "bg-gray-800/50 cursor-not-allowed text-gray-500 border border-white/5"
                : "bg-gradient-to-r from-indigo-600 to-purple-600 hover:from-indigo-500 hover:to-purple-500 shadow-lg shadow-indigo-500/25"
            }`}
          >
            {isLoading ? "Processing..." : "Extract Formats"}
          </button>
        </div>

        <div className="mt-4 p-4 bg-black/20 border border-white/10 rounded-xl space-y-2">
          <p className="text-xs uppercase tracking-wider text-indigo-300 font-semibold">YouTube Bookmark</p>
          <p className="text-xs text-gray-300">
            Save this bookmarklet, then click it on a YouTube video page to open downloader with URL.
          </p>
          <input
            type="text"
            readOnly
            value={bookmarkletCode}
            className="w-full px-3 py-2 bg-black/30 border border-white/10 rounded-lg text-xs text-gray-200"
          />
          <button
            onClick={handleCopyBookmarklet}
            className="w-full py-2 rounded-lg font-semibold text-sm text-white bg-indigo-600 hover:bg-indigo-500 transition-all"
          >
            {bookmarkCopied ? "Copied" : "Copy Bookmarklet"}
          </button>
        </div>

        <div className="mt-4 p-4 bg-black/20 border border-white/10 rounded-xl">
          <div className="flex items-center justify-between text-xs uppercase tracking-wider text-gray-400 mb-2">
            <span>Status</span>
            <span className="text-indigo-300">{status}</span>
          </div>
          <p className="text-sm text-gray-200 mb-3">{statusMessage}</p>
          <div className="w-full h-2 rounded-full bg-white/10 overflow-hidden">
            <div className="h-full bg-gradient-to-r from-indigo-500 to-purple-500 transition-all duration-300" style={{ width: `${progressPercent}%` }} />
          </div>
          <p className="mt-2 text-xs text-gray-400">
            Downloaded: {formatBytes(downloadedBytes)} {totalBytes > 0 ? `/ ${formatBytes(totalBytes)}` : ""}
          </p>
        </div>

        <div className={`mt-6 transition-all duration-500 overflow-hidden ${showDetail ? "max-h-[700px] opacity-100" : "max-h-0 opacity-0"}`}>
          <div className="p-5 bg-black/20 border border-white/10 rounded-2xl space-y-4">
            <div className="space-y-1">
              <p className="text-xs text-indigo-400 font-semibold uppercase tracking-wider">Video Title</p>
              <p className="text-white text-sm sm:text-base font-medium line-clamp-2" title={title}>{title}</p>
            </div>

            <div className="grid grid-cols-2 gap-3 text-xs">
              <div className="p-3 rounded-lg bg-white/5 border border-white/10 text-gray-200">
                <p className="text-gray-400">MP4 Options</p>
                <p className="font-semibold">{typeStats.mp4Count}</p>
                <p className="text-gray-400">Best est. size: {typeStats.bestMp4Size}</p>
              </div>
              <div className="p-3 rounded-lg bg-white/5 border border-white/10 text-gray-200">
                <p className="text-gray-400">MP3 Options</p>
                <p className="font-semibold">{typeStats.mp3Count}</p>
                <p className="text-gray-400">Best est. size: {typeStats.bestMp3Size}</p>
              </div>
            </div>

            {formats.length > 0 ? (
              <div className="space-y-2">
                <p className="text-xs text-purple-400 font-semibold uppercase tracking-wider">Select Format</p>
                <div className="relative">
                  <select
                    className="w-full appearance-none bg-black/40 border border-white/10 text-white p-3 pr-10 rounded-xl outline-none focus:ring-2 focus:ring-purple-500 transition-all cursor-pointer"
                    value={selectedFormatId}
                    onChange={(e) => setSelectedFormatId(e.target.value)}
                  >
                    {formats.map((f) => (
                      <option key={f.format_id} value={f.format_id} className="bg-gray-900 text-white">
                        {getTypeLabel(f)} - {getQualityLabel(f)} ({f.ext}) - {formatBytes(f.filesize)}
                      </option>
                    ))}
                  </select>
                </div>

                {selectedFormat && (
                  <div className="text-xs text-gray-300 p-3 bg-white/5 rounded-lg border border-white/10">
                    Data used for this option: <span className="font-semibold text-white">{formatBytes(selectedFormat.filesize)}</span>
                  </div>
                )}

                <button
                  onClick={handleDownload}
                  className="w-full mt-4 py-3 bg-white text-gray-900 rounded-xl font-bold hover:bg-gray-100 transition-all active:scale-[0.98]"
                >
                  Download Now
                </button>
              </div>
            ) : (
              <p className="text-red-400 text-sm text-center py-2 bg-red-400/10 rounded-lg border border-red-400/20">
                No downloadable formats found.
              </p>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
