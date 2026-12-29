/**
 * VeloGrab AI Subtitle Pipeline Worker v6 (Cloudflare Workers)
 *
 * 4-Stage Subtitle Translation Pipeline:
 *   Stage 1: Audio Transcription — Transcribes original audio ONLY in its spoken language
 *            with accurate timestamps (Gemini Flash native audio primary, Groq Whisper Large v3
 *            word-level fallback). Also supports direct SRT input via `srt_text` or `/translate-srt`.
 *   Stage 2: Context-Aware Translation — Groups cues into token/character-budgeted chunks
 *            (safe for long movies & large SRT files), passes read-only `context_before` and
 *            `context_after` dialogue lines, and translates conversationally (never word-for-word).
 *   Stage 3: Translation Validation & Targeted Retry — Verifies 1:1 cue coverage, rejects
 *            missing, empty, duplicated, wrong-script (e.g. Singlish for Sinhala/Tamil), or
 *            untranslated copies, and retries ONLY failed entries with backoff & model fallback.
 *   Stage 4: Strict SRT Reconstruction — Rebuilds valid UTF-8 BOM `.srt` preserving exact
 *            original timestamps and 1..N sequence numbers without mutating timing.
 */

const LANG_NAMES = {
  en: 'natural, conversational English',
  si: 'natural, everyday SPOKEN Sri Lankan Sinhala (කටවහර) in proper Sinhala Unicode script (සිංහල — NEVER stiff textbook written Sinhala / ලිඛිත භාෂාව, NEVER Romanized Singlish)',
  ta: 'natural, conversational Tamil in proper Tamil Unicode script (தமிழ் — NEVER Romanized Tanglish)',
  hi: 'natural, conversational Hindi in proper Devanagari Unicode script',
  es: 'natural, conversational Spanish',
  fr: 'natural, conversational French',
  de: 'natural, conversational German',
  ja: 'natural, conversational Japanese',
  ko: 'natural, conversational Korean',
  ar: 'natural, conversational Arabic',
  zh: 'natural, conversational Simplified Chinese',
};

const SCRIPT_REGEX = {
  si: /[\u0D80-\u0DFF]/,
  ta: /[\u0B80-\u0BFF]/,
  hi: /[\u0900-\u097F]/,
  ar: /[\u0600-\u06FF]/,
  ja: /[\u3040-\u30FF\u4E00-\u9FFF]/,
  ko: /[\uAC00-\uD7AF]/,
  zh: /[\u4E00-\u9FFF]/,
};

// Detects ANY non-Sinhala script or Latin/Singlish/Vietnamese/Tamil/Korean/CJK/Arabic/etc.
// character inside Sinhala (`si`) dialogue text (ignoring digits, whitespace, punctuation, ♪, -, *).
const SINHALA_DISALLOWED_CHARS_REGEX =
  /[a-zA-Z\u00C0-\u024F\u1E00-\u1EFF\u0B80-\u0BFF\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F\u3040-\u30FF\u4E00-\u9FFF\u0400-\u04FF\u0600-\u06FF\u0E00-\u0E7F\u0900-\u097F]/;

// Detects foreign script leakage inside Tamil (`ta`) translations.
const TAMIL_FOREIGN_LEAK_REGEX =
  /[\u0D80-\u0DFF\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F\u3040-\u30FF\u4E00-\u9FFF\u0400-\u04FF\u0600-\u06FF\u0E00-\u0E7F\u0900-\u097F]/;

const GEMINI_MODELS = ['gemini-flash-lite-latest', 'gemini-flash-latest'];

const GEMINI_SAFETY_SETTINGS = [
  { category: 'HARM_CATEGORY_HARASSMENT', threshold: 'BLOCK_NONE' },
  { category: 'HARM_CATEGORY_HATE_SPEECH', threshold: 'BLOCK_NONE' },
  { category: 'HARM_CATEGORY_SEXUALLY_EXPLICIT', threshold: 'BLOCK_NONE' },
  { category: 'HARM_CATEGORY_DANGEROUS_CONTENT', threshold: 'BLOCK_NONE' },
];

const GROQ_TRANSLATION_MODELS = [
  'openai/gpt-oss-120b',
  'qwen/qwen3.8-27b',
  'openai/gpt-oss-20b',
];

const MAX_CUES_PER_CHUNK = 20;
const MAX_CHARS_PER_CHUNK = 1600;
const CONTEXT_WINDOW_SIZE = 3;
const RETRY_SUBCHUNK_SIZE = 6;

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

/**
 * Normalizes freshly transcribed cues ONCE after Stage 1, locking in immutable
 * 1..N sequence numbers and formatted SRT timestamps (`startStr`, `endStr`).
 */
function finalizeTranscribedCues(rawCues) {
  const sorted = rawCues
    .filter((c) => c && typeof c.text === 'string' && c.text.trim())
    .map((c) => ({
      start: parseFlexTimestamp(c.start),
      end: parseFlexTimestamp(c.end),
      text: sanitizeCueText(c.text),
    }))
    .filter((c) => c.text.length > 0)
    .sort((a, b) => a.start - b.start);

  const locked = [];
  for (let i = 0; i < sorted.length; i++) {
    const c = sorted[i];
    const baseEnd = c.end > c.start ? c.end : c.start + 2.0;
    const nextStart = i + 1 < sorted.length ? sorted[i + 1].start : null;
    const safeEnd =
      nextStart !== null && baseEnd > nextStart - 0.03
        ? Math.max(c.start + 0.3, nextStart - 0.03)
        : baseEnd;
    locked.push({
      index: i + 1,
      start: c.start,
      end: safeEnd,
      startStr: formatSrtTime(c.start),
      endStr: formatSrtTime(safeEnd),
      text: c.text,
    });
  }
  return locked;
}

