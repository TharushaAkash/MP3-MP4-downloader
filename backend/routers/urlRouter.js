import express from 'express'
import getInfo, { download } from '../controllers/urlController.js'

const router = express.Router()

router.post('/', getInfo)
router.get('/', download)
router.get('/download', download)

export default router
