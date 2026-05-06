import { spawn } from 'child_process'
import fs from 'fs'
import os from 'os'
import path from 'path'

const ytDlpBin = process.env.YTDLP_PATH || (process.platform === 'win32' ? 'yt-dlp.exe' : 'yt-dlp')

const missingMessage =
  'yt-dlp not found. Set YTDLP_PATH (example: /usr/local/bin/yt-dlp in Docker or D:\\tools\\yt-dlp\\yt-dlp.exe on Windows).'

const normalizeFormats = (formats = []) => {
  return formats
    .filter((f) => f?.format_id)
    .filter((f) => !(f.ext === 'mhtml' || (f.format_note && f.format_note.includes('storyboard'))))
    .filter((f) => !(f.vcodec === 'none' && f.acodec === 'none'))
    .map((f) => {
      const isAudioOnly = f.vcodec === 'none' && f.acodec !== 'none'
      const hasVideo = !!(f.vcodec && f.vcodec !== 'none')
      const quality = f.format_note || f.resolution || (f.height ? `${f.height}p` : 'unknown')

      return {
        format_id: f.format_id,
        quality,
        ext: f.ext,
        type: isAudioOnly ? 'Audio' : 'Video',
        isAudioOnly,
        hasVideo,
        height: f.height || null,
        abr: f.abr || null,
        filesize: f.filesize || f.filesize_approx || null,
      }
    })
}

export default async function getInfo(req, res) {
  try {
    const { url } = req.body

    if (!url) {
      return res.status(400).json({ error: 'url is required' })
    }

    const yt = spawn(ytDlpBin, ['-J', url])
    let stdoutData = ''
    let stderrData = ''
    let responded = false

    yt.on('error', (error) => {
      if (responded) return
      responded = true
      if (error.code === 'ENOENT') {
        return res.status(500).json({ error: missingMessage })
      }
      return res.status(500).json({ error: error.message })
    })

    yt.stdout.on('data', (data) => {
      stdoutData += data.toString()
    })

    yt.stderr.on('data', (data) => {
      stderrData += data.toString()
    })

    yt.on('close', (code) => {
      if (responded) return
      responded = true

      if (code !== 0) {
        return res.status(500).json({ error: stderrData || 'Failed to fetch video info' })
      }

      try {
        const data = JSON.parse(stdoutData)
        const availableFormats = normalizeFormats(data.formats)

        return res.status(200).json({
          url,
          title: data.title,
          formats: availableFormats,
        })
      } catch (err) {
        return res.status(500).json({ error: `Failed to parse video data: ${err.message}` })
      }
    })
  } catch (err) {
    return res.status(500).json({ message: err.message })
  }
}

export async function download(req, res) {
  try {
    const { url, format_id, ext = 'mp4', title = 'download' } = req.query

    if (!url) {
      return res.status(400).json({ error: 'url is required' })
    }

    const encodedTitle = encodeURIComponent(title)
    const asciiTitle = title.replace(/[^\x20-\x7E]/g, '').replace(/["\\]/g, '').trim() || 'download'

    if (ext === 'mp3') {
      const tempFileName = `audio_${Date.now()}`
      const tempTemplate = path.join(os.tmpdir(), `${tempFileName}.%(ext)s`)
      const finalFilePath = path.join(os.tmpdir(), `${tempFileName}.mp3`)

      const args = ['-x', '--audio-format', 'mp3', '--audio-quality', '0', '-o', tempTemplate, url]
      const yt = spawn(ytDlpBin, args)

      yt.on('error', (error) => {
        if (!res.headersSent) {
          if (error.code === 'ENOENT') {
            return res.status(500).json({ error: missingMessage })
          }
          return res.status(500).json({ error: error.message })
        }
      })

      yt.on('close', (code) => {
        if (code === 0 && fs.existsSync(finalFilePath)) {
          res.setHeader('Content-Disposition', `attachment; filename="${asciiTitle}.mp3"; filename*=UTF-8''${encodedTitle}.mp3`)
          res.setHeader('Content-Type', 'audio/mpeg')

          const fileStream = fs.createReadStream(finalFilePath)
          fileStream.pipe(res)
          fileStream.on('close', () => {
            try {
              fs.unlinkSync(finalFilePath)
            } catch {
              // ignore cleanup errors
            }
          })
        } else if (!res.headersSent) {
          res.status(500).json({ error: 'Failed to convert to MP3' })
        }
      })

      return
    }

    const args = format_id ? ['-f', format_id, '-o', '-', url] : ['-o', '-', url]
    const yt = spawn(ytDlpBin, args)

    yt.on('error', (error) => {
      if (!res.headersSent) {
        if (error.code === 'ENOENT') {
          return res.status(500).json({ error: missingMessage })
        }
        return res.status(500).json({ error: error.message })
      }
    })

    res.setHeader('Content-Disposition', `attachment; filename="${asciiTitle}.${ext}"; filename*=UTF-8''${encodedTitle}.${ext}`)
    res.setHeader('Content-Type', 'application/octet-stream')
    yt.stdout.pipe(res)
  } catch (err) {
    if (!res.headersSent) {
      res.status(500).json({ message: err.message })
    }
  }
}