/**
 * Parses an existing `.srt` file while preserving exact sequence numbers and
 * exact original timestamp strings without modifying timing.
 */
function parseSrt(srtText) {
  const cleaned = (srtText || '').replace(/^\uFEFF/, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n').trim();
  if (!cleaned) return [];
  const blocks = cleaned.split(/\n{2,}/);
  const cues = [];
  let fallbackIndex = 1;

  for (const block of blocks) {
    const lines = block.split('\n').map((l) => l.trimEnd());
    if (lines.length < 2) continue;

    let timeLineIdx = -1;
    for (let i = 0; i < Math.min(lines.length, 3); i++) {
      if (lines[i].includes('-->')) {
        timeLineIdx = i;
        break;
      }
    }
    if (timeLineIdx === -1) continue;

    const seqNum = timeLineIdx > 0 && /^\d+$/.test(lines[timeLineIdx - 1].trim())
      ? Number(lines[timeLineIdx - 1].trim())
      : fallbackIndex;

    const timeParts = lines[timeLineIdx].split('-->').map((s) => s.trim());
    if (timeParts.length < 2) continue;
    const startStr = timeParts[0];
    const endStr = timeParts[1].split(/\s+/)[0]; // strip optional positioning metadata
    const text = sanitizeCueText(lines.slice(timeLineIdx + 1).join('\n'));
    if (!text) continue;

    cues.push({
      index: seqNum,
      start: parseFlexTimestamp(startStr),
      end: parseFlexTimestamp(endStr),
      startStr,
      endStr,
      text,
    });
    fallbackIndex = seqNum + 1;
  }
  return cues;
}

function sanitizeCueText(text) {
  if (typeof text !== 'string') return '';
  return text
    .replace(/\r\n/g, '\n')
    .replace(/\r/g, '\n')
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l.length > 0)
    .join('\n')
    .trim();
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
 * Salvages complete cue objects if a very long audio transcription was truncated
 * before the final closing `]}` of the JSON response.
 */
function extractCuesFromPartialJson(raw) {
  if (!raw || typeof raw !== 'string') return { detectedLang: 'auto', cues: [] };
  const langMatch = raw.match(/"detected_language"\s*:\s*"([^"]+)"/i);
  const detectedLang = langMatch ? langMatch[1] : 'auto';
  const cues = [];
  const cueRx = /\{\s*"start"\s*:\s*([0-9.]+|"[^"]+")\s*,\s*"end"\s*:\s*([0-9.]+|"[^"]+")\s*,\s*"text"\s*:\s*"((?:\\.|[^"\\])*)"\s*\}/g;
  let m;
  while ((m = cueRx.exec(raw)) !== null) {
    try {
      const start = JSON.parse(m[1]);
      const end = JSON.parse(m[2]);
      const text = JSON.parse(`"${m[3]}"`);
      cues.push({ start, end, text });
    } catch (_) {}
  }
  return { detectedLang, cues };
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function fetchWithRetry(url, options, { maxAttempts = 2, timeoutMs = 15000, fastFailover = true } = {}) {
  let lastResponse = null;
  let lastError = null;
  for (let attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      const res = await fetch(url, {
        ...options,
        signal: AbortSignal.timeout(timeoutMs),
      });
      if (res.ok) return res;
      lastResponse = res;
      // When a fallback provider chain is available, fail over immediately on 429/503
      // instead of stalling 15+ seconds on a rate-limited or overloaded model.
      if (fastFailover && (res.status === 429 || res.status === 503)) {
        return res;
      }
      if (res.status === 429 || res.status >= 500) {
        const retryAfter = Number(res.headers.get('Retry-After'));
        const delayMs = Number.isFinite(retryAfter) && retryAfter > 0
          ? Math.min(retryAfter * 1000, 3000)
          : Math.min(600 * Math.pow(2, attempt), 2000);
        if (attempt + 1 < maxAttempts) {
          await sleep(delayMs);
          continue;
        }
      }
      return res;
    } catch (err) {
      lastError = err;
      if (attempt + 1 < maxAttempts) {
        await sleep(Math.min(500 * Math.pow(2, attempt), 1500));
      }
    }
  }
  if (lastResponse) return lastResponse;
  throw lastError || new Error('Network request failed');
}

// ============================================================================
// STAGE 1: AUDIO TRANSCRIPTION (Original Language Only — Immutable Timestamps)
// ============================================================================

