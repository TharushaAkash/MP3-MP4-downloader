import { useState } from "react";
import axios from "axios";

export default function Home(){
    const [link, setLink] = useState("");
    const [showDetail, setShowDetail] = useState(false);
    const [title, setTitle] = useState("");
    const [formats, setFormats] = useState([]);
    const [selectedFormat, setSelectedFormat] = useState(null);
    const [isLoading, setIsLoading] = useState(false);

    const handleLink = (e) => {
        setLink(e.target.value);
    }

    async function handleSubmit () {
        if (!link) return;
        try {
            setIsLoading(true);
            setShowDetail(false);
            const response = await axios.post(import.meta.env.VITE_API_URI,{
                url: link
            });

            if(response){
                setTitle(response.data.title);
                
                // Group or format the options clearly for the user
                const receivedFormats = response.data.formats || [];
                // Sort by type (Video first) then by format_id just to be safe
                receivedFormats.sort((a, b) => a.type.localeCompare(b.type));

                setFormats(receivedFormats);
                if(receivedFormats.length > 0){
                    setSelectedFormat(receivedFormats[0]);
                }
                setShowDetail(true);
            }
        }catch(err){
            console.error(err);
            const errorMsg = err.response?.data?.error || err.message;
            const details = err.response?.data?.details || '';
            alert(`Oops! Something went wrong:\n\n${errorMsg}\n\n${details}`);
        } finally {
            setIsLoading(false);
        }
    }

    function handleDownload() {
        if (!selectedFormat) return;
        // Trigger a native browser download by using a GET request
        const downloadUrl = `${import.meta.env.VITE_API_URI}/download?url=${encodeURIComponent(link)}&format_id=${selectedFormat.format_id}&ext=${selectedFormat.ext}&title=${encodeURIComponent(title)}`;
        
        // This will open the download manager in the browser natively
        window.location.href = downloadUrl;
    }

    return (
        <div className="min-h-screen bg-gray-950 flex justify-center items-center relative overflow-hidden font-sans">
            {/* Background Gradients */}
            <div className="absolute top-[-10%] left-[-10%] w-96 h-96 bg-purple-600 rounded-full mix-blend-multiply filter blur-[128px] opacity-40 animate-blob"></div>
            <div className="absolute top-[20%] right-[-10%] w-96 h-96 bg-indigo-600 rounded-full mix-blend-multiply filter blur-[128px] opacity-40 animate-blob animation-delay-2000"></div>
            <div className="absolute bottom-[-20%] left-[20%] w-96 h-96 bg-blue-600 rounded-full mix-blend-multiply filter blur-[128px] opacity-40 animate-blob animation-delay-4000"></div>

            {/* Main Glass Card */}
            <div className="relative z-10 w-full max-w-lg p-8 mx-4 bg-white/5 backdrop-blur-2xl border border-white/10 rounded-3xl shadow-[0_8px_32px_0_rgba(0,0,0,0.37)]">
                
                <div className="flex flex-col items-center mb-8">
                    <div className="p-3 bg-gradient-to-br from-indigo-500 to-purple-600 rounded-2xl shadow-lg mb-4">
                        <svg className="w-8 h-8 text-white" fill="none" stroke="currentColor" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth="2" d="M7 4v16M17 4v16M3 8h4m10 0h4M3 12h18M3 16h4m10 0h4M4 20h16a1 1 0 001-1V5a1 1 0 00-1-1H4a1 1 0 00-1 1v14a1 1 0 001 1z"></path></svg>
                    </div>
                    <h1 className="text-2xl sm:text-3xl font-extrabold text-transparent bg-clip-text bg-gradient-to-r from-indigo-300 to-purple-300 tracking-tight">
                        Media Downloader
                    </h1>
                    <p className="text-gray-400 text-sm mt-2 text-center">Download any video or audio in seconds</p>
                </div>

                <div className="space-y-4">
                    <div className="relative">
                        <input
                            type="text"
                            placeholder="Paste your link here..."
                            onChange={handleLink}
                            value={link}
                            className="w-full px-5 py-4 bg-black/20 border border-white/10 rounded-xl text-white placeholder-gray-500 focus:outline-none focus:ring-2 focus:ring-indigo-500 transition-all duration-300"
                        />
                    </div>

                    <button 
                        onClick={handleSubmit}
                        disabled={isLoading || !link}
                        className={`w-full py-4 rounded-xl font-semibold text-white tracking-wide transition-all duration-300 transform active:scale-[0.98]
                            ${isLoading || !link 
                                ? 'bg-gray-800/50 cursor-not-allowed text-gray-500 border border-white/5' 
                                : 'bg-gradient-to-r from-indigo-600 to-purple-600 hover:from-indigo-500 hover:to-purple-500 shadow-lg shadow-indigo-500/25'
                            }`}
                    >
                        {isLoading ? (
                            <span className="flex items-center justify-center gap-2">
                                <svg className="animate-spin h-5 w-5 text-white" xmlns="http://www.w3.org/2000/svg" fill="none" viewBox="0 0 24 24"><circle className="opacity-25" cx="12" cy="12" r="10" stroke="currentColor" strokeWidth="4"></circle><path className="opacity-75" fill="currentColor" d="M4 12a8 8 0 018-8V0C5.373 0 0 5.373 0 12h4zm2 5.291A7.962 7.962 0 014 12H0c0 3.042 1.135 5.824 3 7.938l3-2.647z"></path></svg>
                                Processing...
                            </span>
                        ) : 'Extract Formats'}
                    </button>
                </div>

                {/* Details Section with Animation */}
                <div className={`mt-6 transition-all duration-500 overflow-hidden ${showDetail ? 'max-h-[500px] opacity-100' : 'max-h-0 opacity-0'}`}>
                    <div className="p-5 bg-black/20 border border-white/10 rounded-2xl space-y-4">
                        
                        <div className="space-y-1">
                            <p className="text-xs text-indigo-400 font-semibold uppercase tracking-wider">Video Title</p>
                            <p className="text-white text-sm sm:text-base font-medium line-clamp-2" title={title}>{title}</p>
                        </div>

                        {formats.length > 0 ? (
                            <div className="space-y-2">
                                <p className="text-xs text-purple-400 font-semibold uppercase tracking-wider">Select Format</p>
                                <div className="relative">
                                    <select 
                                        className="w-full appearance-none bg-black/40 border border-white/10 text-white p-3 pr-10 rounded-xl outline-none focus:ring-2 focus:ring-purple-500 transition-all cursor-pointer"
                                        onChange={(e) => setSelectedFormat(formats.find(f => f.format_id === e.target.value))}
                                    >
                                        {formats.map((f, i) => (
                                            <option key={i} value={f.format_id} className="bg-gray-900 text-white">
                                                {f.type} - {f.quality} ({f.ext})
                                            </option>
                                        ))}
                                    </select>
                                    <div className="pointer-events-none absolute inset-y-0 right-0 flex items-center px-4 text-gray-400">
                                        <svg className="fill-current h-4 w-4" xmlns="http://www.w3.org/2000/svg" viewBox="0 0 20 20"><path d="M9.293 12.95l.707.707L15.657 8l-1.414-1.414L10 10.828 5.757 6.586 4.343 8z"/></svg>
                                    </div>
                                </div>

                                <button 
                                    onClick={handleDownload}
                                    className="w-full mt-4 py-3 bg-white text-gray-900 rounded-xl font-bold hover:bg-gray-100 transition-all active:scale-[0.98] shadow-[0_0_20px_rgba(255,255,255,0.2)] flex items-center justify-center gap-2"
                                >
                                    <svg className="w-5 h-5" fill="none" stroke="currentColor" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path strokeLinecap="round" strokeLinejoin="round" strokeWidth="2" d="M4 16v1a3 3 0 003 3h10a3 3 0 003-3v-1m-4-4l-4 4m0 0l-4-4m4 4V4"></path></svg>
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

            {/* Copyright Footer */}
            <div className="absolute bottom-4 text-center w-full z-10 text-gray-500 text-xs sm:text-sm px-4">
                <p>
                    © {new Date().getFullYear()} Created by{' '}
                    <a href="https://github.com/TharushaAkash" target="_blank" rel="noopener noreferrer" className="text-indigo-400 hover:text-indigo-300 transition-colors font-medium">TharushaAkash</a>
                    {' '}&&{' '}
                    <a href="https://github.com/naadesh369x" target="_blank" rel="noopener noreferrer" className="text-purple-400 hover:text-purple-300 transition-colors font-medium">naadesh369x</a>
                </p>
            </div>
        </div>
    )
}