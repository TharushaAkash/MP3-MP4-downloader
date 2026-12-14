/**
 * VeloGrab Free AI Subtitle Worker (Cloudflare Workers)
 *
 * Pipeline:
 *  1. Transcribes audio in its TRUE spoken language using Groq `whisper-large-v3`
 *     with word-level timestamps (`timestamp_granularities[]=word` + `segment`).
 *  2. Builds tightly synced, readable subtitle cues snapped directly to spoken words
 *     (eliminating silence drift and hallucinated empty segments).
 *  3. If the user picked a target output language (e.g. English for a Spanish video,
 *     or Sinhala/Tamil for an English video), translates all cues cleanly using
 *     Groq `llama-3.3-70b-versatile` while preserving 100% exact timestamps & valid UTF-8 Unicode!
 *  4. Returns UTF-8 with BOM (\uFEFF) so Sinhala/Tamil fonts render cleanly in VLC,
 *     Windows Media Player, MX Player, and Notepad.
 */

const LANG_NAMES = {
  en: 'English',
  si: 'Sinhala (proper Sinhala Unicode script — සිංහල, never Romanized Singlish)',
  ta: 'Tamil (proper Tamil Unicode script — தமிழ்)',
  hi: 'Hindi (Devanagari Unicode script)',
  es: 'Spanish',
  fr: 'French',
  de: 'German',
  ja: 'Japanese',
  ko: 'Korean',
  ar: 'Arabic',
};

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

/**
 * Builds crisp, word-aligned subtitle cues from Whisper verbose_json output.
 */