async function transcribeWithGeminiAudio(file, sourceLang, apiKey) {
  const bytes = new Uint8Array(await file.arrayBuffer());
  const base64Audio = bytesToBase64(bytes);
  const mimeType = detectMimeType(file);

  const sourceHint =
    sourceLang !== 'auto'
      ? `The spoken audio is likely in ${LANG_NAMES[sourceLang] || sourceLang}.`
      : 'Auto-detect the exact spoken language in the audio.';

  const prompt = [
    'You are a professional verbatim subtitle transcriber.',
    sourceHint,
    'Task: Transcribe ONLY what is spoken in the ORIGINAL spoken language. Do NOT translate into another language.',
    'Rules:',
    '1. Transcribe EVERY spoken line from start to finish — preserve exact dialogue structure, speaker turns, and natural phrasing.',
    '2. Use proper native Unicode script for the spoken language (e.g., proper Sinhala Unicode සිංහල for Sinhala speech, Tamil தமிழ் for Tamil, English for English).',
    '3. Keep timestamps tightly synchronized to exact speech onset and offset (seconds as numbers, e.g. 1.25, 4.80).',
    '4. Split into natural subtitle cues (1-2 short lines, roughly 1.5 to 5 seconds each).',
    '5. Ignore pure silence or music-only sections with no speech.',
    '6. Return ONLY valid JSON with this exact schema:',
    '{"detected_language":"<2-letter ISO code e.g. en, si, ta, zh>","cues":[{"start":0.0,"end":2.5,"text":"original spoken line"}]}',
  ].join('\n');

  let lastErr = '';
  for (const model of GEMINI_MODELS) {
    try {
      const res = await fetchWithRetry(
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
              temperature: 0.05,
              maxOutputTokens: 65536,
              responseMimeType: 'application/json',
            },
            safetySettings: GEMINI_SAFETY_SETTINGS,
          }),
        },
        { maxAttempts: 1, timeoutMs: 55000, fastFailover: true }
      );

      if (!res.ok) {
        const errBody = await res.text().catch(() => '');
        lastErr = `${model}:${res.status}:${errBody.slice(0, 120)}`;
        continue;
      }

      const data = await res.json();
      const rawText = data?.candidates?.[0]?.content?.parts?.[0]?.text || '';
      const parsed = extractJsonObject(rawText);
      let rawCues = Array.isArray(parsed?.cues) ? parsed.cues : [];
      let detectedRaw = parsed?.detected_language || sourceLang || 'auto';
      if (rawCues.length === 0 && rawText) {
        const salvaged = extractCuesFromPartialJson(rawText);
        if (salvaged.cues.length > 0) {
          rawCues = salvaged.cues;
          if (salvaged.detectedLang !== 'auto') detectedRaw = salvaged.detectedLang;
        }
      }
      const cues = finalizeTranscribedCues(rawCues);
      if (cues.length > 0) {
        return {
          ok: true,
          engine: 'gemini',
          model,
          detectedLang: normalizeLangCode(detectedRaw),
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

function buildTimedCuesFromWhisper(whisperJson) {
  const words = whisperJson?.words;
  if (Array.isArray(words) && words.length > 0) {
    const rawCues = [];
    let currentWords = [];
    let cueStart = null;
    let cueEnd = 0;

    const flush = () => {
      if (currentWords.length === 0 || cueStart === null) return;
      const text = currentWords
        .join(' ')
        .replace(/\s+([,.!?;:])/g, '$1')
        .trim();
      if (text) {
        rawCues.push({
          start: cueStart,
          end: cueEnd > cueStart ? cueEnd : cueStart + 1.2,
          text,
        });
      }
      currentWords = [];
      cueStart = null;
      cueEnd = 0;
    };

    for (const w of words) {
      const token = (w?.word || '').toString().trim();
      if (!token) continue;
      const wStart = Number(w?.start ?? 0);
      const wEnd = Number(w?.end ?? wStart + 0.25);

      if (cueStart !== null) {
        const gap = wStart - cueEnd;
        const projectedLen = currentWords.join(' ').length + 1 + token.length;
        const projectedDur = wEnd - cueStart;
        const prevEnded = /[.!?。？！]$/.test(currentWords[currentWords.length - 1]);
        if (gap >= 0.72 || projectedLen > 46 || projectedDur > 4.2 || (prevEnded && projectedDur >= 1.4)) {
          flush();
        }
      }
      if (cueStart === null) cueStart = wStart;
      currentWords.push(token);
      if (wEnd > cueEnd) cueEnd = wEnd;
    }
    flush();
    if (rawCues.length > 0) return finalizeTranscribedCues(rawCues);
  }

  const segments = Array.isArray(whisperJson?.segments) ? whisperJson.segments : [];
  const fallback = segments
    .filter((s) => (s?.text || '').trim() && Number(s?.no_speech_prob ?? 0) <= 0.92)
    .map((s) => ({
      start: Number(s.start ?? 0),
      end: Number(s.end ?? 0),
      text: s.text.trim(),
    }));

  if (fallback.length === 0 && whisperJson?.text && whisperJson.text.trim()) {
    fallback.push({ start: 0, end: 10, text: whisperJson.text.trim() });
  }
  return finalizeTranscribedCues(fallback);
}

async function transcribeWithGroqWhisper(file, sourceLang, apiKey) {
  let lastErr = '';
  for (const whisperModel of ['whisper-large-v3', 'whisper-large-v3-turbo']) {
    const groqForm = new FormData();
    groqForm.append('file', file, file.name || 'audio.mp3');
    groqForm.append('model', whisperModel);
    groqForm.append('response_format', 'verbose_json');
    groqForm.append('timestamp_granularities[]', 'word');
    groqForm.append('temperature', '0');

    const res = await fetchWithRetry(
      'https://api.groq.com/openai/v1/audio/transcriptions',
      {
        method: 'POST',
        headers: { Authorization: `Bearer ${apiKey}` },
        body: groqForm,
      },
      { maxAttempts: 1, timeoutMs: 30000, fastFailover: true }
    );
    const text = await res.text();
    if (!res.ok) {
      lastErr = `Groq ${whisperModel} HTTP ${res.status}: ${text.slice(0, 220)}`;
      continue;
    }
    const data = JSON.parse(text);
    const detectedLang = normalizeLangCode(data?.language || sourceLang || 'auto');
    const cues = buildTimedCuesFromWhisper(data);
    if (cues.length > 0) {
      return {
        ok: true,
        engine: 'groq',
        model: whisperModel,
        detectedLang,
        cues,
      };
    }
    lastErr = `Groq ${whisperModel}: no speech detected`;
  }
  throw new Error(lastErr || 'Groq Whisper transcription failed.');
}

async function transcribeWithCloudflareAi(file, sourceLang, aiBinding) {
  if (!aiBinding) return null;
  const bytes = new Uint8Array(await file.arrayBuffer());
  const base64Audio = bytesToBase64(bytes);
  const result = await aiBinding.run('@cf/openai/whisper-large-v3-turbo', {
    audio: base64Audio,
  });
  const cues = buildTimedCuesFromWhisper(result);
  if (cues.length === 0) return null;
  return {
    ok: true,
    engine: 'cloudflare_ai',
    model: 'whisper-large-v3-turbo',
    detectedLang: normalizeLangCode(result?.transcription_info?.language || result?.language || sourceLang || 'auto'),
    cues,
  };
}

// ============================================================================
// STAGE 2: CONTEXT-AWARE CHUNKING & TRANSLATION
// ============================================================================

/**
 * Splits cues into token/character-budgeted chunks so long movies (1,500+ cues)
 * never exceed model input/output token limits, while attaching read-only
 * `context_before` and `context_after` dialogue lines to every chunk.
 */
function chunkCuesByBudget(cues, maxCues = MAX_CUES_PER_CHUNK, maxChars = MAX_CHARS_PER_CHUNK) {
  const chunks = [];
  let start = 0;

  while (start < cues.length) {
    let end = start;
    let charCount = 0;
    while (end < cues.length && end - start < maxCues) {
      const len = (cues[end].text || '').length + 12;
      if (end > start && charCount + len > maxChars) break;
      charCount += len;
      end++;
    }
    const items = cues.slice(start, end);
    const contextBefore = cues
      .slice(Math.max(0, start - CONTEXT_WINDOW_SIZE), start)
      .map((c) => ({ id: String(c.index), text: c.text }));
    const contextAfter = cues
      .slice(end, Math.min(cues.length, end + CONTEXT_WINDOW_SIZE))
      .map((c) => ({ id: String(c.index), text: c.text }));

    chunks.push({ start, end, items, contextBefore, contextAfter });
    start = end;
  }
  return chunks;
}

function buildTranslationPrompt(items, contextBefore, contextAfter, sourceLang, targetLang, isRetry = false) {
  const targetDesc = LANG_NAMES[targetLang] || targetLang;
  const sourceDesc = sourceLang && sourceLang !== 'auto' ? (LANG_NAMES[sourceLang] || sourceLang) : 'the original spoken language';

  const systemLines = [
    `You are an award-winning movie subtitle translator translating from ${sourceDesc} into ${targetDesc}.`,
    'Guidelines:',
    '1. Read `context_before` and `context_after` carefully to understand the full conversation, tone, speaker intent, idioms, and sentences that span multiple subtitle lines.',
    '2. Translate ONLY the entries inside `translate`. NEVER include `context_before` or `context_after` in your output.',
    '3. Produce natural, idiomatic, conversational dialogue — NEVER literal word-for-word translation.',
    '4. Preserve the original meaning, emotional tone, speaker intent, and concise subtitle readability.',
    '5. Every single ID in `translate` MUST appear in your output `translations` object with a non-empty translation in the target language script.',
    '6. NEVER copy the untranslated source text as the translation, NEVER skip an ID, and NEVER duplicate one line across different dialogue entries.',
    '7. Return ONLY valid JSON matching: {"translations": {"<id>": "<translated subtitle text>"}}',
  ];

  if (targetLang === 'si') {
    systemLines.push(
      'SRI LANKAN SPOKEN SINHALA (කටවහර) STRICT RULES — MANDATORY FOR EVERY SINGLE LINE:',
      '- Write ONLY in natural, everyday Spoken Sri Lankan Sinhala (කටවහර). NEVER drift into stiff textbook/formal Sinhala (ලිඛිත භාෂාව) halfway through.',
      '- STRICTLY BAN formal/book words: "කිසිවක්", "නමුත්", "ඉතා", "අලස", "සත්‍යයම", "ඔහු", "ඇය", "ඔවුන්", "ගියේය", "පැවසීය", "නොහැකිය", "යුතුය", "ආරම්භ වේ".',
      '- ALWAYS use casual spoken equivalents instead: "මුකුත්", "ඒත්", "හරිම/මාර", "කම්මැලියි", "ඇත්තටම", "එයා", "ඒගොල්ලො", "ගියා", "කිව්වා", "බෑ", "ඕනෙ".',
      '- Match the characters\' emotions and relationship naturally (use words like මචං, බං, අනේ, යමන්, හරි හරි, නේද, පොඩ්ඩක් where appropriate).',
      '- Use ONLY Sinhala Unicode characters and basic punctuation. NEVER output Korean Hangul, Chinese, Japanese, Arabic, or any other foreign script!',
      '- NEVER transliterate common English words awkwardly (e.g. NEVER write "ගුඩ්බායි", "බෑග්ස්", "සොරි වෙන්න").',
      '- Match these EXACT spoken Sri Lankan movie subtitle examples:',
      '  * "Nothing at all." -> "මුකුත්ම නෑ."',
      '  * "Let\'s go to bed." -> "යමන් නිදාගන්න."',
      '  * "Dude, I can explain." -> "මචං, මට පැහැදිලි කරන්න පුළුවන්."',
      '  * "I\'m very lazy, the truth." -> "මට නම් මාර කම්මැලියි ඇත්තටම."',
      '  * "I\'ll see you later!" -> "පස්සෙ සෙට් වෙමු!"',
      '  * "It\'s too much, man." -> "ඒක ටිකක් වැඩියි බං."',
      '  * "Wait, are you serious right now?" -> "ඉන්න පොඩ්ඩක්, ඔයා ඇත්තටමද මේ කියන්නේ?"',
      '  * "He walked out without even saying goodbye." -> "එයා කාටවත් මුකුත් කියන්නෙවත් නැතුව යන්න ගියා."'
    );
  }

  if (isRetry) {
    systemLines.push(
      targetLang === 'si'
        ? 'IMPORTANT RETRY: Previous attempt leaked non-Sinhala or Latin/Singlish characters or missed lines. Translate strictly into pure Sinhala Unicode script only. Do NOT include any English, Singlish, Tamil, Vietnamese, or Korean characters.'
        : 'IMPORTANT RETRY: Previous attempt had missing, untranslated, duplicated, or wrong-script lines. Double-check that EVERY key in `translate` is accurately translated into proper target Unicode script.'
    );
  }

  const userPayload = {
    context_before: contextBefore,
    translate: Object.fromEntries(items.map((c) => [String(c.index), c.text])),
    context_after: contextAfter,
  };

  return {
    systemPrompt: systemLines.join('\n'),
    userContent: JSON.stringify(userPayload),
  };
}

function extractTranslationMap(parsed) {
  if (!parsed || typeof parsed !== 'object') return null;
  if (parsed.translations && typeof parsed.translations === 'object' && !Array.isArray(parsed.translations)) {
    return parsed.translations;
  }
  return parsed;
}

async function callGeminiTranslate(systemPrompt, userContent, model, apiKey, { temperature = 0.4, topP = 0.9 } = {}) {
  const res = await fetchWithRetry(
    `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${encodeURIComponent(apiKey)}`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        system_instruction: { parts: [{ text: systemPrompt }] },
        contents: [{ role: 'user', parts: [{ text: userContent }] }],
        generationConfig: {
          temperature,
          topP,
          maxOutputTokens: 8192,
          responseMimeType: 'application/json',
        },
        safetySettings: GEMINI_SAFETY_SETTINGS,
      }),
    },
    { maxAttempts: 2, timeoutMs: 16000, fastFailover: false }
  );
  if (!res.ok) throw new Error(`Gemini ${model} HTTP ${res.status}`);
  const data = await res.json();
  const rawText = data?.candidates?.[0]?.content?.parts?.[0]?.text || '';
  if (!rawText) {
    const reason = data?.candidates?.[0]?.finishReason || data?.promptFeedback?.blockReason || 'empty';
    throw new Error(`Gemini ${model} ${reason}`);
  }
  return extractTranslationMap(extractJsonObject(rawText));
}

