import { useEffect, useMemo, useState } from "react";
import axios from "axios";

const API_URI = import.meta.env.VITE_API_URI;
const HEALTH_URI = API_URI ? API_URI.replace(/\/api\/url\/?$/, "/api/health") : "";
const RECENT_KEY = "media_downloader_recent_v1";

function formatFileSize(bytes, estimated = false) {
    const num = Number(bytes);
    if (!num || Number.isNaN(num) || num <= 0) return "Auto size";
    const units = ["B", "KB", "MB", "GB"];
    let size = num;
    let idx = 0;
    while (size >= 1024 && idx < units.length - 1) {
        size /= 1024;
        idx += 1;
    }
    const prefix = estimated ? "~" : "";
    return `${prefix}${size.toFixed(idx >= 2 ? 1 : 0)} ${units[idx]}`;
}

function formatCompactCount(count, suffix) {
    const num = Number(count);
    if (!num || Number.isNaN(num) || num <= 0) return null;
    let formatted;
    if (num >= 1_000_000_000) formatted = `${(num / 1_000_000_000).toFixed(1)}B`;
    else if (num >= 1_000_000) formatted = `${(num / 1_000_000).toFixed(1)}M`;
    else if (num >= 1_000) formatted = `${(num / 1_000).toFixed(1)}K`;
    else formatted = num.toLocaleString();
    return suffix ? `${formatted} ${suffix}` : formatted;
}

function formatBitrate(kbps) {
    const num = Number(kbps);
    if (!num || Number.isNaN(num) || num <= 0) return null;
    if (num >= 1000) return `${(num / 1000).toFixed(1)} Mbps`;
    return `${Math.round(num)} kbps`;
}

function formatUploadDate(yyyymmdd) {
    if (!yyyymmdd || String(yyyymmdd).length !== 8) return null;
    const str = String(yyyymmdd);
    const year = Number(str.slice(0, 4));
    const month = Number(str.slice(4, 6)) - 1;
    const day = Number(str.slice(6, 8));
    const date = new Date(year, month, day);
    if (Number.isNaN(date.getTime())) return null;
    return date.toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
}

function badgeClasses(badge) {
    switch (badge) {
        case "8K":
        case "4K":
        case "2K":
            return "bg-amber-500/15 text-amber-300 border-amber-400/30";
        case "Full HD":
        case "Best MP3":
            return "bg-indigo-500/20 text-indigo-300 border-indigo-400/30";
        case "Recommended":
        case "Fastest":
            return "bg-emerald-500/15 text-emerald-300 border-emerald-400/30";
        case "HD":
        case "High":
            return "bg-sky-500/15 text-sky-300 border-sky-400/30";
        default:
            return "bg-white/10 text-gray-300 border-white/15";
    }
}

