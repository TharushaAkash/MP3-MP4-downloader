/**
 * VeloGrab Free AI Subtitle Worker v4 (Cloudflare Workers)
 *
 * Breakthrough accuracy pipeline:
 *  1. Target = English (`en`) & non-English audio:
 *     Uses Groq Whisper Large v3's NATIVE `/audio/translations` endpoint so Chinese,
 *     Sinhala, Tamil, Spanish, and Japanese audio is translated directly from raw audio
 *     into fluent, tightly timed English without intermediate errors!
 *  2. Sinhala audio -> Sinhala subtitles (`si` -> `si`):
 *     Whisper's raw Sinhala spelling has high character corruption, whereas Whisper's
 *     native Sinhala-audio-to-English decoder is far more accurate. So we run:
 *       Sinhala Audio -> Whisper `/audio/translations` (accurate meaning + timing)
 *       -> `openai/gpt-oss-120b` -> clean, natural Sinhala Unicode (`සිංහල`) with zero broken letters!
 *  3. Any other pair (e.g. English/Spanish -> Sinhala/Tamil/Hindi or Original):
 *     Whisper Large v3 `/audio/transcriptions` (smart word/segment timing)
 *     + `openai/gpt-oss-120b` / `qwen/qwen3.8-27b` translation.
 *  4. Always returns UTF-8 WITH BOM (\uFEFF) so Sinhala & Tamil render cleanly in all players.
 */