async function callGroqTranslate(systemPrompt, userContent, model, apiKey, { temperature = 0.35, topP = 0.9 } = {}) {
  const res = await fetchWithRetry('https://api.groq.com/openai/v1/chat/completions', {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${apiKey}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      model,
      temperature,
      top_p: topP,
      response_format: { type: 'json_object' },
      messages: [
        { role: 'system', content: systemPrompt },
        { role: 'user', content: userContent },
      ],
    }),
  });
  if (!res.ok) throw new Error(`Groq ${model} HTTP ${res.status}`);
  const data = await res.json();
  const rawText = data?.choices?.[0]?.message?.content || '';
  return extractTranslationMap(extractJsonObject(rawText));
}

function buildProofreadPrompt(items, draftMap, contextBefore, contextAfter, sourceLang, targetLang) {
  const sourceDesc = sourceLang && sourceLang !== 'auto' ? (LANG_NAMES[sourceLang] || sourceLang) : 'English';

  const systemLines = [
    `You are a senior Sri Lankan movie subtitle proofreader. Compare the original ${sourceDesc} dialogue with the draft Spoken Sinhala (කටවහර) translation and polish every line for accuracy and natural Sri Lankan flow.`,
    'Strict Proofreading Rules:',
    '1. Fix any mistranslated words, awkward literal phrases, or distorted meanings (e.g., slang/interjections like "Aah!", "late", "Pa", "taking off my pants", idioms, and emotional reactions).',
    '2. Keep natural, everyday Spoken Sri Lankan Sinhala (කටවහර) — NEVER drift into formal/book Sinhala (ban "කිසිවක්", "නමුත්", "ඉතා", "අලස", "සත්‍යයම", "ඔහු", "ඇය", "ඔවුන්").',
    '3. Use ONLY pure Sinhala Unicode characters, digits, and basic punctuation. NEVER include ANY English, Singlish, Tamil, Vietnamese, Korean, or other foreign characters.',
    '4. Preserve every single cue ID in `draft` — do NOT merge, skip, or reorder IDs.',
    '5. Return ONLY valid JSON matching: {"translations": {"<id>": "<proofread spoken Sinhala text>"}}',
  ];

  const pairs = {};
  for (const item of items) {
    const id = String(item.index);
    pairs[id] = {
      original: item.text,
      draft: draftMap.get(id) || '',
    };
  }

  return {
    systemPrompt: systemLines.join('\n'),
    userContent: JSON.stringify({
      context_before: contextBefore,
      pairs,
      context_after: contextAfter,
    }),
  };
}