function buildTimedCues(whisperData) {
  const words = Array.isArray(whisperData?.words) ? whisperData.words : [];
  const segments = Array.isArray(whisperData?.segments) ? whisperData.segments : [];

  if (words.length > 0) {
    const cues = [];
    let currentWords = [];
    let cueStart = null;
    let cueEnd = 0;

    const flush = () => {
      if (currentWords.length === 0 || cueStart === null) return;
      const text = currentWords.join(' ').replace(/\s+([,.!?;:])/g, '$1').trim();
      if (text) {
        const end = cueEnd > cueStart ? cueEnd : cueStart + 1.2;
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
      const wEnd = Number(w.end ?? wStart + 0.25);

      if (cueStart !== null) {
        const gap = wStart - cueEnd;
        const projectedLen = currentWords.join(' ').length + 1 + token.length;
        const projectedDur = wEnd - cueStart;
        const prevEndedSentence = /[.!?。？！]$/.test(currentWords[currentWords.length - 1] || '');

        if (gap >= 0.72 || projectedLen > 46 || projectedDur > 4.2 || (prevEndedSentence && projectedDur >= 1.4)) {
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

  // Fallback to segments (filtering out silence hallucinations)
  const fallback = [];
  for (const seg of segments) {
    const text = (seg?.text || '').toString().trim();
    if (!text) continue;
    const noSpeech = Number(seg?.no_speech_prob ?? 0);
    if (noSpeech > 0.78) continue;
    const start = Number(seg.start ?? 0);
    const end = Number(seg.end ?? start + 2.0);
    fallback.push({ start, end: end > start ? end : start + 1.5, text });
  }
  return fallback;
}

function cuesToSrt(cues) {
  let out = '';
  for (let i = 0; i < cues.length; i++) {
    const c = cues[i];
    const text = (c.text || '').trim();
    if (!text) continue;
    // Prevent overlap with next cue
    const nextStart = i + 1 < cues.length ? cues[i + 1].start : null;
    const safeEnd = nextStart !== null && c.end > nextStart - 0.04 ? Math.max(c.start + 0.3, nextStart - 0.04) : c.end;
    out += `${i + 1}\n${formatSrtTime(c.start)} --> ${formatSrtTime(safeEnd)}\n${text}\n\n`;
  }
  return out.trim();
}

/**
 * Translates (or cleans up Sinhala/Tamil script) subtitle cues in batches using Groq Llama 3.3 70B
 * while keeping exact 1:1 cue indices and millisecond timestamps intact.
 */
async function translateCuesWithGroq(cues, targetLang, detectedLang, apiKey) {
  if (!cues.length || !apiKey) return cues;
  const targetName = LANG_NAMES[targetLang] || targetLang;
  const isCleanupOnly = targetLang === detectedLang;
  const batchSize = 35;
  const translated = cues.map((c) => ({ ...c }));

  for (let offset = 0; offset < cues.length; offset += batchSize) {
    const slice = cues.slice(offset, offset + batchSize);
    const payload = {};
    for (let i = 0; i < slice.length; i++) {
      payload[String(i)] = slice[i].text;
    }

    const systemPrompt = isCleanupOnly
      ? `You are a professional subtitle editor. Fix broken Unicode characters, spelling, and punctuation in these ${targetName} subtitle lines while keeping the exact meaning and concise subtitle length. Return ONLY a JSON object with the exact same numeric string keys ("0", "1", ...).`
      : `You are a professional movie subtitle translator. Translate every subtitle line naturally and accurately into ${targetName}. Keep each line concise for on-screen subtitles. NEVER merge or skip keys. Return ONLY a JSON object mapping the exact same numeric string keys ("0", "1", ...) to translated strings.`;

    try {
      const res = await fetch('https://api.groq.com/openai/v1/chat/completions', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${apiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          model: 'llama-3.3-70b-versatile',
          temperature: 0.15,
          response_format: { type: 'json_object' },
          messages: [
            { role: 'system', content: systemPrompt },
            { role: 'user', content: JSON.stringify(payload) },
          ],
        }),
      });

      if (!res.ok) continue;
      const json = await res.json();
      const rawContent = json?.choices?.[0]?.message?.content;
      if (!rawContent) continue;
      const mapped = JSON.parse(rawContent);
      for (let i = 0; i < slice.length; i++) {
        const val = mapped[String(i)];
        if (typeof val === 'string' && val.trim()) {
          translated[offset + i].text = val.trim();
        }
      }
    } catch (_) {
      // Keep original cues for this batch if translation hiccups
    }
  }

  return translated;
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
        {
          ok: true,
          service: 'VeloGrab AI Subtitle Worker v2 (Word-Timed + Auto-Translate)',
          usage: 'POST multipart/form-data with field "file" and optional "target_language" (en/si/ta/auto)',
        },
        { status: 200, headers: corsHeaders }
      );
    }

    try {
      const form = await request.formData();
      const file = form.get('file');
      const targetLang = normalizeLangCode(form.get('target_language') || form.get('language') || 'auto');

      if (!file || typeof file === 'string') {
        return Response.json({ error: 'Missing audio "file" field' }, { status: 400, headers: corsHeaders });
      }
      if (file.size > 24 * 1024 * 1024) {
        return Response.json({ error: 'File exceeds 24 MB limit' }, { status: 413, headers: corsHeaders });
      }

      // Path A: Groq Whisper Large v3 (word-timed) + Groq Llama 3.3 70B Translation
      if (env.GROQ_API_KEY) {
        const groqForm = new FormData();
        groqForm.append('file', file, file.name || 'audio.mp3');
        groqForm.append('model', 'whisper-large-v3');
        groqForm.append('response_format', 'verbose_json');
        groqForm.append('timestamp_granularities[]', 'word');
        groqForm.append('timestamp_granularities[]', 'segment');
        groqForm.append('temperature', '0');
        // Never force targetLang as Whisper input language — auto-detect the actual spoken audio!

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
        const detectedLang = normalizeLangCode(data?.language || '');
        let cues = buildTimedCues(data);

        if (cues.length === 0 && data?.text) {
          cues = [{ start: 0, end: 10, text: data.text.trim() }];
        }

        // Translate whenever user picked a specific target language that differs from spoken language
        // (and also run Unicode cleanup for Sinhala/Tamil so broken Whisper diacritics are fixed!)
        if (targetLang !== 'auto' && (targetLang !== detectedLang || targetLang === 'si' || targetLang === 'ta')) {
          cues = await translateCuesWithGroq(cues, targetLang, detectedLang, env.GROQ_API_KEY);
        }

        const srt = cuesToSrt(cues);
        return new Response(`\uFEFF${srt}\n`, {
          status: 200,
          headers: { ...corsHeaders, 'Content-Type': 'text/plain; charset=utf-8' },
        });
      }

      // Path B: Built-in Cloudflare Workers AI Whisper fallback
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