const LANG_NAMES = {
  en: 'natural English',
  si: 'natural, grammatically correct Sinhala in proper Sinhala Unicode script (සිංහල, never Romanized Singlish, no broken vowel signs)',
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

const SEGMENT_PREFERRED_LANGS = new Set(['zh', 'ja', 'ko', 'si', 'ta', 'hi', 'th', 'ar']);

const TRANSLATION_MODELS = [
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

function hasHealthyWordTimestamps(words) {
  if (!Array.isArray(words) || words.length < 2) return false;
  let valid = 0;
  for (const w of words) {
    const s = Number(w?.start ?? -1);
    const e = Number(w?.end ?? -1);
    if (Number.isFinite(s) && Number.isFinite(e) && e > s) valid++;
  }
  return valid / words.length >= 0.7;
}

function buildTimedCues(whisperData, detectedLang) {
  const words = Array.isArray(whisperData?.words) ? whisperData.words : [];
  const segments = Array.isArray(whisperData?.segments) ? whisperData.segments : [];

  if (!SEGMENT_PREFERRED_LANGS.has(detectedLang) && hasHealthyWordTimestamps(words)) {
    const cues = [];
    let currentWords = [];
    let cueStart = null;
    let cueEnd = 0;

    const flush = () => {
      if (currentWords.length === 0 || cueStart === null) return;
      const text = currentWords.join(' ').replace(/\s+([,.!?;:])/g, '$1').trim();
      if (text) {
        const end = cueEnd > cueStart ? cueEnd : cueStart + 1.0;
        cues.push({ start: cueStart, end, text });
      }
      currentWords = [];
      cueStart = null;
      cueEnd = 0;
    };

    for (const w of words) {
      const token = (w?.word || '').toString().trim();
      if (!token) continue;
      const wStart = Number(w.start ?? 0);
      const wEnd = Number(w.end ?? wStart + 0.2);

      if (cueStart !== null) {
        const gap = wStart - cueEnd;
        const projectedLen = currentWords.join(' ').length + 1 + token.length;
        const projectedDur = wEnd - cueStart;
        const prevEndedSentence = /[.!?]$/.test(currentWords[currentWords.length - 1] || '');

        if (gap >= 0.65 || projectedLen > 44 || projectedDur > 4.0 || (prevEndedSentence && projectedDur >= 1.2)) {
          flush();
        }
      }

      if (cueStart === null) cueStart = wStart;
      currentWords.push(token);
      cueEnd = Math.max(cueEnd, wEnd);
    }
    flush();
    if (cues.length > 0) return cues;
  }

  const segCues = [];
  for (const seg of segments) {
    const text = (seg?.text || '').toString().trim();
    if (!text) continue;
    const noSpeech = Number(seg?.no_speech_prob ?? 0);
    if (noSpeech > 0.92) continue;
    const start = Number(seg.start ?? 0);
    const end = Number(seg.end ?? start + 2.0);
    segCues.push({ start, end: end > start ? end : start + 1.2, text });
  }
  return segCues;
}

function cuesToSrt(cues) {
  let out = '';
  let idx = 1;
  for (let i = 0; i < cues.length; i++) {
    const c = cues[i];
    const text = (c.text || '').trim();
    if (!text) continue;
    const nextStart = i + 1 < cues.length ? cues[i + 1].start : null;
    const safeEnd =
      nextStart !== null && c.end > nextStart - 0.03
        ? Math.max(c.start + 0.25, nextStart - 0.03)
        : c.end;
    out += `${idx}\n${formatSrtTime(c.start)} --> ${formatSrtTime(safeEnd)}\n${text}\n\n`;
    idx++;
  }
  return out.trim();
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

async function translateBatch(slice, systemPrompt, apiKey) {
  const payload = {};
  for (let i = 0; i < slice.length; i++) {
    payload[String(i)] = slice[i].text;
  }
  const userMessage = `Translate this JSON subtitle map and return ONLY valid JSON with the exact same numeric string keys:\n${JSON.stringify(payload)}`;

  let lastErr = '';
  for (const model of TRANSLATION_MODELS) {
    try {
      const res = await fetch('https://api.groq.com/openai/v1/chat/completions', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${apiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          model,
          temperature: 0.15,
          response_format: { type: 'json_object' },
          messages: [
            { role: 'system', content: systemPrompt },
            { role: 'user', content: userMessage },
          ],
        }),
      });

      if (!res.ok) {
        lastErr = `${model}:${res.status}`;
        continue;
      }
      const json = await res.json();
      const rawContent = json?.choices?.[0]?.message?.content;
      const mapped = extractJsonObject(rawContent);
      if (mapped && typeof mapped === 'object') {
        return { ok: true, model, mapped };
      }
      lastErr = `${model}:bad_json`;
    } catch (e) {
      lastErr = `${model}:${e?.message || 'err'}`;
    }
  }
  return { ok: false, model: lastErr, mapped: null };
}

async function translateCuesWithGroq(cues, targetLang, apiKey) {
  if (!cues.length || !apiKey) return { cues, translated: false, model: 'none' };
  const targetName = LANG_NAMES[targetLang] || targetLang;
  const batchSize = 40;
  const translated = cues.map((c) => ({ ...c }));
  let anyTranslated = false;
  let usedModel = 'none';

  const systemPrompt = `You are an expert native movie subtitle translator. Translate every subtitle line naturally, accurately, and concisely into ${targetName}. Preserve meaning and conversational tone. NEVER skip or merge keys. Return ONLY a JSON object mapping the exact same numeric string keys ("0", "1", ...) to translated strings.`;

  for (let offset = 0; offset < cues.length; offset += batchSize) {
    const slice = cues.slice(offset, offset + batchSize);
    const result = await translateBatch(slice, systemPrompt, apiKey);
    usedModel = result.model;
    if (result.ok && result.mapped) {
      for (let i = 0; i < slice.length; i++) {
        const val = result.mapped[String(i)];
        if (typeof val === 'string' && val.trim()) {
          translated[offset + i].text = val.trim();
          anyTranslated = true;
        }
      }
    }
  }

  return { cues: translated, translated: anyTranslated, model: usedModel };
}

async function callGroqWhisper(endpoint, file, apiKey, { withWords = true, languageHint = 'auto' } = {}) {
  const groqForm = new FormData();
  groqForm.append('file', file, file.name || 'audio.mp3');
  groqForm.append('model', 'whisper-large-v3');
  groqForm.append('response_format', 'verbose_json');
  groqForm.append('temperature', '0');
  if (withWords) {
    groqForm.append('timestamp_granularities[]', 'word');
    groqForm.append('timestamp_granularities[]', 'segment');
  }
  if (languageHint && languageHint !== 'auto') {
    groqForm.append('language', languageHint);
  }

  const res = await fetch(endpoint, {
    method: 'POST',
    headers: { Authorization: `Bearer ${apiKey}` },
    body: groqForm,
  });
  const text = await res.text();
  if (!res.ok) {
    throw new Error(`Groq Whisper HTTP ${res.status}: ${text}`);
  }
  return JSON.parse(text);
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
          service: 'VeloGrab AI Subtitle Worker v4 (Native Audio-to-EN + Clean Sinhala/Tamil Pivot)',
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

      if (env.GROQ_API_KEY) {
        let cues = [];
        let detectedLang = sourceLang;
        let mode = 'transcribe';
        let trStatus = 'skipped';
        let trModel = 'none';

        // PATH 1: Native Audio -> English Translation (best for Chinese/Sinhala/Tamil/Spanish audio -> English!)
        if (targetLang === 'en' && sourceLang !== 'en') {
          mode = 'native_en_translate';
          const data = await callGroqWhisper(
            'https://api.groq.com/openai/v1/audio/translations',
            file,
            env.GROQ_API_KEY,
            { withWords: false }
          );
          detectedLang = normalizeLangCode(data?.language || sourceLang || 'auto');
          cues = buildTimedCues(data, 'zh'); // use segment timing from /translations
          if (cues.length === 0 && data?.text) {
            cues = [{ start: 0, end: 10, text: data.text.trim() }];
          }
          trStatus = 'native';
          trModel = 'whisper-large-v3';
        }
        // PATH 2: Sinhala Audio -> Clean Sinhala Unicode (Pivot via Whisper Audio-to-EN -> GPT-OSS-120B Sinhala!)
        // Eliminates Whisper's broken Sinhala characters & missing vowel signs (`පිල්ලම්`)!
        else if (sourceLang === 'si' && (targetLang === 'si' || targetLang === 'auto')) {
          mode = 'si_pivot_clean';
          const enData = await callGroqWhisper(
            'https://api.groq.com/openai/v1/audio/translations',
            file,
            env.GROQ_API_KEY,
            { withWords: false }
          );
          detectedLang = 'si';
          cues = buildTimedCues(enData, 'si');
          if (cues.length === 0 && enData?.text) {
            cues = [{ start: 0, end: 10, text: enData.text.trim() }];
          }
          const tr = await translateCuesWithGroq(cues, 'si', env.GROQ_API_KEY);
          cues = tr.cues;
          trStatus = tr.translated ? 'ok' : 'failed';
          trModel = tr.model;
        }
        // PATH 3: Standard Transcribe (+ Auto-Translate when target differs, or Sinhala auto-detected pivot!)
        else {
          const data = await callGroqWhisper(
            'https://api.groq.com/openai/v1/audio/transcriptions',
            file,
            env.GROQ_API_KEY,
            { withWords: true, languageHint: sourceLang }
          );
          detectedLang = normalizeLangCode(data?.language || sourceLang || 'auto');

          // If Whisper auto-detected Sinhala and user wants Sinhala/Original, pivot via Audio-to-EN for clean Sinhala Unicode!
          if (detectedLang === 'si' && (targetLang === 'si' || targetLang === 'auto')) {
            mode = 'si_auto_pivot';
            const enData = await callGroqWhisper(
              'https://api.groq.com/openai/v1/audio/translations',
              file,
              env.GROQ_API_KEY,
              { withWords: false }
            );
            cues = buildTimedCues(enData, 'si');
            if (cues.length === 0 && enData?.text) {
              cues = [{ start: 0, end: 10, text: enData.text.trim() }];
            }
            const tr = await translateCuesWithGroq(cues, 'si', env.GROQ_API_KEY);
            cues = tr.cues;
            trStatus = tr.translated ? 'ok' : 'failed';
            trModel = tr.model;
          } else {
            cues = buildTimedCues(data, detectedLang);
            if (cues.length === 0 && data?.text) {
              cues = [{ start: 0, end: 10, text: data.text.trim() }];
            }
            if (targetLang !== 'auto' && targetLang !== detectedLang) {
              mode = 'transcribe_and_translate';
              const tr = await translateCuesWithGroq(cues, targetLang, env.GROQ_API_KEY);
              cues = tr.cues;
              trStatus = tr.translated ? 'ok' : 'failed';
              trModel = tr.model;
            }
          }
        }

        const srt = cuesToSrt(cues);
        return new Response(`\uFEFF${srt}\n`, {
          status: 200,
          headers: {
            ...corsHeaders,
            'Content-Type': 'text/plain; charset=utf-8',
            'X-VeloGrab-Sub-Meta': `detected=${detectedLang};target=${targetLang};mode=${mode};tr=${trStatus};model=${trModel};cues=${cues.length}`,
          },
        });
      }

      if (env.AI) {
        const bytes = new Uint8Array(await file.arrayBuffer());
        const aiRes = await env.AI.run('@cf/openai/whisper', { audio: [...bytes] });
        const srt =
          (aiRes?.vtt ? aiRes.vtt.replace(/^WEBVTT\s*/i, '').trim() : '') ||
          (aiRes?.text ? `1\n00:00:00,000 --> 00:00:10,000\n${aiRes.text.trim()}\n` : '');
        return new Response(`\uFEFF${srt}\n`, {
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
