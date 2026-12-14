/**
 * VeloGrab Free AI Subtitle Worker v5 (Cloudflare Workers)
 *
 * Primary Engine: Google Gemini Flash (`gemini-flash-latest` / `gemini-flash-lite-latest`)
 *   - Listens DIRECTLY to raw audio (MP3 / M4A / WAV / OGG / MP4) natively!
 *   - Accurately understands spoken Sri Lankan Sinhala, Tamil, Chinese, English, Spanish, etc.
 *   - Produces accurate timestamps + clean Unicode Sinhala (`සිංහල`) / Tamil (`தமிழ்`)
 *     AND accurately translates between ANY pair of languages (e.g. Sinhala -> English,
 *     Chinese -> English, English -> Sinhala) in a single neural pass!
 *
 * Fallback Engine: Groq Whisper Large v3 + `openai/gpt-oss-120b` (if Gemini is unavailable
 *   or if the audio file exceeds inline base64 size).
 *
 * Always returns UTF-8 WITH BOM (\uFEFF) so Sinhala & Tamil render cleanly in VLC,
 * Windows Media Player, MX Player, and Notepad.
 */

const LANG_NAMES = {
  en: 'natural English',
  si: 'natural, grammatically correct Sinhala in proper Sinhala Unicode script (සිංහල — never Romanized Singlish, no broken vowel signs)',
  ta: 'natural, grammatically correct Tamil in proper Tamil Unicode script (தமிழ்)',
  hi: 'natural Hindi in Devanagari Unicode script',
  es: 'natural Spanish',
  fr: 'natural French',
  de: 'natural German',
  ja: 'natural Japanese',
  ko: 'natural Korean',
  ar: 'natural Arabic',
  zh: 'natural Simplified Chinese',
};

const GEMINI_MODELS = ['gemini-flash-latest', 'gemini-flash-lite-latest'];

const GROQ_TRANSLATION_MODELS = [
  'openai/gpt-oss-120b',
  'qwen/qwen3.8-27b',
  'openai/gpt-oss-20b',
];

function normalizeLangCode(raw) {
  const s = (raw || '').toString().trim().toLowerCase();
  if (!s || s === 'auto' || s === 'original') return 'auto';
  const map = {
    english: 'en',
    sinhala: 'si',
    sinhalese: 'si',
    tamil: 'ta',
    hindi: 'hi',
    spanish: 'es',
    french: 'fr',
    german: 'de',
    japanese: 'ja',
    korean: 'ko',
    arabic: 'ar',
    chinese: 'zh',
    mandarin: 'zh',
    cantonese: 'zh',
  };
  return map[s] || s.split(/[-_]/)[0];
}

function formatSrtTime(rawSeconds) {
  const safe = Number.isFinite(rawSeconds) && rawSeconds > 0 ? rawSeconds : 0;
  const totalMs = Math.round(safe * 1000);
  const h = String(Math.floor(totalMs / 3600000)).padStart(2, '0');
  const m = String(Math.floor((totalMs % 3600000) / 60000)).padStart(2, '0');
  const s = String(Math.floor((totalMs % 60000) / 1000)).padStart(2, '0');
  const ms = String(totalMs % 1000).padStart(3, '0');
  return `${h}:${m}:${s},${ms}`;
}