async function proofreadSinhalaBatch(items, draftMap, contextBefore, contextAfter, sourceLang, providers, activeProviderIdx) {
  const { systemPrompt, userContent } = buildProofreadPrompt(
    items,
    draftMap,
    contextBefore,
    contextAfter,
    sourceLang,
    'si'
  );
  const genOpts = { temperature: 0.35, topP: 0.9 };
  // Prefer Gemini for proofreading (never downgrade good Gemini Sinhala via Groq)
  const geminiProviders = providers.filter((p) => p.kind === 'gemini');
  const ordered = geminiProviders.length > 0 ? geminiProviders : [providers[activeProviderIdx % providers.length]];

  for (const provider of ordered) {
    try {
      const mapped =
        provider.kind === 'gemini'
          ? await callGeminiTranslate(systemPrompt, userContent, provider.model, provider.apiKey, genOpts)
          : await callGroqTranslate(systemPrompt, userContent, provider.model, provider.apiKey, genOpts);
      const checked = validateChunkMap(items, mapped, sourceLang, 'si');
      if (checked.accepted.size > 0) {
        return { accepted: checked.accepted, model: `${provider.kind}:${provider.model}` };
      }
    } catch (_) {}
  }
  return { accepted: new Map(), model: '' };
}

function buildProviderChain(env) {
  const providers = [];
  if (env.GEMINI_API_KEY) {
    for (const model of GEMINI_MODELS) {
      providers.push({ kind: 'gemini', model, apiKey: env.GEMINI_API_KEY });
    }
  }
  if (env.GROQ_API_KEY) {
    for (const model of GROQ_TRANSLATION_MODELS) {
      providers.push({ kind: 'groq', model, apiKey: env.GROQ_API_KEY });
    }
  }
  return providers;
}

