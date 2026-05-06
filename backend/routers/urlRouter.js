import express from 'express'
import getInfo, { downlaod } from '../controllers/urlController.js';

const router = express.Router();

router.post('/', getInfo);
router.post('/download', downlaod);

export default router;