function parseFlexTimestamp(val) {
  if (typeof val === 'number' && Number.isFinite(val)) return Math.max(0, val);
  if (typeof val !== 'string') return 0;
  const s = val.trim().replace(',', '.');
  if (/^\d+(\.\d+)?$/.test(s)) return Math.max(0, Number(s));
  const parts = s.split(':').map(Number);
  if (parts.some((n) => !Number.isFinite(n))) return 0;
  if (parts.length === 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
  if (parts.length === 2) return parts[0] * 60 + parts[1];
  return 0;
}

function cuesToSrt(cues) {
  const sorted = cues
    .filter((c) => c && typeof c.text === 'string' && c.text.trim())
    .map((c) => ({
      start: parseFlexTimestamp(c.start),
      end: parseFlexTimestamp(c.end),
      text: c.text.trim(),
    }))
    .sort((a, b) => a.start - b.start);

  let out = '';
  let idx = 1;
  for (let i = 0; i < sorted.length; i++) {
    const c = sorted[i];
    const baseEnd = c.end > c.start ? c.end : c.start + 2.0;
    const nextStart = i + 1 < sorted.length ? sorted[i + 1].start : null;
    const safeEnd =
      nextStart !== null && baseEnd > nextStart - 0.03
        ? Math.max(c.start + 0.3, nextStart - 0.03)
        : baseEnd;
    out += `${idx}\n${formatSrtTime(c.start)} --> ${formatSrtTime(safeEnd)}\n${c.text}\n\n`;
    idx++;
  }
  return out.trim();
}

function bytesToBase64(bytes) {
  const chunkSize = 0x8000;
  let binary = '';
  for (let i = 0; i < bytes.length; i += chunkSize) {
    const sub = bytes.subarray(i, Math.min(i + chunkSize, bytes.length));
    binary += String.fromCharCode.apply(null, sub);
  }
  return btoa(binary);
}

function detectMimeType(file) {
  const t = (file.type || '').toLowerCase();
  if (t.startsWith('audio/') || t.startsWith('video/')) return t;
  const name = (file.name || '').toLowerCase();
  if (name.endsWith('.mp3')) return 'audio/mpeg';
  if (name.endsWith('.m4a')) return 'audio/mp4';
  if (name.endsWith('.wav')) return 'audio/wav';
  if (name.endsWith('.ogg')) return 'audio/ogg';
  if (name.endsWith('.webm')) return 'audio/webm';
  if (name.endsWith('.mp4')) return 'video/mp4';
  return 'audio/mpeg';
}

function extractJsonObject(raw) {
  if (!raw || typeof raw !== 'string') return null;
  const cleaned = raw
    .replace(/<think>[\s\S]*?<\/think>/gi, '')
    .replace(/^```(?:json)?\s*/i, '')
    .replace(/\s*```$/i, '')
    .trim();
  try {
    return JSON.parse(cleaned);
  } catch (_) {
    const first = cleaned.indexOf('{');
    const last = cleaned.lastIndexOf('}');
    if (first !== -1 && last > first) {
      try {
        return JSON.parse(cleaned.slice(first, last + 1));
      } catch (_) {}
    }
  }
  return null;
}

/**
 * Primary Engine: Google Gemini Flash native multimodal audio transcription & translation.
 * Excels at spoken Sri Lankan Sinhala, Tamil, Chinese, English, Spanish, and mixed speech!
 */
async function generateWithGeminiAudio(file, sourceLang, targetLang, apiKey) {
  const bytes = new Uint8Array(await file.arrayBuffer());
  const base64Audio = bytesToBase64(bytes);
  const mimeType = detectMimeType(file);

  const sourceHint =
    sourceLang !== 'auto'
      ? `The spoken audio is likely in ${LANG_NAMES[sourceLang] || sourceLang}.`
      : 'Auto-detect the exact spoken language(s) in the audio.';

  const targetInstruction =
    targetLang === 'auto'
      ? 'Write every subtitle cue in the EXACT same spoken language as the audio (using proper native Unicode script — e.g. proper Sinhala Unicode සිංහල for Sinhala speech, proper Tamil தமிழ் for Tamil, proper English for English).'
      : `Accurately listen to the spoken audio and TRANSLATE every spoken sentence into ${LANG_NAMES[targetLang] || targetLang}.`;

  const prompt = [
    'You are an expert professional subtitle creator and native translator (especially fluent in Sri Lankan Sinhala, Tamil, Chinese, and English).',
    sourceHint,
    targetInstruction,
    'Rules:',
    '1. Transcribe/translate EVERY spoken sentence from start to finish — do NOT skip parts of the audio.',
    '2. Keep timestamps tightly synchronized with the exact moments each phrase is spoken (in seconds as numbers, e.g. 1.25, 4.80).',
    '3. Keep each subtitle cue concise (1-2 short lines, roughly 1.5 to 5 seconds per cue) so it reads smoothly on video.',
    '4. Ignore pure background music/silence when nobody is speaking.',
    '5. Return ONLY valid JSON with this exact schema:',
    '{"detected_language":"<2-letter ISO code e.g. si, en, zh, ta>","cues":[{"start":0.0,"end":2.5,"text":"subtitle line"}]}',
  ].join('\n');

  let lastErr = '';
  for (const model of GEMINI_MODELS) {
    try {
      const res = await fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${encodeURIComponent(apiKey)}`,
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            contents: [
              {
                role: 'user',
                parts: [
                  { text: prompt },
                  { inline_data: { mime_type: mimeType, data: base64Audio } },
                ],
              },
            ],
            generationConfig: {
              temperature: 0.1,
              responseMimeType: 'application/json',
            },
          }),
        }
      );

      if (!res.ok) {
        lastErr = `${model}:${res.status}`;
        continue;
      }

      const data = await res.json();
      const rawText = data?.candidates?.[0]?.content?.parts?.[0]?.text || '';
      const parsed = extractJsonObject(rawText);
      const cues = Array.isArray(parsed?.cues) ? parsed.cues : [];
      if (cues.length > 0) {
        return {
          ok: true,
          model,
          detectedLang: normalizeLangCode(parsed?.detected_language || sourceLang || 'auto'),
          cues,
        };
      }
      lastErr = `${model}:empty_cues`;
    } catch (e) {
      lastErr = `${model}:${e?.message || 'err'}`;
    }
  }
  return { ok: false, error: lastErr };
}

/**
 * Fallback Engine: Groq Whisper Large v3 + GPT-OSS-120B
 */
async function generateWithGroqFallback(file, sourceLang, targetLang, apiKey) {
  const endpoint =
    targetLang === 'en' && sourceLang !== 'en'
      ? 'https://api.groq.com/openai/v1/audio/translations'
      : 'https://api.groq.com/openai/v1/audio/transcriptions';

  const groqForm = new FormData();
  groqForm.append('file', file, file.name || 'audio.mp3');
  groqForm.append('model', 'whisper-large-v3');
  groqForm.append('response_format', 'verbose_json');
  groqForm.append('temperature', '0');

  const res = await fetch(endpoint, {
    method: 'POST',
    headers: { Authorization: `Bearer ${apiKey}` },
    body: groqForm,
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`Groq Whisper HTTP ${res.status}: ${text}`);
  const data = JSON.parse(text);
  const detectedLang = normalizeLangCode(data?.language || sourceLang || 'auto');
  let cues = (Array.isArray(data?.segments) ? data.segments : [])
    .filter((s) => (s?.text || '').trim() && Number(s?.no_speech_prob ?? 0) <= 0.92)
    .map((s) => ({ start: Number(s.start ?? 0), end: Number(s.end ?? 0), text: s.text.trim() }));

  if (cues.length === 0 && data?.text) {
    cues = [{ start: 0, end: 10, text: data.text.trim() }];
  }

  if (endpoint.endsWith('/transcriptions') && targetLang !== 'auto' && targetLang !== detectedLang) {
    const targetName = LANG_NAMES[targetLang] || targetLang;
    const payload = {};
    cues.forEach((c, i) => (payload[String(i)] = c.text));
    for (const model of GROQ_TRANSLATION_MODELS) {
      try {
        const trRes = await fetch('https://api.groq.com/openai/v1/chat/completions', {
          method: 'POST',
          headers: { Authorization: `Bearer ${apiKey}`, 'Content-Type': 'application/json' },
          body: JSON.stringify({
            model,
            temperature: 0.15,
            response_format: { type: 'json_object' },
            messages: [
              {
                role: 'system',
                content: `Translate every subtitle line naturally into ${targetName}. Return ONLY JSON with exact same numeric keys.`,
              },
              { role: 'user', content: JSON.stringify(payload) },
            ],
          }),
        });
        if (!trRes.ok) continue;
        const trJson = await trRes.json();
        const mapped = extractJsonObject(trJson?.choices?.[0]?.message?.content);
        if (mapped) {
          cues.forEach((c, i) => {
            if (typeof mapped[String(i)] === 'string' && mapped[String(i)].trim()) {
              c.text = mapped[String(i)].trim();
            }
          });
          break;
        }
      } catch (_) {}
    }
  }

  return { detectedLang, cues, model: 'groq-whisper-large-v3' };
}

export default {
  async fetch(request, env) {
    const corsHeaders = {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, Authorization',
      'Access-Control-Expose-Headers': 'X-VeloGrab-Sub-Meta',
    };

    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: corsHeaders });
    }

    if (request.method !== 'POST') {
      return Response.json(
        {
          ok: true,
          service: 'VeloGrab AI Subtitle Worker v5 (Google Gemini Audio Native + Groq Fallback)',
          usage: 'POST multipart/form-data with "file", optional "source_language", optional "target_language"',
        },
        { status: 200, headers: corsHeaders }
      );
    }

    try {
      const form = await request.formData();
      const file = form.get('file');
      const sourceLang = normalizeLangCode(form.get('source_language') || 'auto');
      const targetLang = normalizeLangCode(form.get('target_language') || form.get('language') || 'auto');

      if (!file || typeof file === 'string') {
        return Response.json({ error: 'Missing audio "file" field' }, { status: 400, headers: corsHeaders });
      }
      if (file.size > 24 * 1024 * 1024) {
        return Response.json({ error: 'File exceeds 24 MB limit' }, { status: 413, headers: corsHeaders });
      }

      // 1. Primary: Google Gemini Flash native multimodal audio (best for Sinhala, Tamil, Chinese & translation!)
      if (env.GEMINI_API_KEY && file.size <= 14 * 1024 * 1024) {
        const gem = await generateWithGeminiAudio(file, sourceLang, targetLang, env.GEMINI_API_KEY);
        if (gem.ok) {
          const srt = cuesToSrt(gem.cues);
          return new Response(`\uFEFF${srt}\n`, {
            status: 200,
            headers: {
              ...corsHeaders,
              'Content-Type': 'text/plain; charset=utf-8',
              'X-VeloGrab-Sub-Meta': `engine=gemini;model=${gem.model};detected=${gem.detectedLang};target=${targetLang};cues=${gem.cues.length}`,
            },
          });
        }
      }

      // 2. Fallback: Groq Whisper Large v3
      if (env.GROQ_API_KEY) {
        const groq = await generateWithGroqFallback(file, sourceLang, targetLang, env.GROQ_API_KEY);
        const srt = cuesToSrt(groq.cues);
        return new Response(`\uFEFF${srt}\n`, {
          status: 200,
          headers: {
            ...corsHeaders,
            'Content-Type': 'text/plain; charset=utf-8',
            'X-VeloGrab-Sub-Meta': `engine=groq_fallback;model=${groq.model};detected=${groq.detectedLang};target=${targetLang};cues=${groq.cues.length}`,
          },
        });
      }

      return Response.json(
        { error: 'No AI subtitle engine configured on Worker.' },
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