// ============================================================================
// STAGE 3: TRANSLATION VALIDATION & TARGETED RETRY
// ============================================================================

function normalizeForComparison(text) {
  return (text || '')
    .toLowerCase()
    .replace(/[\s\p{P}\p{S}]+/gu, ' ')
    .trim();
}

function hasTranslatableWords(text) {
  const letters = (text || '').match(/\p{L}/gu);
  return Array.isArray(letters) && letters.length >= 3;
}

function validateEntry(originalText, translatedText, sourceLang, targetLang) {
  if (typeof translatedText !== 'string') return { ok: false, reason: 'missing' };
  const cleaned = sanitizeCueText(translatedText);
  if (!cleaned) return { ok: false, reason: 'empty' };

  const sourceTranslatable = hasTranslatableWords(originalText);
  if (sourceTranslatable && /^(\.\.\.|n\/a|null|undefined|-+)$/i.test(cleaned)) {
    return { ok: false, reason: 'placeholder' };
  }

  const crossLanguage = targetLang !== 'auto' && targetLang !== sourceLang;
  if (crossLanguage && sourceTranslatable) {
    if (normalizeForComparison(originalText) === normalizeForComparison(cleaned)) {
      return { ok: false, reason: 'untranslated_copy' };
    }
    const scriptRx = SCRIPT_REGEX[targetLang];
    if (scriptRx && !scriptRx.test(cleaned)) {
      return { ok: false, reason: 'wrong_script' };
    }
    if (targetLang === 'si' && SINHALA_DISALLOWED_CHARS_REGEX.test(cleaned)) {
      return { ok: false, reason: 'foreign_or_latin_leak' };
    }
    if (targetLang === 'ta' && TAMIL_FOREIGN_LEAK_REGEX.test(cleaned)) {
      return { ok: false, reason: 'foreign_script_leak' };
    }
  }

  return { ok: true, text: cleaned };
}

function validateChunkMap(items, candidateMap, sourceLang, targetLang) {
  const accepted = new Map();
  const failedItems = [];
  const reasons = {};

  if (!candidateMap || typeof candidateMap !== 'object') {
    for (const item of items) {
      failedItems.push(item);
      reasons[String(item.index)] = 'no_response';
    }
    return { accepted, failedItems, reasons };
  }

  // First pass: per-entry validation
  const seenTranslations = new Map(); // normTranslated -> { origNorm, ids[] }
  for (const item of items) {
    const id = String(item.index);
    const check = validateEntry(item.text, candidateMap[id], sourceLang, targetLang);
    if (!check.ok) {
      failedItems.push(item);
      reasons[id] = check.reason;
      continue;
    }
    accepted.set(id, check.text);

    if (hasTranslatableWords(item.text)) {
      const normT = normalizeForComparison(check.text);
      const normO = normalizeForComparison(item.text);
      const existing = seenTranslations.get(normT);
      if (!existing) {
        seenTranslations.set(normT, { origNorms: new Set([normO]), items: [item] });
      } else {
        existing.origNorms.add(normO);
        existing.items.push(item);
      }
    }
  }

  // Second pass: detect degenerate duplication (distinct source lines mapped to identical translation)
  for (const group of seenTranslations.values()) {
    if (group.origNorms.size > 1 && group.items.length > 1) {
      for (const dupItem of group.items) {
        const id = String(dupItem.index);
        if (accepted.has(id)) {
          accepted.delete(id);
          failedItems.push(dupItem);
          reasons[id] = 'duplicate_translation';
        }
      }
    }
  }

  return { accepted, failedItems, reasons };
}

async function translateBatchWithFallback(items, contextBefore, contextAfter, sourceLang, targetLang, providers, startProviderIdx, isRetry) {
  const { systemPrompt, userContent } = buildTranslationPrompt(
    items,
    contextBefore,
    contextAfter,
    sourceLang,
    targetLang,
    isRetry
  );

  let bestAccepted = new Map();
  let bestFailed = items;
  let usedModel = '';
  let usedProviderIdx = startProviderIdx;

  const genOpts = isRetry ? { temperature: 0.25, topP: 0.85 } : { temperature: 0.45, topP: 0.9 };

  for (let offset = 0; offset < providers.length; offset++) {
    const providerIdx = (startProviderIdx + offset) % providers.length;
    const provider = providers[providerIdx];
    try {
      const mapped =
        provider.kind === 'gemini'
          ? await callGeminiTranslate(systemPrompt, userContent, provider.model, provider.apiKey, genOpts)
          : await callGroqTranslate(systemPrompt, userContent, provider.model, provider.apiKey, genOpts);

      const result = validateChunkMap(items, mapped, sourceLang, targetLang);
      if (result.accepted.size > bestAccepted.size) {
        bestAccepted = result.accepted;
        bestFailed = result.failedItems;
        usedModel = `${provider.kind}:${provider.model}`;
        usedProviderIdx = providerIdx;
      }
      if (result.failedItems.length === 0) {
        return {
          accepted: result.accepted,
          failedItems: [],
          usedModel: `${provider.kind}:${provider.model}`,
          usedProviderIdx: providerIdx,
        };
      }
    } catch (_) {
      // Move to next provider in chain
    }
  }

  return { accepted: bestAccepted, failedItems: bestFailed, usedModel, usedProviderIdx };
}

