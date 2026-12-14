/**
 * VeloGrab Free AI Subtitle Worker (Cloudflare Workers)
 *
 * Accepts a multipart/form-data POST with:
 *   - file: audio/video file (<= 24 MB)
 *   - language (optional): ISO-639-1 code (e.g. "en", "si", "ta")
 *
 * Uses Groq Whisper (`whisper-large-v3-turbo`) when GROQ_API_KEY secret is set,
 * or falls back automatically to Cloudflare Workers AI (`@cf/openai/whisper-large-v3-turbo`).
 */

function formatSrtTime(rawSeconds) {
  const safe = Number.isFinite(rawSeconds) && rawSeconds > 0 ? rawSeconds : 0;
  const totalMs = Math.round(safe * 1000);
  const h = String(Math.floor(totalMs / 3600000)).padStart(2, '0');
  const m = String(Math.floor((totalMs % 3600000) / 60000)).padStart(2, '0');
  const s = String(Math.floor((totalMs % 60000) / 1000)).padStart(2, '0');
  const ms = String(totalMs % 1000).padStart(3, '0');
  return `${h}:${m}:${s},${ms}`;
}

function segmentsToSrt(segments) {
  let out = '';
  let idx = 1;
  for (const seg of segments || []) {
    const text = (seg?.text || '').trim();
    if (!text) continue;
    const start = Number(seg.start ?? 0);
    const end = Number(seg.end ?? start + 2);
    out += `${idx}\n${formatSrtTime(start)} --> ${formatSrtTime(end > start ? end : start + 1.5)}\n${text}\n\n`;
    idx++;
  }
  return out.trim();
}

export default {
  async fetch(request, env) {
    const corsHeaders = {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, Authorization',
    };

    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders });
    }

    if (request.method !== 'POST') {
      return Response.json(
        { ok: true, service: 'VeloGrab AI Subtitle Worker', usage: 'POST multipart/form-data with field "file"' },
        { status: 200, headers: corsHeaders }
      );
    }

    try {
      const form = await request.formData();
      const file = form.get('file');
      const language = (form.get('language') || '').toString().trim();

      if (!file || typeof file === 'string') {
        return Response.json({ error: 'Missing audio "file" field' }, { status: 400, headers: corsHeaders });
      }
      if (file.size > 24 * 1024 * 1024) {
        return Response.json({ error: 'File exceeds 24 MB limit' }, { status: 413, headers: corsHeaders });
      }

      // Path A: Ultra-fast Groq Whisper (Recommended — free tier at console.groq.com)
      if (env.GROQ_API_KEY) {
        const groqForm = new FormData();
        groqForm.append('file', file, file.name || 'audio.mp3');
        groqForm.append('model', 'whisper-large-v3-turbo');
        groqForm.append('response_format', 'verbose_json');
        groqForm.append('temperature', '0');
        if (language && language !== 'auto') {
          groqForm.append('language', language);
        }

        const groqRes = await fetch('https://api.groq.com/openai/v1/audio/transcriptions', {
          method: 'POST',
          headers: { Authorization: `Bearer ${env.GROQ_API_KEY}` },
          body: groqForm,
        });

        const text = await groqRes.text();
        if (!groqRes.ok) {
          return Response.json(
            { error: `Groq API HTTP ${groqRes.status}: ${text}` },
            { status: groqRes.status, headers: corsHeaders }
          );
        }

        const data = JSON.parse(text);
        const srt = segmentsToSrt(data.segments) || (data.text ? `1\n00:00:00,000 --> 00:00:10,000\n${data.text.trim()}\n` : '');
        return new Response(srt, {
          status: 200,
          headers: { ...corsHeaders, 'Content-Type': 'text/plain; charset=utf-8' },
        });
      }

      // Path B: Built-in Cloudflare Workers AI Whisper fallback (10,000 free neurons/day)
      if (env.AI) {
        const bytes = new Uint8Array(await file.arrayBuffer());
        const aiRes = await env.AI.run('@cf/openai/whisper', { audio: [...bytes] });
        const srt =
          segmentsToSrt(aiRes?.vtt ? [] : aiRes?.segments) ||
          (aiRes?.vtt ? aiRes.vtt.replace(/^WEBVTT\s*/i, '').trim() : '') ||
          (aiRes?.text ? `1\n00:00:00,000 --> 00:00:10,000\n${aiRes.text.trim()}\n` : '');
        return new Response(srt, {
          status: 200,
          headers: { ...corsHeaders, 'Content-Type': 'text/plain; charset=utf-8' },
        });
      }

      return Response.json(
        { error: 'Neither GROQ_API_KEY secret nor Cloudflare [ai] binding is configured.' },
        { status: 500, headers: corsHeaders }
      );
    } catch (err) {
      return Response.json(
        { error: err?.message || String(err) },
        { status: 500, headers: corsHeaders }
      );
    }
  },
};
