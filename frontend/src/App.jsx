import { useEffect, useMemo, useState } from 'react'
import './App.css'

const platforms = [
  { name: 'YouTube', url: 'www.youtube.com', icon: 'YT' },
  { name: 'TikTok', url: 'www.tiktok.com', icon: 'TK' },
  { name: 'Facebook', url: 'www.facebook.com', icon: 'FB' },
  { name: 'Instagram', url: 'www.instagram.com', icon: 'IG' },
  { name: 'Vimeo', url: 'www.vimeo.com', icon: 'V' },
  { name: 'SoundCloud', url: 'www.soundcloud.com', icon: 'SC' },
]

const API_BASE = (import.meta.env.VITE_API_BASE || '').replace(/\/$/, '')
const API_ROOT = API_BASE ? `${API_BASE}/api/url` : '/api/url'

const parseApiError = async (response, fallbackMessage) => {
  try {
    const data = await response.json()
    return data?.error || data?.message || fallbackMessage
  } catch {
    return fallbackMessage
  }
}

const formatFileSize = (bytes) => {
  if (!bytes || Number.isNaN(Number(bytes))) return 'Unknown size'
  const size = Number(bytes)
  const units = ['B', 'KB', 'MB', 'GB']
  let index = 0
  let value = size

  while (value >= 1024 && index < units.length - 1) {
    value /= 1024
    index += 1
  }

  return `${value.toFixed(index === 0 ? 0 : 1)} ${units[index]}`
}

function App() {
  const [isDark, setIsDark] = useState(() => {
    const saved = localStorage.getItem('theme')
    if (saved) return saved === 'dark'
    return window.matchMedia('(prefers-color-scheme: dark)').matches
  })
  const [query, setQuery] = useState('')
  const [progress, setProgress] = useState(0)
  const [status, setStatus] = useState('idle')
  const [message, setMessage] = useState('Paste a video URL, then get formats.')
  const [showFormatMenu, setShowFormatMenu] = useState(false)
  const [mediaTitle, setMediaTitle] = useState('')
  const [allFormats, setAllFormats] = useState([])
  const [selectedType, setSelectedType] = useState('mp4')
  const [selectedFormatId, setSelectedFormatId] = useState('')

  const filteredFormats = useMemo(() => {
    if (selectedType === 'mp3') {
      return allFormats
        .filter((f) => f.isAudioOnly)
        .sort((a, b) => (b.abr || 0) - (a.abr || 0))
    }

    return allFormats
      .filter((f) => f.hasVideo && f.ext === 'mp4')
      .sort((a, b) => (b.height || 0) - (a.height || 0))
  }, [allFormats, selectedType])

  useEffect(() => {
    document.documentElement.setAttribute('data-theme', isDark ? 'dark' : 'light')
    localStorage.setItem('theme', isDark ? 'dark' : 'light')
  }, [isDark])

  useEffect(() => {
    if (!filteredFormats.length) {
      setSelectedFormatId('')
      return
    }

    setSelectedFormatId(filteredFormats[0].format_id)
  }, [filteredFormats])

  const fetchFormats = async () => {
    if (!query.trim()) {
      setStatus('error')
      setMessage('Please enter a video URL first.')
      return
    }

    try {
      setStatus('fetching')
      setMessage('Fetching available qualities...')
      setProgress(20)
      setShowFormatMenu(true)

      const response = await fetch(API_ROOT, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: query.trim() }),
      })

      if (!response.ok) {
        const message = await parseApiError(response, 'Could not load available formats')
        throw new Error(message)
      }

      const data = await response.json()
      setAllFormats(data.formats || [])
      setMediaTitle(data.title || '')
      setStatus('ready')
      setProgress(100)
      setMessage('Formats loaded. Choose type and quality, then start download.')
    } catch (error) {
      setStatus('error')
      setProgress(0)
      setMessage(error.message || 'Failed to fetch formats.')
      setShowFormatMenu(false)
    }
  }

  const startDownload = async () => {
    if (!selectedFormatId) {
      setStatus('error')
      setMessage('Select a quality option first.')
      return
    }

    try {
      setStatus('downloading')
      setMessage(`Starting ${selectedType.toUpperCase()} download...`)
      setProgress(5)

      const params = new URLSearchParams({
        url: query.trim(),
        format_id: selectedFormatId,
        type: selectedType,
      })

      const response = await fetch(`${API_ROOT}?${params.toString()}`)
      if (!response.ok) {
        const message = await parseApiError(response, 'Download failed to start')
        throw new Error(message)
      }

      const contentLength = Number(response.headers.get('content-length') || 0)
      const reader = response.body?.getReader()
      const chunks = []
      let received = 0

      if (!reader) {
        throw new Error('Browser cannot read download stream')
      }

      while (true) {
        const { done, value } = await reader.read()
        if (done) break
        chunks.push(value)
        received += value.length

        if (contentLength > 0) {
          const next = Math.min(95, Math.round((received / contentLength) * 100))
          setProgress(next)
          setMessage(`Downloading... ${next}%`)
        } else {
          setProgress((prev) => Math.min(95, prev + 3))
          setMessage('Downloading...')
        }
      }

      const blob = new Blob(chunks, {
        type: selectedType === 'mp3' ? 'audio/mpeg' : 'video/mp4',
      })
      const fileUrl = window.URL.createObjectURL(blob)
      const a = document.createElement('a')
      a.href = fileUrl
      a.download = `${(mediaTitle || 'download').replace(/[\\/:*?"<>|]/g, '_')}.${selectedType}`
      document.body.appendChild(a)
      a.click()
      a.remove()
      window.URL.revokeObjectURL(fileUrl)

      setStatus('success')
      setProgress(100)
      setMessage(`${selectedType.toUpperCase()} download complete.`)
    } catch (error) {
      setStatus('error')
      setMessage(error.message || 'Download failed.')
    }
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
            placeholder="Paste video URL"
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
            <button className="search-btn" onClick={fetchFormats}>
              Get Qualities
            </button>
          </div>
        </header>

        <section className="hero fade-in-up">
          <h2>Download Video or MP3</h2>
          <p>Load formats, pick quality, then download</p>
        </section>

        {showFormatMenu && (
          <section className="progress-panel fade-in-up">
            <div className="format-type-row">
              <button
                className={`type-btn ${selectedType === 'mp4' ? 'active' : ''}`}
                onClick={() => setSelectedType('mp4')}
              >
                MP4
              </button>
              <button
                className={`type-btn ${selectedType === 'mp3' ? 'active' : ''}`}
                onClick={() => setSelectedType('mp3')}
              >
                MP3
              </button>
            </div>

            <div className="quality-list">
              {filteredFormats.length ? (
                filteredFormats.slice(0, 10).map((format) => (
                  <label key={`${selectedType}-${format.format_id}`} className="quality-item">
                    <input
                      type="radio"
                      name="quality"
                      value={format.format_id}
                      checked={selectedFormatId === format.format_id}
                      onChange={(e) => setSelectedFormatId(e.target.value)}
                    />
                    <span>
                      {selectedType === 'mp3'
                        ? `${format.abr || 'Unknown'} kbps`
                        : `${format.quality || format.height || 'Unknown'} (${format.ext})`}
                    </span>
                    <small>{formatFileSize(format.filesize)}</small>
                  </label>
                ))
              ) : (
                <p className="progress-message">No formats available for this type.</p>
              )}
            </div>

            <button className="search-btn" onClick={startDownload} disabled={!selectedFormatId}>
              Download {selectedType.toUpperCase()}
            </button>
          </section>
        )}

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
