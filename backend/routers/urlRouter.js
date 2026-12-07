import express from 'express'
import getInfo, { download, proxyThumbnail } from '../controllers/urlController.js';

const router = express.Router();

router.post('/', getInfo);
router.get('/download', download);
router.get('/thumbnail', proxyThumbnail);

export default router;