async function translateCuesPipeline(cues, sourceLang, targetLang, env) {
  const translations = new Map();

  // Same-language / auto passthrough: preserve exact transcribed dialogue without unnecessary mutation
  if (targetLang === 'auto' || (sourceLang !== 'auto' && targetLang === sourceLang)) {
    for (const c of cues) {
      translations.set(String(c.index), c.text);
    }
    return {
      translations,
      mode: 'passthrough',
      chunks: 0,
      retried: 0,
      untranslated: 0,
      translationModel: 'none',
    };
  }

  const providers = buildProviderChain(env);
  if (providers.length === 0) {
    throw new Error('No AI translation provider configured on Worker.');
  }

  const chunks = chunkCuesByBudget(cues);
  const cuePosByIndex = new Map(cues.map((c, pos) => [c.index, pos]));
  let totalRetried = 0;
  let proofreadPasses = 0;
  let lastModel = '';
  // Sticky healthy provider index: avoids re-hitting a rate-limited model on every chunk of a long movie
  let activeProviderIdx = 0;

  for (let chunkIdx = 0; chunkIdx < chunks.length; chunkIdx++) {
    const chunk = chunks[chunkIdx];
    // Rate-limit friendly pacing between chunks for free-tier API quotas
    if (chunkIdx > 0) {
      await sleep(3000);
    }

    // PASS 1: Context-Aware Draft Translation (temperature: 0.45, topP: 0.9)
    const initial = await translateBatchWithFallback(
      chunk.items,
      chunk.contextBefore,
      chunk.contextAfter,
      sourceLang,
      targetLang,
      providers,
      activeProviderIdx,
      false
    );
    if (initial.usedModel) {
      lastModel = initial.usedModel;
      activeProviderIdx = initial.usedProviderIdx;
    }
    const chunkAccepted = new Map(initial.accepted);
    for (const [id, text] of initial.accepted.entries()) {
      translations.set(id, text);
    }

    // Targeted retries ONLY for failed/missing/untranslated/wrong-script/leaked cues
    let pending = initial.failedItems;
    for (let retryRound = 1; retryRound <= 2 && pending.length > 0; retryRound++) {
      await sleep(1500);
      totalRetried += pending.length;
      const stillFailed = [];

      for (let i = 0; i < pending.length; i += RETRY_SUBCHUNK_SIZE) {
        const subItems = pending.slice(i, i + RETRY_SUBCHUNK_SIZE);
        const firstPos = cuePosByIndex.get(subItems[0].index) ?? 0;
        const lastPos = cuePosByIndex.get(subItems[subItems.length - 1].index) ?? firstPos;
        const ctxBefore = cues
          .slice(Math.max(0, firstPos - CONTEXT_WINDOW_SIZE), firstPos)
          .map((c) => ({ id: String(c.index), text: c.text }));
        const ctxAfter = cues
          .slice(lastPos + 1, Math.min(cues.length, lastPos + 1 + CONTEXT_WINDOW_SIZE))
          .map((c) => ({ id: String(c.index), text: c.text }));

        const retryRes = await translateBatchWithFallback(
          subItems,
          ctxBefore,
          ctxAfter,
          sourceLang,
          targetLang,
          providers,
          retryRound === 1 ? activeProviderIdx : (activeProviderIdx + 1) % providers.length,
          true
        );
        if (retryRes.usedModel) lastModel = retryRes.usedModel;
        for (const [id, text] of retryRes.accepted.entries()) {
          translations.set(id, text);
          chunkAccepted.set(id, text);
        }
        stillFailed.push(...retryRes.failedItems);
      }

      pending = stillFailed;
    }

    // PASS 2 (Sinhala Proofread & Meaning Fix — temperature: 0.35):
    // Compares original English + draft Sinhala to fix mistranslated slang/idioms/meaning,
    // strictly validated so Pass 2 can ONLY improve quality and never introduce foreign leaks.
    if (targetLang === 'si' && chunkAccepted.size > 0) {
      await sleep(3000);
      const proof = await proofreadSinhalaBatch(
        chunk.items,
        chunkAccepted,
        chunk.contextBefore,
        chunk.contextAfter,
        sourceLang,
        providers,
        activeProviderIdx
      );
      if (proof.accepted.size > 0) {
        proofreadPasses++;
        for (const [id, text] of proof.accepted.entries()) {
          translations.set(id, text);
        }
      }
    }
  }

  let untranslated = 0;
  for (const c of cues) {
    const id = String(c.index);
    if (!translations.has(id)) {
      untranslated++;
    }
  }

  // Never silently accept a failed cross-language translation!
  if (cues.length > 0 && untranslated > Math.floor(cues.length * 0.5)) {
    throw new Error(
      `Translation validation failed: ${untranslated} of ${cues.length} subtitle entries could not be validly translated to ${targetLang.toUpperCase()}.`
    );
  }

  return {
    translations,
    mode: proofreadPasses > 0 ? '2pass_proofread' : 'context_translated',
    chunks: chunks.length,
    retried: totalRetried,
    untranslated,
    translationModel: lastModel || 'unknown',
  };
}

// ============================================================================
// STAGE 4: STRICT SRT RECONSTRUCTION (Exact Timestamps & Sequence Numbers)
// ============================================================================

function reconstructSrt(originalCues, translationsMap) {
  const blocks = [];
  for (const cue of originalCues) {
    const id = String(cue.index);
    const text = sanitizeCueText(translationsMap.get(id) ?? cue.text);
    if (!text) continue;
    blocks.push(`${cue.index}\n${cue.startStr} --> ${cue.endStr}\n${text}`);
  }
  return blocks.join('\n\n');
}

