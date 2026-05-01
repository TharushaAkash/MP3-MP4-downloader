import { useEffect, useRef, useState } from 'react'
import './App.css'

const platforms = [
  { name: 'YouTube', url: 'www.youtube.com', icon: 'YT' },
  { name: 'TikTok', url: 'www.tiktok.com', icon: 'TK' },
  { name: 'Facebook', url: 'www.facebook.com', icon: 'FB' },
  { name: 'Instagram', url: 'www.instagram.com', icon: 'IG' },
  { name: 'Vimeo', url: 'www.vimeo.com', icon: 'V' },
  { name: 'SoundCloud', url: 'www.soundcloud.com', icon: 'SC' },
]

function App() {
  const timerRef = useRef(null)
  const [isDark, setIsDark] = useState(() => {
    const saved = localStorage.getItem('theme')
    if (saved) return saved === 'dark'
    return window.matchMedia('(prefers-color-scheme: dark)').matches
  })
  const [query, setQuery] = useState('')
  const [progress, setProgress] = useState(0)
  const [status, setStatus] = useState('idle')
  const [message, setMessage] = useState('Paste a video URL, then start download.')
  const [showFormatMenu, setShowFormatMenu] = useState(false)

  useEffect(() => {
    document.documentElement.setAttribute('data-theme', isDark ? 'dark' : 'light')
    localStorage.setItem('theme', isDark ? 'dark' : 'light')
  }, [isDark])

  useEffect(() => {
    return () => {
      if (timerRef.current) {
        clearInterval(timerRef.current)
      }
    }
  }, [])

  const startDownload = (format) => {
    if (!query.trim()) {
      setStatus('error')
      setMessage('Please enter a video URL or title first.')
      setShowFormatMenu(false)
      return
    }

    if (timerRef.current) {
      clearInterval(timerRef.current)
    }

    setStatus('downloading')
    setMessage(`Preparing ${format} download...`)
    setProgress(0)
    setShowFormatMenu(false)

    timerRef.current = setInterval(() => {
      setProgress((prev) => {
        const step = Math.floor(Math.random() * 15) + 7
        const next = Math.min(prev + step, 100)

        if (next >= 100) {
          clearInterval(timerRef.current)
          timerRef.current = null
          const success = Math.random() > 0.15
          setStatus(success ? 'success' : 'error')
          setMessage(
            success
              ? `${format} download complete. Your file is ready.`
              : 'Download failed. Try another URL or retry.',
          )
        } else {
          setMessage(`Downloading... ${next}%`)
        }

        return next
      })
    }, 450)
  }

  return (
    <div className="app-shell">
      <aside className="sidebar">
        <h1 className="brand">Quick Search</h1>
        <nav>
          <button className="nav-item active">Downloader</button>
          <button className="nav-item">Video to MP3</button>
        </nav>
      </aside>

      <main className="content">
        <header className="topbar fade-in-down">
          <input
            className="search-input"
            type="text"
            placeholder="Paste video URL or type video title"
            value={query}
            onChange={(event) => setQuery(event.target.value)}
          />
          <button
            className="theme-switch"
            onClick={() => setIsDark((prev) => !prev)}
            aria-label="Toggle theme"
            title="Toggle theme"
          >
            <span className={`switch-track ${isDark ? 'dark' : 'light'}`}>
              <span className="switch-thumb" />
              <span className="switch-icon sun">Sun</span>
              <span className="switch-icon moon">Moon</span>
            </span>
          </button>
          <div className="download-actions">
            <button
              className="search-btn"
              onClick={() => setShowFormatMenu((prev) => !prev)}
            >
              Download
            </button>
            {showFormatMenu && (
              <div className="format-menu">
                <button className="format-btn" onClick={() => startDownload('MP3')}>
                  Download MP3
                </button>
                <button className="format-btn" onClick={() => startDownload('MP4')}>
                  Download MP4
                </button>
              </div>
            )}
          </div>
        </header>

        <section className="hero fade-in-up">
          <h2>Search Video Name from YouTube</h2>
          <p>Click a site below to find your favorite videos easily</p>
        </section>

        <section className="progress-panel fade-in-up">
          <div className="progress-row">
            <strong>Download Status</strong>
            <span className={`status-chip ${status}`}>{status.toUpperCase()}</span>
          </div>
          <p className="progress-message">{message}</p>
          <div className="progress-bar">
            <div className="progress-fill" style={{ width: `${progress}%` }} />
          </div>
        </section>

        <section className="platform-grid">
          {platforms.map((platform, index) => (
            <a
              key={platform.name}
              className="platform-card"
              href={`https://${platform.url}`}
              target="_blank"
              rel="noreferrer"
              style={{ animationDelay: `${index * 80}ms` }}
            >
              <span className="platform-icon">{platform.icon}</span>
              <div>
                <h3>{platform.name}</h3>
                <p>{platform.url}</p>
              </div>
            </a>
          ))}
        </section>
      </main>
    </div>
  )
}

export default App
