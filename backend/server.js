import express from 'express'
import cors from 'cors'
import dotenv from 'dotenv'
import fs from 'fs'
import { spawn } from 'child_process'
import router from './routers/urlRouter.js'

dotenv.config()

const app = express()
const PORT = process.env.PORT || 5000

// Start local bgutil PO Token provider server if built into the Docker image (/opt/bgutil)
const BGUTIL_SCRIPT = '/opt/bgutil/server/build/main.js'
let bgutilProcess = null
let bgutilReady = false

function startBgutilServer() {
  if (!fs.existsSync(BGUTIL_SCRIPT)) return

  console.log('Starting local bgutil PO Token provider on 127.0.0.1:4416...')
  bgutilProcess = spawn('node', [BGUTIL_SCRIPT, '--port', '4416', '--host', '127.0.0.1'], {
    stdio: ['ignore', 'pipe', 'pipe'],
  })

  bgutilProcess.stdout.on('data', (data) => {
    const text = data.toString().trim()
    if (text) console.log(`[bgutil] ${text}`)
    if (/listening|started|4416/i.test(text)) {
      bgutilReady = true
    }
  })

  bgutilProcess.stderr.on('data', (data) => {
    const text = data.toString().trim()
    if (text) console.error(`[bgutil] ${text}`)
  })

  bgutilProcess.on('exit', (code) => {
    bgutilReady = false
    console.warn(`[bgutil] exited with code ${code}; restarting in 5s...`)
    setTimeout(startBgutilServer, 5000)
  })
}

startBgutilServer()

const shutdown = () => {
  if (bgutilProcess && !bgutilProcess.killed) {
    bgutilProcess.kill()
  }
  process.exit(0)
}
process.on('SIGTERM', shutdown)
process.on('SIGINT', shutdown)

app.use(cors({
  origin: '*',
  methods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
  allowedHeaders: ['Content-Type', 'Authorization', 'Origin', 'X-Requested-With', 'Accept']
}))
app.use(express.json())

app.get('/api/health', (req, res) => {
  const proxyList = (process.env.YTDLP_PROXIES || '')
    .split(/[\n,]+/)
    .map((p) => p.trim())
    .filter(Boolean)
  const proxyCount = proxyList.length || (process.env.YTDLP_PROXY?.trim() ? 1 : 0)
  const hasCookies = Boolean(
    process.env.YOUTUBE_COOKIES_BASE64?.trim() ||
    process.env.YOUTUBE_COOKIES?.trim() ||
    (process.env.YTDLP_COOKIES_PATH?.trim() && fs.existsSync(process.env.YTDLP_COOKIES_PATH.trim())) ||
    fs.existsSync('/etc/secrets/cookies.txt') ||
    fs.existsSync('cookies.txt')
  )
  res.json({
    status: 'ok',
    potProvider: bgutilReady,
    hasCookies,
    proxyCount,
    timestamp: new Date().toISOString(),
  })
})

app.use('/api/url', router)

app.listen(PORT, '0.0.0.0', () => {
  console.log(`Server running on port ${PORT}`)
})
