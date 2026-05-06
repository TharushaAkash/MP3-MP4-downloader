import express from 'express'
import getInfo from '../controllers/urlController.js';

const router = express.Router();

router.post('/', getInfo);

export default router;