// ============================================================================
// CLOUDFLARE WORKER HTTP HANDLER
// ============================================================================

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
          service: 'VeloGrab AI Subtitle Pipeline Worker v6 (4-Stage Context-Aware & Validated)',
          endpoints: {
            audio: 'POST multipart/form-data with "file", optional "source_language", optional "target_language"',
            srt: 'POST multipart/form-data with "srt_text" (or JSON {"srt_text","source_language","target_language"})',
          },
        },
        { status: 200, headers: corsHeaders }
      );
    }

    try {
      const contentType = (request.headers.get('Content-Type') || '').toLowerCase();
      let file = null;
      let srtInput = '';
      let sourceLang = 'auto';
      let targetLang = 'auto';

      if (contentType.includes('application/json')) {
        const body = await request.json();
        srtInput = (body?.srt_text || body?.srt || '').toString();
        sourceLang = normalizeLangCode(body?.source_language || 'auto');
        targetLang = normalizeLangCode(body?.target_language || body?.language || 'auto');
      } else {
        const form = await request.formData();
        const maybeFile = form.get('file');
        if (maybeFile && typeof maybeFile !== 'string') file = maybeFile;
        srtInput = (form.get('srt_text') || '').toString();
        sourceLang = normalizeLangCode(form.get('source_language') || 'auto');
        targetLang = normalizeLangCode(form.get('target_language') || form.get('language') || 'auto');
      }

      let cues = [];
      let detectedLang = sourceLang;
      let transcribeEngine = 'srt_input';
      let transcribeModel = 'none';

      // STAGE 1: Parse SRT directly OR transcribe audio in original language only
      if (srtInput.trim()) {
        cues = parseSrt(srtInput);
        if (cues.length === 0) {
          return Response.json({ error: 'Provided SRT content contains no valid cues.' }, { status: 400, headers: corsHeaders });
        }
      } else {
        if (!file) {
          return Response.json({ error: 'Missing audio "file" or "srt_text" field.' }, { status: 400, headers: corsHeaders });
        }
        if (file.size > 24 * 1024 * 1024) {
          return Response.json({ error: 'File exceeds 24 MB limit.' }, { status: 413, headers: corsHeaders });
        }

        let transcribed = null;
        const errors = [];
        // For explicitly English audio, Groq Whisper gives ultra-fast (~1-2s) word-level
        // timestamps; for Sinhala/Tamil/auto, try Gemini Flash native audio first!
        const preferGroqFirst = sourceLang === 'en' && !!env.GROQ_API_KEY;
        if (preferGroqFirst) {
          try {
            transcribed = await transcribeWithGroqWhisper(file, sourceLang, env.GROQ_API_KEY);
          } catch (e) {
            errors.push(e?.message || 'groq_err');
          }
          if (!transcribed && env.GEMINI_API_KEY && file.size <= 14 * 1024 * 1024) {
            const gem = await transcribeWithGeminiAudio(file, sourceLang, env.GEMINI_API_KEY);
            if (gem.ok) transcribed = gem;
            else errors.push(`gemini:${gem.error}`);
          }
        } else {
          if (env.GEMINI_API_KEY && file.size <= 14 * 1024 * 1024) {
            const gem = await transcribeWithGeminiAudio(file, sourceLang, env.GEMINI_API_KEY);
            if (gem.ok) transcribed = gem;
            else errors.push(`gemini:${gem.error}`);
          }
          if (!transcribed && env.GROQ_API_KEY) {
            try {
              transcribed = await transcribeWithGroqWhisper(file, sourceLang, env.GROQ_API_KEY);
            } catch (e) {
              errors.push(e?.message || 'groq_err');
            }
          }
        }
        if (!transcribed && env.AI && file.size <= 10 * 1024 * 1024) {
          try {
            transcribed = await transcribeWithCloudflareAi(file, sourceLang, env.AI);
          } catch (e) {
            errors.push(`cf_ai:${e?.message || 'err'}`);
          }
        }
        if (!transcribed) {
          return Response.json(
            { error: `All AI transcription engines failed: ${errors.join(' | ')}` },
            { status: 502, headers: corsHeaders }
          );
        }

        cues = transcribed.cues;
        detectedLang = transcribed.detectedLang;
        transcribeEngine = transcribed.engine;
        transcribeModel = transcribed.model;
      }

      // STAGE 2 & 3: Context-Aware Chunked Translation + Validation + Targeted Retry
      const trResult = await translateCuesPipeline(cues, detectedLang, targetLang, env);

      // STAGE 4: Strict SRT Reconstruction (Exact Timestamps & Sequence Numbers)
      const srt = reconstructSrt(cues, trResult.translations);
      const validationState = trResult.untranslated === 0 ? 'true' : 'partial';

      return new Response(`\uFEFF${srt}\n`, {
        status: 200,
        headers: {
          ...corsHeaders,
          'Content-Type': 'text/plain; charset=utf-8',
          'X-VeloGrab-Sub-Meta':
            `pipeline=v6;engine=${transcribeEngine};transcribe_model=${transcribeModel};translate_model=${trResult.translationModel};mode=${trResult.mode};detected=${detectedLang};target=${targetLang};cues=${cues.length};chunks=${trResult.chunks};retried=${trResult.retried};untranslated=${trResult.untranslated};validated=${validationState}`,
        },
      });
    } catch (err) {
      const msg = err?.message || String(err);
      const status = msg.startsWith('Translation validation failed') ? 502 : 500;
      return Response.json({ error: msg }, { status, headers: corsHeaders });
    }
  },
};
