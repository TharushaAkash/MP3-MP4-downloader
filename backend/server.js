import express from 'express'
import cors from 'cors'
import dotenv from 'dotenv'
import router from './routers/urlRouter.js'

dotenv.config()

const app = express()
const PORT = process.env.PORT || 5000

app.use(cors())
app.use(express.json())

app.get('/api/health', (_req, res) => {
  res.status(200).json({ ok: true, service: 'mp3-mp4-downloader-backend' })
})

app.use('/api/url', router)

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`)
})