export default function Home() {
    const [link, setLink] = useState("");
    const [media, setMedia] = useState(null);
    const [activeTab, setActiveTab] = useState("Video");
    const [isLoading, setIsLoading] = useState(false);
    const [errorState, setErrorState] = useState(null);
    const [showErrorDetails, setShowErrorDetails] = useState(false);
    const [showDescription, setShowDescription] = useState(false);
    const [thumbFallbackStage, setThumbFallbackStage] = useState(0); // 0=direct, 1=proxy, 2=failed
    const [downloadingId, setDownloadingId] = useState(null);
    const [downloadNotice, setDownloadNotice] = useState("");
    const [serverStatus, setServerStatus] = useState(HEALTH_URI ? "waking" : "ready");
    const [recentItems, setRecentItems] = useState(() => {
        try {
            const raw = localStorage.getItem(RECENT_KEY);
            return raw ? JSON.parse(raw) : [];
        } catch {
            return [];
        }
    });

    // Silently wake up the backend server on page open so Render cold starts finish before clicking Extract
    useEffect(() => {
        if (!HEALTH_URI) return;
        let cancelled = false;
        axios
            .get(HEALTH_URI, { timeout: 45000 })
            .then(() => {
                if (!cancelled) setServerStatus("ready");
            })
            .catch(() => {
                if (!cancelled) setServerStatus("offline");
            });
        return () => {
            cancelled = true;
        };
    }, []);

    const videoFormats = useMemo(() => {
        if (!media) return [];
        if (Array.isArray(media.videoFormats)) return media.videoFormats;
        return (media.formats || []).filter((f) => f.type === "Video");
    }, [media]);

    const audioFormats = useMemo(() => {
        if (!media) return [];
        if (Array.isArray(media.audioFormats)) return media.audioFormats;
        return (media.formats || []).filter((f) => f.type === "Audio");
    }, [media]);

    const visibleFormats = activeTab === "Video" ? videoFormats : audioFormats;

    const thumbnailSrc = useMemo(() => {
        if (!media?.thumbnail) return null;
        if (thumbFallbackStage === 0) return media.thumbnail;
        if (thumbFallbackStage === 1 && API_URI) {
            return `${API_URI}/thumbnail?src=${encodeURIComponent(media.thumbnail)}`;
        }
        return null;
    }, [media, thumbFallbackStage]);

    function saveToRecent(item) {
        setRecentItems((prev) => {
            const filtered = prev.filter((r) => r.url !== item.url);
            const updated = [item, ...filtered].slice(0, 4);
            try {
                localStorage.setItem(RECENT_KEY, JSON.stringify(updated));
            } catch {
                // Ignore storage quota errors
            }
            return updated;
        });
    }

    async function extractMedia(targetUrl = link, forceRefresh = false) {
        const trimmed = targetUrl.trim();
        if (!trimmed) return;

        setLink(trimmed);
        setIsLoading(true);
        setErrorState(null);
        setShowErrorDetails(false);
        setShowDescription(false);
        setThumbFallbackStage(0);
        setDownloadNotice("");

        try {
            const response = await axios.post(
                API_URI,
                { url: trimmed, forceRefresh },
                { timeout: 60000 }
            );
            const data = response.data;
            setMedia(data);
            setServerStatus("ready");

            const vids = data.videoFormats || (data.formats || []).filter((f) => f.type === "Video");
            const auds = data.audioFormats || (data.formats || []).filter((f) => f.type === "Audio");
            setActiveTab(vids.length > 0 ? "Video" : auds.length > 0 ? "Audio" : "Video");

            saveToRecent({
                url: trimmed,
                title: data.title || "Untitled",
                thumbnail: data.thumbnail || null,
                platform: data.platform || "Web",
            });
        } catch (err) {
            console.error(err);
            const errorMsg =
                err.response?.data?.error ||
                err.response?.data?.message ||
                (err.code === "ECONNABORTED"
                    ? "The server took too long to respond. Please try again."
                    : err.message);
            const details = err.response?.data?.details || "";
            setErrorState({ message: errorMsg, details });
        } finally {
            setIsLoading(false);
        }
    }

    function handleSubmit(e) {
        e.preventDefault();
        extractMedia(link, false);
    }

    async function handlePaste() {
        try {
            const text = await navigator.clipboard.readText();
            if (text?.trim()) {
                setLink(text.trim());
                if (/^https?:\/\//i.test(text.trim())) {
                    extractMedia(text.trim(), false);
                }
            }
        } catch {
            setErrorState({
                message: "Clipboard access was blocked by the browser. Please paste manually with Ctrl+V.",
                details: "",
            });
        }
    }

    function handleDownload(format) {
        if (!media || !format) return;

        const targetUrl = media.url || link.trim();
        const params = new URLSearchParams({
            url: targetUrl,
            format_id: format.format_id,
            ext: format.ext || "mp4",
            title: media.title || "download",
        });
        const downloadUrl = `${API_URI}/download?${params.toString()}`;

        setDownloadingId(format.format_id);
        setDownloadNotice(
            format.needsMerge
                ? `Preparing ${format.label || format.quality} (merging HD video + audio). Your browser download will begin shortly...`
                : `Starting instant download for ${format.label || format.quality}...`
        );

        const a = document.createElement("a");
        a.href = downloadUrl;
        a.rel = "noopener noreferrer";
        document.body.appendChild(a);
        a.click();
        a.remove();

        setTimeout(() => {
            setDownloadingId((curr) => (curr === format.format_id ? null : curr));
        }, format.needsMerge ? 6000 : 2500);
    }

    const formattedViews = formatCompactCount(media?.view_count, "views");
    const formattedLikes = formatCompactCount(media?.like_count, "likes");
    const formattedComments = formatCompactCount(media?.comment_count, "comments");
    const formattedDate = formatUploadDate(media?.upload_date);

    return (
        <div className="min-h-screen bg-slate-950 text-slate-100 relative overflow-x-hidden font-sans flex flex-col">
            {/* Subtle ambient background gradients */}
            <div className="pointer-events-none fixed inset-0 overflow-hidden">
                <div className="absolute -top-24 -left-24 w-96 h-96 bg-indigo-600/25 rounded-full blur-[130px]" />
                <div className="absolute top-1/3 -right-24 w-96 h-96 bg-purple-600/20 rounded-full blur-[130px]" />
                <div className="absolute -bottom-24 left-1/3 w-96 h-96 bg-sky-600/15 rounded-full blur-[130px]" />
            </div>

            <main className="relative z-10 flex-1 w-full max-w-3xl mx-auto px-4 sm:px-6 py-8 sm:py-12">
                {/* Header */}
                <header className="flex flex-col items-center text-center mb-8">
                    <div className="inline-flex items-center gap-2 px-3 py-1 rounded-full bg-white/5 border border-white/10 text-xs text-slate-300 mb-4">
                        <span
                            className={`h-2 w-2 rounded-full ${
                                serverStatus === "ready"
                                    ? "bg-emerald-400"
                                    : serverStatus === "waking"
                                    ? "bg-amber-400 animate-pulse"
                                    : "bg-rose-400"
                            }`}
                        />
                        {serverStatus === "ready"
                            ? "Server ready"
                            : serverStatus === "waking"
                            ? "Waking up server..."
                            : "Server connection slow"}
                    </div>

                    <h1 className="text-3xl sm:text-4xl font-extrabold tracking-tight bg-gradient-to-r from-white via-indigo-200 to-purple-300 bg-clip-text text-transparent">
                        MP3 &amp; MP4 Downloader
                    </h1>
                    <p className="text-slate-400 text-sm sm:text-base mt-2 max-w-lg">
                        Download videos &amp; audio from YouTube, Facebook, Instagram, TikTok, X, Vimeo, Reddit, SoundCloud &amp; 1,000+ sites with full quality details.
                    </p>
                </header>

                {/* URL Input Card */}
                <section className="bg-white/[0.04] backdrop-blur-xl border border-white/10 rounded-2xl p-4 sm:p-5 shadow-2xl">
                    <form onSubmit={handleSubmit} className="flex flex-col sm:flex-row gap-3">
                        <div className="relative flex-1 flex items-center">
                            <input
                                type="url"
                                inputMode="url"
                                placeholder="Paste any video or audio link (https://...)"
                                value={link}
                                onChange={(e) => setLink(e.target.value)}
                                className="w-full pl-4 pr-20 py-3.5 bg-slate-900/80 border border-white/10 rounded-xl text-sm sm:text-base text-white placeholder-slate-500 focus:outline-none focus:ring-2 focus:ring-indigo-500/80 focus:border-indigo-500 transition"
                            />
                            <div className="absolute right-2 flex items-center gap-1">
                                {link ? (
                                    <button
                                        type="button"
                                        onClick={() => {
                                            setLink("");
                                            setErrorState(null);
                                        }}
                                        title="Clear link"
                                        className="px-2.5 py-1.5 text-xs font-medium text-slate-400 hover:text-white bg-white/5 hover:bg-white/10 rounded-lg transition cursor-pointer"
                                    >
                                        Clear
                                    </button>
                                ) : (
                                    <button
                                        type="button"
                                        onClick={handlePaste}
                                        title="Paste from clipboard"
                                        className="px-2.5 py-1.5 text-xs font-medium text-indigo-300 hover:text-white bg-indigo-500/15 hover:bg-indigo-500/30 border border-indigo-400/20 rounded-lg transition cursor-pointer"
                                    >
                                        Paste
                                    </button>
                                )}
                            </div>
                        </div>

                        <button
                            type="submit"
                            disabled={isLoading || !link.trim()}
                            className={`sm:w-40 py-3.5 px-5 rounded-xl font-semibold text-sm sm:text-base transition flex items-center justify-center gap-2 cursor-pointer ${
                                isLoading || !link.trim()
                                    ? "bg-slate-800 text-slate-500 border border-white/5 cursor-not-allowed"
                                    : "bg-gradient-to-r from-indigo-600 to-purple-600 hover:from-indigo-500 hover:to-purple-500 text-white shadow-lg shadow-indigo-500/25 active:scale-[0.98]"
                            }`}
                        >
                            {isLoading ? (
                                <>
                                    <svg className="animate-spin h-4 w-4" viewBox="0 0 24 24" fill="none">
                                        <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                                        <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
                                    </svg>
                                    Extracting
                                </>
                            ) : (
                                "Extract"
                            )}
                        </button>
                    </form>

                    {/* Recent links quick-bar */}
                    {recentItems.length > 0 && !isLoading && (
                        <div className="mt-3 pt-3 border-t border-white/5 flex items-center gap-2 overflow-x-auto pb-1">
                            <span className="text-[11px] uppercase tracking-wider text-slate-500 shrink-0 font-semibold">
                                Recent:
                            </span>
                            {recentItems.map((item) => (
                                <button
                                    key={item.url}
                                    type="button"
                                    onClick={() => extractMedia(item.url, false)}
                                    className="inline-flex items-center gap-1.5 px-2.5 py-1 rounded-lg bg-white/5 hover:bg-white/10 border border-white/5 text-xs text-slate-300 max-w-[200px] shrink-0 transition cursor-pointer"
                                    title={item.title}
                                >
                                    <span className="truncate">{item.title}</span>
                                </button>
                            ))}
                        </div>
                    )}
                </section>

                {/* Inline Error Card */}
                {errorState && (
                    <section className="mt-5 p-4 rounded-2xl bg-rose-500/10 border border-rose-500/30 text-rose-200">
                        <div className="flex items-start justify-between gap-3">
                            <div className="space-y-1">
                                <p className="font-semibold text-sm text-rose-100">Could not extract media</p>
                                <p className="text-sm text-rose-200/90">{errorState.message}</p>
                            </div>
                            <button
                                type="button"
                                onClick={() => extractMedia(link, true)}
                                className="px-3 py-1.5 rounded-lg bg-rose-500/20 hover:bg-rose-500/30 text-xs font-semibold text-rose-100 shrink-0 transition cursor-pointer"
                            >
                                Retry
                            </button>
                        </div>
                        {errorState.details && (
                            <div className="mt-3">
                                <button
                                    type="button"
                                    onClick={() => setShowErrorDetails((v) => !v)}
                                    className="text-xs text-rose-300 underline underline-offset-2 cursor-pointer"
                                >
                                    {showErrorDetails ? "Hide technical details" : "Show technical details"}
                                </button>
                                {showErrorDetails && (
                                    <pre className="mt-2 p-3 rounded-xl bg-black/40 text-[11px] text-rose-200/80 overflow-x-auto whitespace-pre-wrap max-h-48">
                                        {errorState.details}
                                    </pre>
                                )}
                            </div>
                        )}
                    </section>
                )}

                {/* Loading Skeleton */}
                {isLoading && (
                    <section className="mt-6 bg-white/[0.04] border border-white/10 rounded-2xl p-5 animate-pulse space-y-5">
                        <div className="flex flex-col sm:flex-row gap-4">
                            <div className="w-full sm:w-64 aspect-video rounded-xl bg-white/10 shrink-0" />
                            <div className="flex-1 space-y-3 py-1">
                                <div className="h-5 bg-white/10 rounded w-4/5" />
                                <div className="h-4 bg-white/10 rounded w-2/5" />
                                <div className="flex gap-2 pt-2">
                                    <div className="h-6 bg-white/10 rounded-full w-20" />
                                    <div className="h-6 bg-white/10 rounded-full w-24" />
                                    <div className="h-6 bg-white/10 rounded-full w-20" />
                                </div>
                            </div>
                        </div>
                        <div className="space-y-2.5 pt-2">
                            <div className="h-14 bg-white/5 rounded-xl" />
                            <div className="h-14 bg-white/5 rounded-xl" />
                            <div className="h-14 bg-white/5 rounded-xl" />
                        </div>
                    </section>
                )}

                {/* Extracted Video Preview + Qualities */}
                {!isLoading && media && (
                    <section className="mt-6 space-y-5">
                        {/* Rich Media Details Card */}
                        <div className="bg-white/[0.04] backdrop-blur-xl border border-white/10 rounded-2xl p-4 sm:p-5 shadow-xl space-y-4">
                            <div className="flex flex-col sm:flex-row gap-4 sm:gap-5">
                                {/* Thumbnail with automatic backend proxy fallback for FB/IG/TikTok */}
                                <div className="relative w-full sm:w-64 aspect-video rounded-xl overflow-hidden bg-slate-900 border border-white/10 shrink-0">
                                    {thumbnailSrc ? (
                                        <img
                                            src={thumbnailSrc}
                                            alt={media.title}
                                            className="w-full h-full object-cover"
                                            referrerPolicy="no-referrer"
                                            onError={() => setThumbFallbackStage((stage) => Math.min(stage + 1, 2))}
                                        />
                                    ) : (
                                        <div className="w-full h-full flex flex-col items-center justify-center text-slate-500 text-xs gap-1.5">
                                            <svg className="w-8 h-8 opacity-40" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                                <path strokeLinecap="round" strokeLinejoin="round" strokeWidth="1.5" d="M15 10l4.553-2.276A1 1 0 0121 8.618v6.764a1 1 0 01-1.447.894L15 14M5 18h8a2 2 0 002-2V8a2 2 0 00-2-2H5a2 2 0 00-2 2v8a2 2 0 002 2z" />
                                            </svg>
                                            <span>Preview unavailable</span>
                                        </div>
                                    )}
                                    {media.platform && (
                                        <span className="absolute top-2 left-2 px-2 py-0.5 rounded-md bg-black/75 backdrop-blur text-[11px] font-semibold text-white border border-white/15">
                                            {media.platform}
                                        </span>
                                    )}
                                    {media.max_resolution && (
                                        <span className="absolute top-2 right-2 px-2 py-0.5 rounded-md bg-indigo-600/90 text-[11px] font-bold text-white shadow">
                                            {media.max_resolution}
                                        </span>
                                    )}
                                    {media.duration_string && (
                                        <span className="absolute bottom-2 right-2 px-2 py-0.5 rounded-md bg-black/85 text-xs font-mono font-semibold text-white">
                                            {media.duration_string}
                                        </span>
                                    )}
                                </div>

                                {/* Metadata Details */}
                                <div className="flex-1 min-w-0 flex flex-col justify-between">
                                    <div>
                                        <h2 className="text-base sm:text-lg font-bold text-white leading-snug line-clamp-2" title={media.title}>
                                            {media.title}
                                        </h2>

                                        {media.uploader && (
                                            <div className="mt-1.5 text-xs sm:text-sm">
                                                {media.channel_url ? (
                                                    <a
                                                        href={media.channel_url}
                                                        target="_blank"
                                                        rel="noopener noreferrer"
                                                        className="font-medium text-indigo-300 hover:text-indigo-200 transition"
                                                    >
                                                        {media.uploader} ↗
                                                    </a>
                                                ) : (
                                                    <span className="font-medium text-indigo-300">{media.uploader}</span>
                                                )}
                                            </div>
                                        )}

                                        {/* Stats grid */}
                                        <div className="mt-3 flex flex-wrap items-center gap-2 text-xs text-slate-300">
                                            {formattedViews && (
                                                <span className="px-2.5 py-1 rounded-lg bg-white/5 border border-white/10">
                                                    👁 {formattedViews}
                                                </span>
                                            )}
                                            {formattedLikes && (
                                                <span className="px-2.5 py-1 rounded-lg bg-white/5 border border-white/10">
                                                    👍 {formattedLikes}
                                                </span>
                                            )}
                                            {formattedComments && (
                                                <span className="px-2.5 py-1 rounded-lg bg-white/5 border border-white/10">
                                                    💬 {formattedComments}
                                                </span>
                                            )}
                                            {media.duration_string && (
                                                <span className="px-2.5 py-1 rounded-lg bg-white/5 border border-white/10">
                                                    ⏱ {media.duration_string}
                                                </span>
                                            )}
                                            {formattedDate && (
                                                <span className="px-2.5 py-1 rounded-lg bg-white/5 border border-white/10">
                                                    📅 {formattedDate}
                                                </span>
                                            )}
                                        </div>
                                    </div>

                                    <div className="mt-4 flex flex-wrap items-center gap-2">
                                        {media.cached && (
                                            <span className="px-2.5 py-1 rounded-lg bg-emerald-500/15 border border-emerald-400/20 text-[11px] font-medium text-emerald-300">
                                                ⚡ Instant cache
                                            </span>
                                        )}
                                        <button
                                            type="button"
                                            onClick={() => extractMedia(media.url || link, true)}
                                            className="px-2.5 py-1 rounded-lg bg-white/5 hover:bg-white/10 border border-white/10 text-xs text-slate-300 transition cursor-pointer"
                                        >
                                            Refresh formats
                                        </button>
                                        <a
                                            href={media.webpage_url || media.url || link}
                                            target="_blank"
                                            rel="noopener noreferrer"
                                            className="px-2.5 py-1 rounded-lg bg-white/5 hover:bg-white/10 border border-white/10 text-xs text-slate-300 transition"
                                        >
                                            Open source ↗
                                        </a>
                                        {media.description && (
                                            <button
                                                type="button"
                                                onClick={() => setShowDescription((v) => !v)}
                                                className="px-2.5 py-1 rounded-lg bg-white/5 hover:bg-white/10 border border-white/10 text-xs text-slate-300 transition cursor-pointer"
                                            >
                                                {showDescription ? "Hide description" : "Description"}
                                            </button>
                                        )}
                                    </div>
                                </div>
                            </div>

                            {showDescription && media.description && (
                                <div className="pt-3 border-t border-white/10 text-xs sm:text-sm text-slate-300/90 whitespace-pre-line leading-relaxed">
                                    {media.description}
                                </div>
                            )}
                        </div>

                        {/* Download Status Banner */}
                        {downloadNotice && (
                            <div className="px-4 py-3 rounded-xl bg-indigo-500/15 border border-indigo-400/30 text-indigo-200 text-xs sm:text-sm flex items-center justify-between gap-3">
                                <span>{downloadNotice}</span>
                                <button
                                    type="button"
                                    onClick={() => setDownloadNotice("")}
                                    className="text-indigo-300 hover:text-white text-xs shrink-0 cursor-pointer"
                                >
                                    Dismiss
                                </button>
                            </div>
                        )}

                        {/* Quality Selector Panel */}
                        <div className="bg-white/[0.04] backdrop-blur-xl border border-white/10 rounded-2xl overflow-hidden shadow-xl">
                            {/* Tabs */}
                            <div className="grid grid-cols-2 p-2 bg-slate-900/70 border-b border-white/10 gap-2">
                                <button
                                    type="button"
                                    onClick={() => setActiveTab("Video")}
                                    className={`py-2.5 px-4 rounded-xl text-sm font-semibold transition flex items-center justify-center gap-2 cursor-pointer ${
                                        activeTab === "Video"
                                            ? "bg-indigo-600 text-white shadow-md shadow-indigo-600/25"
                                            : "text-slate-400 hover:text-white hover:bg-white/5"
                                    }`}
                                >
                                    <span>🎬 Video</span>
                                    <span className="px-2 py-0.5 rounded-full text-xs bg-black/25">
                                        {videoFormats.length}
                                    </span>
                                </button>

                                <button
                                    type="button"
                                    onClick={() => setActiveTab("Audio")}
                                    className={`py-2.5 px-4 rounded-xl text-sm font-semibold transition flex items-center justify-center gap-2 cursor-pointer ${
                                        activeTab === "Audio"
                                            ? "bg-purple-600 text-white shadow-md shadow-purple-600/25"
                                            : "text-slate-400 hover:text-white hover:bg-white/5"
                                    }`}
                                >
                                    <span>🎵 Audio</span>
                                    <span className="px-2 py-0.5 rounded-full text-xs bg-black/25">
                                        {audioFormats.length}
                                    </span>
                                </button>
                            </div>

                            {/* Format Rows */}
                            <div className="divide-y divide-white/5">
                                {visibleFormats.length > 0 ? (
                                    visibleFormats.map((f) => {
                                        const isDownloading = downloadingId === f.format_id;
                                        const bitrateText = formatBitrate(f.bitrate || f.abr);
                                        return (
                                            <div
                                                key={f.format_id}
                                                className="p-4 flex flex-col sm:flex-row sm:items-center justify-between gap-3 hover:bg-white/[0.03] transition"
                                            >
                                                <div className="min-w-0 space-y-1.5">
                                                    <div className="flex flex-wrap items-center gap-2">
                                                        <span className="font-semibold text-sm sm:text-base text-white">
                                                            {f.label || f.quality}
                                                        </span>
                                                        {f.badge && (
                                                            <span
                                                                className={`px-2 py-0.5 text-[11px] font-semibold rounded-md border ${badgeClasses(
                                                                    f.badge
                                                                )}`}
                                                            >
                                                                {f.badge}
                                                            </span>
                                                        )}
                                                    </div>

                                                    <div className="flex flex-wrap items-center gap-2 text-xs text-slate-400">
                                                        <span className="px-2 py-0.5 rounded bg-white/5 border border-white/10 uppercase font-mono text-[11px] text-slate-200">
                                                            {f.ext}
                                                        </span>
                                                        {f.resolution && <span>{f.resolution}</span>}
                                                        {f.fps && f.fps > 0 && (
                                                            <span className={f.fps >= 50 ? "text-amber-300 font-medium" : ""}>
                                                                • {f.fps} fps
                                                            </span>
                                                        )}
                                                        {bitrateText && <span>• {bitrateText}</span>}
                                                        {f.vcodec && <span>• {f.vcodec}</span>}
                                                        {f.acodec && (
                                                            <span>• {f.type === "Video" ? `Audio: ${f.acodec}` : f.acodec}</span>
                                                        )}
                                                        <span className={f.instant ? "text-emerald-400" : "text-sky-300"}>
                                                            • {f.instant ? "⚡ Instant" : "HD Merge"}
                                                        </span>
                                                    </div>
                                                </div>

                                                <div className="flex items-center justify-between sm:justify-end gap-3 shrink-0">
                                                    <div className="text-right">
                                                        <span className="inline-block px-2.5 py-1 rounded-lg bg-slate-900/90 border border-white/10 text-xs sm:text-sm font-mono font-semibold text-slate-200">
                                                            {formatFileSize(f.filesize, f.filesizeEstimated)}
                                                        </span>
                                                    </div>

                                                    <button
                                                        type="button"
                                                        onClick={() => handleDownload(f)}
                                                        disabled={isDownloading}
                                                        className={`px-4 py-2 rounded-xl text-xs sm:text-sm font-bold transition flex items-center gap-1.5 cursor-pointer ${
                                                            isDownloading
                                                                ? "bg-indigo-500/30 text-indigo-200 border border-indigo-400/30"
                                                                : "bg-white text-slate-950 hover:bg-indigo-100 active:scale-[0.97] shadow"
                                                        }`}
                                                    >
                                                        {isDownloading ? (
                                                            <>
                                                                <svg className="animate-spin h-3.5 w-3.5" viewBox="0 0 24 24" fill="none">
                                                                    <circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4" />
                                                                    <path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4z" />
                                                                </svg>
                                                                Starting...
                                                            </>
                                                        ) : (
                                                            <>
                                                                <svg className="w-4 h-4" fill="none" stroke="currentColor" viewBox="0 0 24 24">
                                                                    <path strokeLinecap="round" strokeLinejoin="round" strokeWidth="2.2" d="M4 16v1a3 3 0 003 3h10a3 3 0 003-3v-1m-4-4l-4 4m0 0l-4-4m4 4V4" />
                                                                </svg>
                                                                Download
                                                            </>
                                                        )}
                                                    </button>
                                                </div>
                                            </div>
                                        );
                                    })
                                ) : (
                                    <div className="p-8 text-center text-sm text-slate-400">
                                        No {activeTab.toLowerCase()} formats available for this link.
                                    </div>
                                )}
                            </div>
                        </div>
                    </section>
                )}
            </main>

            {/* Footer */}
            <footer className="relative z-10 py-5 text-center text-slate-500 text-xs sm:text-sm px-4">
                <p>
                    © {new Date().getFullYear()} Created by{" "}
                    <a
                        href="https://github.com/TharushaAkash"
                        target="_blank"
                        rel="noopener noreferrer"
                        className="text-indigo-400 hover:text-indigo-300 transition-colors font-medium"
                    >
                        TharushaAkash
                    </a>{" "}
                    &amp;&amp;{" "}
                    <a
                        href="https://github.com/naadesh369x"
                        target="_blank"
                        rel="noopener noreferrer"
                        className="text-purple-400 hover:text-purple-300 transition-colors font-medium"
                    >
                        naadesh369x
                    </a>
                </p>
            </footer>
        </div>
    );
}
