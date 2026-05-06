import express from 'express'
import cors from 'cors'
import dotenv from 'dotenv'
import router from './routers/urlRouter.js'

dotenv.config()

const app = express()
const PORT = process.env.PORT || 5000

app.use(cors({
    origin: ['https://online-vc.vercel.app', 'http://localhost:5173', 'http://localhost:3000'],
    methods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
    credentials: true,
    allowedHeaders: ['Content-Type', 'Authorization']
}))
app.use(express.json())

app.use('/api/url', router)

app.listen(PORT, () => {
  console.log(`Server running on port ${PORT}`)
})
