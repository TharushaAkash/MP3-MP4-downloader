# VeloGrab Free AI Subtitle Worker (Cloudflare Workers)

Deploy your own **0ms cold-start, 100% free** AI subtitle generator for VeloGrab Desktop & Android in 2 minutes.

## Quick Deploy Steps
1. Sign up for a free Cloudflare account (`dash.cloudflare.com`) and optional free Groq API key (`console.groq.com`).
2. From this folder, run:
   ```bash
   npx wrangler login
   npx wrangler secret put GROQ_API_KEY
   npx wrangler deploy
   ```
3. Copy your deployed URL (e.g. `https://velograb-ai-subtitles.<your-subdomain>.workers.dev`) and paste it into **VeloGrab → Settings → AI Subtitle Generator**.

> If you skip `GROQ_API_KEY`, the Worker automatically falls back to Cloudflare's built-in `@cf/openai/whisper` AI binding (10,000 free neurons/day).
