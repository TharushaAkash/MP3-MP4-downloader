import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/media_info.dart';

/// Immutable subtitle cue locking in original sequence number & exact SRT timestamps
/// so Stage 4 reconstruction never mutates timing.
class SubtitleCue {
  final int index;
  final double start;
  final double end;
  final String startStr;
  final String endStr;
  final String text;

  const SubtitleCue({
    required this.index,
    required this.start,
    required this.end,
    required this.startStr,
    required this.endStr,
    required this.text,
  });
}

/// Token/character-budgeted chunk of subtitle cues paired with read-only
/// surrounding dialogue lines (`contextBefore` & `contextAfter`).
class SubtitleChunk {
  final List<SubtitleCue> items;
  final List<Map<String, String>> contextBefore;
  final List<Map<String, String>> contextAfter;

  const SubtitleChunk({
    required this.items,
    required this.contextBefore,
    required this.contextAfter,
  });
}

/// Validation result for a single translated chunk.
class ChunkValidationResult {
  final Map<String, String> accepted;
  final List<SubtitleCue> failedItems;
  final Map<String, String> reasons;

  const ChunkValidationResult({
    required this.accepted,
    required this.failedItems,
    required this.reasons,
  });
}

/// Generates accurate, context-aware, validated `.srt` subtitles for any local
/// video/audio file using either the built-in Cloudflare Worker v6 4-stage pipeline
/// or the matching local 4-stage direct-Groq pipeline.
class SubtitleAiService {
  static const MethodChannel _androidChannel = MethodChannel('com.tharusha.mediadownloader/ytdlp');
  static const int maxUploadBytes = 24 * 1024 * 1024; // 24 MB (Groq limit is 25 MB)
  static const String groqEndpoint = 'https://api.groq.com/openai/v1/audio/transcriptions';
  static const String groqChatEndpoint = 'https://api.groq.com/openai/v1/chat/completions';
  static const String defaultCloudflareWorkerUrl =
      'https://velograb-ai-subtitles.tharushaakasha22.workers.dev';

  static const int defaultMaxCuesPerChunk = 20;
  static const int defaultMaxCharsPerChunk = 1600;
  static const int defaultContextWindow = 3;
  static const int retrySubchunkSize = 6;

  static const List<String> groqTranslationModels = [
    'openai/gpt-oss-120b',
    'qwen/qwen3.8-27b',
    'openai/gpt-oss-20b',
  ];

  static const List<(String, String)> supportedLanguages = [
    ('auto', 'Original (Auto)'),
    ('en', 'English'),
    ('si', 'Sinhala'),
    ('ta', 'Tamil'),
    ('hi', 'Hindi'),
    ('es', 'Spanish'),
    ('fr', 'French'),
    ('de', 'German'),
    ('ja', 'Japanese'),
    ('ko', 'Korean'),
    ('ar', 'Arabic'),
  ];

  static const Map<String, String> _translationTargetNames = {
    'en': 'natural, conversational English',
    'si': 'natural, everyday SPOKEN Sri Lankan Sinhala (කටවහර) in proper Sinhala Unicode script (සිංහල — NEVER stiff textbook written Sinhala / ලිඛිත භාෂාව, NEVER Romanized Singlish)',
    'ta': 'natural, conversational Tamil in proper Tamil Unicode script (தமிழ் — NEVER Romanized Tanglish)',
    'hi': 'natural, conversational Hindi in Devanagari Unicode script',
    'es': 'natural, conversational Spanish',
    'fr': 'natural, conversational French',
    'de': 'natural, conversational German',
    'ja': 'natural, conversational Japanese',
    'ko': 'natural, conversational Korean',
    'ar': 'natural, conversational Arabic',
    'zh': 'natural, conversational Simplified Chinese',
  };

  static final Map<String, RegExp> _scriptRegex = {
    'si': RegExp(r'[\u0D80-\u0DFF]'),
    'ta': RegExp(r'[\u0B80-\u0BFF]'),
    'hi': RegExp(r'[\u0900-\u097F]'),
    'ar': RegExp(r'[\u0600-\u06FF]'),
    'ja': RegExp(r'[\u3040-\u30FF\u4E00-\u9FFF]'),
    'ko': RegExp(r'[\uAC00-\uD7AF]'),
    'zh': RegExp(r'[\u4E00-\u9FFF]'),
  };

  static final RegExp _sinhalaDisallowedCharsRegex = RegExp(
    r'[a-zA-Z\u00C0-\u024F\u1E00-\u1EFF\u0B80-\u0BFF\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F\u3040-\u30FF\u4E00-\u9FFF\u0400-\u04FF\u0600-\u06FF\u0E00-\u0E7F\u0900-\u097F]',
  );

  static final RegExp _tamilForeignLeakRegex = RegExp(
    r'[\u0D80-\u0DFF\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F\u3040-\u30FF\u4E00-\u9FFF\u0400-\u04FF\u0600-\u06FF\u0E00-\u0E7F\u0900-\u097F]',
  );

  static String normalizeLangCode(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.isEmpty || s == 'auto' || s == 'original') return 'auto';
    const map = {
      'english': 'en',
      'sinhala': 'si',
      'sinhalese': 'si',
      'tamil': 'ta',
      'hindi': 'hi',
      'spanish': 'es',
      'french': 'fr',
      'german': 'de',
      'japanese': 'ja',
      'korean': 'ko',
      'arabic': 'ar',
      'chinese': 'zh',
      'mandarin': 'zh',
      'cantonese': 'zh',
    };
    return map[s] ?? s.split(RegExp(r'[-_]')).first;
  }

  /// Formats seconds into SRT timestamp format: `HH:MM:SS,mmm`.
  static String formatSrtTimestamp(double rawSeconds) {
    final safe = rawSeconds.isNaN || rawSeconds.isInfinite || rawSeconds < 0 ? 0.0 : rawSeconds;
    final totalMs = (safe * 1000).round();
    final hours = totalMs ~/ 3600000;
    final minutes = (totalMs % 3600000) ~/ 60000;
    final seconds = (totalMs % 60000) ~/ 1000;
    final millis = totalMs % 1000;
    String pad2(int n) => n.toString().padLeft(2, '0');
    String pad3(int n) => n.toString().padLeft(3, '0');
    return '${pad2(hours)}:${pad2(minutes)}:${pad2(seconds)},${pad3(millis)}';
  }

  static double parseFlexTimestamp(String raw) {
    final s = raw.trim().replaceAll(',', '.');
    final asNum = double.tryParse(s);
    if (asNum != null && asNum.isFinite) return math.max(0.0, asNum);
    final parts = s.split(':').map((p) => double.tryParse(p)).toList();
    if (parts.any((n) => n == null || !n.isFinite)) return 0.0;
    if (parts.length == 3) return parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
    if (parts.length == 2) return parts[0]! * 60 + parts[1]!;
    return 0.0;
  }

  static String sanitizeCueText(String text) {
    return text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .join('\n')
        .trim();
  }

  /// Parses an existing `.srt` file while preserving exact original sequence
  /// numbers and timestamp strings without modifying timing.
  static List<SubtitleCue> parseSrt(String srtText) {
    final cleaned = srtText
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .trim();
    if (cleaned.isEmpty) return [];

    final blocks = cleaned.split(RegExp(r'\n{2,}'));
    final cues = <SubtitleCue>[];
    int fallbackIndex = 1;

    for (final block in blocks) {
      final lines = block.split('\n').map((l) => l.trimRight()).toList();
      if (lines.length < 2) continue;

      int timeLineIdx = -1;
      for (int i = 0; i < math.min(lines.length, 3); i++) {
        if (lines[i].contains('-->')) {
          timeLineIdx = i;
          break;
        }
      }
      if (timeLineIdx == -1) continue;

      final seqNum = (timeLineIdx > 0 && RegExp(r'^\d+$').hasMatch(lines[timeLineIdx - 1].trim()))
          ? int.parse(lines[timeLineIdx - 1].trim())
          : fallbackIndex;

      final timeParts = lines[timeLineIdx].split('-->').map((s) => s.trim()).toList();
      if (timeParts.length < 2) continue;
      final startStr = timeParts[0];
      final endStr = timeParts[1].split(RegExp(r'\s+')).first;
      final text = sanitizeCueText(lines.sublist(timeLineIdx + 1).join('\n'));
      if (text.isEmpty) continue;

      cues.add(SubtitleCue(
        index: seqNum,
        start: parseFlexTimestamp(startStr),
        end: parseFlexTimestamp(endStr),
        startStr: startStr,
        endStr: endStr,
        text: text,
      ));
      fallbackIndex = seqNum + 1;
    }
    return cues;
  }

  /// Builds tightly synced subtitle cues snapped to word-level timestamps when available,
  /// with clean fallback to segments (filtering out silence hallucinations).
  static List<Map<String, dynamic>> buildTimedCues(Map<String, dynamic> whisperJson) {
    final words = whisperJson['words'];
    if (words is List && words.isNotEmpty) {
      final cues = <Map<String, dynamic>>[];
      final currentWords = <String>[];
      double? cueStart;
      double cueEnd = 0;

      void flush() {
        if (currentWords.isEmpty || cueStart == null) return;
        final text = currentWords
            .join(' ')
            .replaceAll(RegExp(r'\s+([,.!?;:])'), r'$1')
            .trim();
        if (text.isNotEmpty) {
          final end = cueEnd > cueStart! ? cueEnd : cueStart! + 1.2;
          cues.add({'start': cueStart, 'end': end, 'text': text});
        }
        currentWords.clear();
        cueStart = null;
        cueEnd = 0;
      }

      for (final raw in words) {
        if (raw is! Map) continue;
        final token = (raw['word']?.toString() ?? '').trim();
        if (token.isEmpty) continue;
        final wStart = (raw['start'] as num?)?.toDouble() ?? 0.0;
        final wEnd = (raw['end'] as num?)?.toDouble() ?? (wStart + 0.25);

        if (cueStart != null) {
          final gap = wStart - cueEnd;
          final projectedLen = currentWords.join(' ').length + 1 + token.length;
          final projectedDur = wEnd - cueStart!;
          final prevEndedSentence = RegExp(r'[.!?。？！]$').hasMatch(currentWords.last);
          if (gap >= 0.72 ||
              projectedLen > 46 ||
              projectedDur > 4.2 ||
              (prevEndedSentence && projectedDur >= 1.4)) {
            flush();
          }
        }
        cueStart ??= wStart;
        currentWords.add(token);
        if (wEnd > cueEnd) cueEnd = wEnd;
      }
      flush();
      if (cues.isNotEmpty) return cues;
    }

    final segments = whisperJson['segments'];
    final fallback = <Map<String, dynamic>>[];
    if (segments is List) {
      for (final raw in segments) {
        if (raw is! Map) continue;
        final text = (raw['text']?.toString() ?? '').trim();
        if (text.isEmpty) continue;
        final noSpeech = (raw['no_speech_prob'] as num?)?.toDouble() ?? 0.0;
        if (noSpeech > 0.92) continue;
        final start = (raw['start'] as num?)?.toDouble() ?? 0.0;
        var end = (raw['end'] as num?)?.toDouble() ?? (start + 2.0);
        if (end <= start) end = start + 1.5;
        fallback.add({'start': start, 'end': end, 'text': text});
      }
    }
    return fallback;
  }

  /// Locks freshly transcribed raw cues ONCE after Stage 1 into immutable
  /// `SubtitleCue` objects with 1..N sequence numbers and formatted SRT timestamps.
  static List<SubtitleCue> finalizeTranscribedCues(List<Map<String, dynamic>> rawCues) {
    final clean = <Map<String, dynamic>>[];
    for (final raw in rawCues) {
      final text = sanitizeCueText(raw['text']?.toString() ?? '');
      if (text.isEmpty) continue;
      final start = (raw['start'] as num?)?.toDouble() ?? 0.0;
      var end = (raw['end'] as num?)?.toDouble() ?? (start + 2.0);
      if (end <= start) end = start + 1.5;
      clean.add({'start': start, 'end': end, 'text': text});
    }
    clean.sort((a, b) => (a['start'] as double).compareTo(b['start'] as double));

    final locked = <SubtitleCue>[];
    for (int i = 0; i < clean.length; i++) {
      final start = clean[i]['start'] as double;
      var end = clean[i]['end'] as double;
      if (i + 1 < clean.length) {
        final nextStart = clean[i + 1]['start'] as double;
        if (end > nextStart - 0.03) {
          end = (nextStart - 0.03) > (start + 0.3) ? (nextStart - 0.03) : (start + 0.3);
        }
      }
      locked.add(SubtitleCue(
        index: i + 1,
        start: start,
        end: end,
        startStr: formatSrtTimestamp(start),
        endStr: formatSrtTimestamp(end),
        text: clean[i]['text'] as String,
      ));
    }
    return locked;
  }

  /// Backward-compatible helper converting raw segment maps to `.srt`.
  static String segmentsToSrt(List<dynamic> segments) {
    final maps = segments.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
    final locked = finalizeTranscribedCues(maps);
    final passthrough = {for (final c in locked) '${c.index}': c.text};
    return reconstructSrt(locked, passthrough);
  }

  // ==========================================================================
  // STAGE 2: CONTEXT-AWARE CHUNKING
  // ==========================================================================

  /// Splits cues into token/character-budgeted chunks (optimized for long movies
  /// and large `.srt` files) with surrounding read-only dialogue context.
  static List<SubtitleChunk> chunkCuesByBudget(
    List<SubtitleCue> cues, {
    int maxCues = defaultMaxCuesPerChunk,
    int maxChars = defaultMaxCharsPerChunk,
    int contextWindow = defaultContextWindow,
  }) {
    final chunks = <SubtitleChunk>[];
    int start = 0;

    while (start < cues.length) {
      int end = start;
      int charCount = 0;
      while (end < cues.length && end - start < maxCues) {
        final len = cues[end].text.length + 12;
        if (end > start && charCount + len > maxChars) break;
        charCount += len;
        end++;
      }

      final items = cues.sublist(start, end);
      final beforeStart = math.max(0, start - contextWindow);
      final afterEnd = math.min(cues.length, end + contextWindow);

      final contextBefore = cues
          .sublist(beforeStart, start)
          .map((c) => {'id': '${c.index}', 'text': c.text})
          .toList();
      final contextAfter = cues
          .sublist(end, afterEnd)
          .map((c) => {'id': '${c.index}', 'text': c.text})
          .toList();

      chunks.add(SubtitleChunk(
        items: items,
        contextBefore: contextBefore,
        contextAfter: contextAfter,
      ));
      start = end;
    }

    return chunks;
  }

  // ==========================================================================
  // STAGE 3: TRANSLATION VALIDATION
  // ==========================================================================

  static String _normalizeForComparison(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\p{P}\p{S}]+', unicode: true), ' ')
        .trim();
  }

  static bool hasTranslatableWords(String text) {
    final matches = RegExp(r'\p{L}', unicode: true).allMatches(text);
    return matches.length >= 3;
  }

  /// Validates a single translated cue entry. Returns `(true, cleanedText)` or `(false, reason)`.
  static (bool, String) validateTranslationEntry(
    String originalText,
    dynamic translatedText,
    String sourceLang,
    String targetLang,
  ) {
    if (translatedText is! String) return (false, 'missing');
    final cleaned = sanitizeCueText(translatedText);
    if (cleaned.isEmpty) return (false, 'empty');

    final sourceTranslatable = hasTranslatableWords(originalText);
    if (sourceTranslatable && RegExp(r'^(\.\.\.|n/a|null|undefined|-+)$', caseSensitive: false).hasMatch(cleaned)) {
      return (false, 'placeholder');
    }

    final crossLanguage = targetLang != 'auto' && targetLang != sourceLang;
    if (crossLanguage && sourceTranslatable) {
      if (_normalizeForComparison(originalText) == _normalizeForComparison(cleaned)) {
        return (false, 'untranslated_copy');
      }
      final scriptRx = _scriptRegex[targetLang];
      if (scriptRx != null && !scriptRx.hasMatch(cleaned)) {
        return (false, 'wrong_script');
      }
      if (targetLang == 'si' && _sinhalaDisallowedCharsRegex.hasMatch(cleaned)) {
        return (false, 'foreign_or_latin_leak');
      }
      if (targetLang == 'ta' && _tamilForeignLeakRegex.hasMatch(cleaned)) {
        return (false, 'foreign_script_leak');
      }
    }

    return (true, cleaned);
  }

  /// Validates an entire chunk response: checks 1:1 coverage, rejects missing,
  /// empty, placeholder, untranslated copies, wrong-script text, and degenerate
  /// duplicate translations across distinct source lines.
  static ChunkValidationResult validateChunkTranslations(
    List<SubtitleCue> items,
    Map<String, dynamic>? candidateMap,
    String sourceLang,
    String targetLang,
  ) {
    final accepted = <String, String>{};
    final failedItems = <SubtitleCue>[];
    final reasons = <String, String>{};

    if (candidateMap == null) {
      for (final item in items) {
        failedItems.add(item);
        reasons['${item.index}'] = 'no_response';
      }
      return ChunkValidationResult(accepted: accepted, failedItems: failedItems, reasons: reasons);
    }

    final seenOrigNorms = <String, Set<String>>{};
    final seenItems = <String, List<SubtitleCue>>{};

    for (final item in items) {
      final id = '${item.index}';
      final (ok, valueOrReason) = validateTranslationEntry(
        item.text,
        candidateMap[id],
        sourceLang,
        targetLang,
      );
      if (!ok) {
        failedItems.add(item);
        reasons[id] = valueOrReason;
        continue;
      }
      accepted[id] = valueOrReason;

      if (hasTranslatableWords(item.text)) {
        final normT = _normalizeForComparison(valueOrReason);
        final normO = _normalizeForComparison(item.text);
        seenOrigNorms.putIfAbsent(normT, () => <String>{}).add(normO);
        seenItems.putIfAbsent(normT, () => <SubtitleCue>[]).add(item);
      }
    }

    // Reject degenerate duplication where distinct source lines received identical output
    for (final entry in seenOrigNorms.entries) {
      if (entry.value.length > 1) {
        final dupItems = seenItems[entry.key] ?? const [];
        for (final dup in dupItems) {
          final id = '${dup.index}';
          if (accepted.containsKey(id)) {
            accepted.remove(id);
            failedItems.add(dup);
            reasons[id] = 'duplicate_translation';
          }
        }
      }
    }

    return ChunkValidationResult(accepted: accepted, failedItems: failedItems, reasons: reasons);
  }

  // ==========================================================================
  // STAGE 4: STRICT SRT RECONSTRUCTION
  // ==========================================================================

  /// Reconstructs the final `.srt` strictly preserving original sequence numbers
  /// and exact timestamps (`startStr --> endStr`) without modifying timing.
  static String reconstructSrt(
    List<SubtitleCue> originalCues,
    Map<String, String> translations,
  ) {
    final blocks = <String>[];
    for (final cue in originalCues) {
      final id = '${cue.index}';
      final text = sanitizeCueText(translations[id] ?? cue.text);
      if (text.isEmpty) continue;
      blocks.add('${cue.index}\n${cue.startStr} --> ${cue.endStr}\n$text');
    }
    return blocks.join('\n\n');
  }

  // ==========================================================================
  // DIRECT GROQ CONTEXT-AWARE TRANSLATION PIPELINE (BYOK PARITY WITH WORKER v6)
  // ==========================================================================

  static Map<String, dynamic>? _extractJsonMap(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
        .replaceFirst(RegExp(r'\s*```$'), '')
        .trim();
    try {
      final parsed = jsonDecode(cleaned);
      if (parsed is Map<String, dynamic>) {
        if (parsed['translations'] is Map) {
          return Map<String, dynamic>.from(parsed['translations'] as Map);
        }
        return parsed;
      }
    } catch (_) {
      final first = cleaned.indexOf('{');
      final last = cleaned.lastIndexOf('}');
      if (first != -1 && last > first) {
        try {
          final parsed = jsonDecode(cleaned.substring(first, last + 1));
          if (parsed is Map<String, dynamic>) {
            if (parsed['translations'] is Map) {
              return Map<String, dynamic>.from(parsed['translations'] as Map);
            }
            return parsed;
          }
        } catch (_) {}
      }
    }
    return null;
  }

  static Future<http.Response> _postJsonWithRetry(
    Uri uri,
    Map<String, String> headers,
    String body, {
    int maxAttempts = 3,
  }) async {
    http.Response? lastRes;
    Object? lastErr;
    for (int attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        final res = await http
            .post(uri, headers: headers, body: body)
            .timeout(const Duration(seconds: 60));
        if (res.statusCode >= 200 && res.statusCode < 300) return res;
        lastRes = res;
        if (res.statusCode == 429 || res.statusCode >= 500) {
          final retryAfter = int.tryParse(res.headers['retry-after'] ?? '');
          final delayMs = (retryAfter != null && retryAfter > 0)
              ? math.min(retryAfter * 1000, 6000)
              : math.min(800 * (1 << attempt), 4000);
          if (attempt + 1 < maxAttempts) {
            await Future<void>.delayed(Duration(milliseconds: delayMs));
            continue;
          }
        }
        return res;
      } catch (e) {
        lastErr = e;
        if (attempt + 1 < maxAttempts) {
          await Future<void>.delayed(Duration(milliseconds: math.min(700 * (1 << attempt), 3500)));
        }
      }
    }
    if (lastRes != null) return lastRes;
    throw Exception('Translation request failed: $lastErr');
  }

  static Future<ChunkValidationResult> _translateBatchDirectGroq(
    List<SubtitleCue> items,
    List<Map<String, String>> contextBefore,
    List<Map<String, String>> contextAfter,
    String sourceLang,
    String targetLang,
    String apiKey,
    int startModelIdx,
    bool isRetry,
  ) async {
    final targetDesc = _translationTargetNames[targetLang] ?? targetLang;
    final sourceDesc = (sourceLang.isNotEmpty && sourceLang != 'auto')
        ? (_translationTargetNames[sourceLang] ?? sourceLang)
        : 'the original spoken language';

    final systemLines = [
      'You are an award-winning movie subtitle translator translating from $sourceDesc into $targetDesc.',
      'Guidelines:',
      '1. Read `context_before` and `context_after` to understand the ongoing conversation, tone, speaker intent, and cross-line sentences.',
      '2. Translate ONLY the entries inside `translate`. NEVER include `context_before` or `context_after` in your output.',
      '3. Produce natural, idiomatic, conversational dialogue — NEVER literal word-for-word translation.',
      '4. Preserve meaning, emotional tone, speaker intent, and concise subtitle readability.',
      '5. Every ID in `translate` MUST appear in `translations` with a non-empty translation in proper target Unicode script.',
      '6. NEVER copy untranslated source text, NEVER skip an ID, and NEVER duplicate one line across distinct entries.',
      '7. Return ONLY valid JSON matching: {"translations": {"<id>": "<translated text>"}}',
    ];
    if (targetLang == 'si') {
      systemLines.addAll([
        'SRI LANKAN SPOKEN SINHALA (කටවහර) STRICT RULES — MANDATORY:',
        '- Write ONLY in natural, everyday Spoken Sinhala (කටවහර). NEVER drift into formal/book Sinhala (ලිඛිත භාෂාව).',
        '- STRICTLY BAN formal words: "කිසිවක්", "නමුත්", "ඉතා", "අලස", "සත්‍යයම", "ඔහු", "ඇය", "ඔවුන්". Use casual spoken words: "මුකුත්", "ඒත්", "හරිම/මාර", "කම්මැලියි", "ඇත්තටම", "එයා", "ඒගොල්ලො".',
        '- Match characters\' emotions naturally (මචං, බං, අනේ, යමන්, හරි හරි where appropriate).',
        '- Use ONLY Sinhala Unicode characters and English punctuation. NEVER output Korean Hangul or any foreign script!',
        '- Examples: "Nothing at all." -> "මුකුත්ම නෑ.", "Let\'s go to bed." -> "යමන් නිදාගන්න.", "Dude, I can explain." -> "මචං, මට පැහැදිලි කරන්න පුළුවන්.", "I\'m very lazy, the truth." -> "මට නම් මාර කම්මැලියි ඇත්තටම."',
      ]);
    }
    if (isRetry) {
      systemLines.add(
        targetLang == 'si'
            ? 'IMPORTANT RETRY: Translate strictly into pure Sinhala Unicode script only. Do NOT include any English, Singlish, Tamil, Vietnamese, or Korean characters.'
            : 'IMPORTANT RETRY: Previous attempt had missing, untranslated, duplicated, or wrong-script lines. Double-check every key.',
      );
    }

    final userPayload = jsonEncode({
      'context_before': contextBefore,
      'translate': {for (final c in items) '${c.index}': c.text},
      'context_after': contextAfter,
    });

    ChunkValidationResult best = ChunkValidationResult(
      accepted: const {},
      failedItems: items,
      reasons: {for (final i in items) '${i.index}': 'no_response'},
    );

    for (int offset = 0; offset < groqTranslationModels.length; offset++) {
      final model = groqTranslationModels[(startModelIdx + offset) % groqTranslationModels.length];
      try {
        final res = await _postJsonWithRetry(
          Uri.parse(groqChatEndpoint),
          {
            'Authorization': 'Bearer $apiKey',
            'Content-Type': 'application/json',
          },
          jsonEncode({
            'model': model,
            'temperature': isRetry ? 0.25 : 0.4,
            'top_p': isRetry ? 0.85 : 0.9,
            'response_format': {'type': 'json_object'},
            'messages': [
              {'role': 'system', 'content': systemLines.join('\n')},
              {'role': 'user', 'content': userPayload},
            ],
          }),
        );
        if (res.statusCode < 200 || res.statusCode >= 300) continue;
        final decoded = jsonDecode(utf8.decode(res.bodyBytes));
        final content = decoded['choices']?[0]?['message']?['content']?.toString();
        if (content == null || content.isEmpty) continue;
        final mapped = _extractJsonMap(content);
        final result = validateChunkTranslations(items, mapped, sourceLang, targetLang);
        if (result.accepted.length > best.accepted.length) {
          best = result;
        }
        if (result.failedItems.isEmpty) return result;
      } catch (_) {}
    }

    return best;
  }

  static Future<Map<String, String>> _translateCuesDirectGroqPipeline(
    List<SubtitleCue> cues,
    String sourceLang,
    String targetLang,
    String apiKey, {
    void Function(String status)? onStatus,
  }) async {
    final translations = <String, String>{};
    if (cues.isEmpty) return translations;

    // Same-language / auto passthrough
    if (targetLang == 'auto' || (sourceLang != 'auto' && targetLang == sourceLang)) {
      for (final c in cues) {
        translations['${c.index}'] = c.text;
      }
      return translations;
    }

    final chunks = chunkCuesByBudget(cues);
    final posByIndex = <int, int>{
      for (int i = 0; i < cues.length; i++) cues[i].index: i,
    };

    for (int cIdx = 0; cIdx < chunks.length; cIdx++) {
      final chunk = chunks[cIdx];
      onStatus?.call('Translating chunk ${cIdx + 1}/${chunks.length} to ${targetLang.toUpperCase()}...');

      final initial = await _translateBatchDirectGroq(
        chunk.items,
        chunk.contextBefore,
        chunk.contextAfter,
        sourceLang,
        targetLang,
        apiKey,
        0,
        false,
      );
      translations.addAll(initial.accepted);

      var pending = initial.failedItems;
      for (int retryRound = 1; retryRound <= 2 && pending.isNotEmpty; retryRound++) {
        onStatus?.call('Validating & retrying ${pending.length} lines (pass $retryRound)...');
        final stillFailed = <SubtitleCue>[];

        for (int i = 0; i < pending.length; i += retrySubchunkSize) {
          final subEnd = math.min(i + retrySubchunkSize, pending.length);
          final subItems = pending.sublist(i, subEnd);
          final firstPos = posByIndex[subItems.first.index] ?? 0;
          final lastPos = posByIndex[subItems.last.index] ?? firstPos;

          final ctxBefore = cues
              .sublist(math.max(0, firstPos - defaultContextWindow), firstPos)
              .map((c) => {'id': '${c.index}', 'text': c.text})
              .toList();
          final ctxAfter = cues
              .sublist(lastPos + 1, math.min(cues.length, lastPos + 1 + defaultContextWindow))
              .map((c) => {'id': '${c.index}', 'text': c.text})
              .toList();

          final retryRes = await _translateBatchDirectGroq(
            subItems,
            ctxBefore,
            ctxAfter,
            sourceLang,
            targetLang,
            apiKey,
            retryRound,
            true,
          );
          translations.addAll(retryRes.accepted);
          stillFailed.addAll(retryRes.failedItems);
        }
        pending = stillFailed;
      }
    }

    final untranslated = cues.where((c) => !translations.containsKey('${c.index}')).length;
    if (cues.isNotEmpty && untranslated > (cues.length ~/ 2)) {
      throw Exception(
        'Translation validation failed: $untranslated of ${cues.length} subtitle entries could not be validly translated to ${targetLang.toUpperCase()}.',
      );
    }

    return translations;
  }

  /// Finds the local FFmpeg executable on Desktop so huge 4K videos can be
  /// compressed into tiny ~32 kbps mono speech MP3s before AI transcription.
  static Future<String?> _findDesktopFfmpeg() async {
    if (Platform.isAndroid || Platform.isIOS) return null;
    final exe = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
    try {
      final supportDir = await getApplicationSupportDirectory();
      final bundled = File(p.join(supportDir.path, 'bin', exe));
      if (await bundled.exists()) return bundled.path;
    } catch (_) {}

    try {
      final res = await Process.run(Platform.isWindows ? 'where' : 'which', ['ffmpeg']);
      if (res.exitCode == 0) {
        final first = res.stdout.toString().trim().split(RegExp(r'\r?\n')).first.trim();
        if (first.isNotEmpty && File(first).existsSync()) return first;
      }
    } catch (_) {}
    return null;
  }

  static String friendlyLanguageName(String? code) {
    final norm = normalizeLangCode(code ?? '');
    if (norm == 'auto') return 'Auto-Detect';
    for (final entry in supportedLanguages) {
      if (entry.$1 == norm) return entry.$2;
    }
    const extra = {
      'zh': 'Chinese',
      'pt': 'Portuguese',
      'ru': 'Russian',
      'it': 'Italian',
      'tr': 'Turkish',
      'id': 'Indonesian',
      'ur': 'Urdu',
      'ml': 'Malayalam',
      'te': 'Telugu',
      'bn': 'Bengali',
      'da': 'Danish',
      'fa': 'Persian',
      'he': 'Hebrew',
      'th': 'Thai',
      'hr': 'Croatian',
      'nl': 'Dutch',
      'pl': 'Polish',
      'sv': 'Swedish',
      'vi': 'Vietnamese',
      'uk': 'Ukrainian',
      'cs': 'Czech',
      'ro': 'Romanian',
      'el': 'Greek',
      'hu': 'Hungarian',
      'fi': 'Finnish',
      'no': 'Norwegian',
      'ms': 'Malay',
      'fil': 'Filipino',
    };
    return extra[norm] ?? norm.toUpperCase();
  }

  /// Extracts original `.vtt` / `.srt` subtitle tracks directly from a webpage's HTML
  /// (catches mirror domains like `xhaccess.com` where `yt-dlp` falls back to `[generic]`).
  static List<SubtitleTrack> parseHtmlSubtitles(String html) {
    final normalizedHtml = html.replaceAll(r'\/', '/');
    final rx = RegExp(
      r'''https?://[^\s"'<>\\]+\.(?:vtt|srt)(?:\.[^\s"'<>\\/?#]+)?(?:\?[^\s"'<>\\]*)?''',
      caseSensitive: false,
    );
    final foundByCode = <String, SubtitleTrack>{};
    int unknownIdx = 1;

    for (final m in rx.allMatches(normalizedHtml)) {
      final url = m.group(0)!.trim();
      final lower = url.toLowerCase();
      // Skip thumbnail sprite VTTs (e.g., thumbnails.vtt, storyboard.vtt, preview.vtt)
      if (lower.contains('thumb') && lower.contains('sprite')) continue;
      if (lower.contains('storyboard') || lower.contains('preview.vtt') || lower.contains('bif.vtt')) {
        continue;
      }

      String? code;
      // Pattern 1: xHamster / xhaccess style `sw_en_1.vtt` or `sub_en.vtt`
      final swMatch = RegExp(r'(?:^|[/_\-.])(?:sw|sub|subs|cc|caption)[_\-]([a-z]{2,3})(?:[_\-.]|$)', caseSensitive: false)
          .firstMatch(url);
      if (swMatch != null) {
        code = normalizeLangCode(swMatch.group(1)!);
      }
      // Pattern 2: filename like `/en.vtt`, `/en-US.vtt`, `/video.si.srt`
      if (code == null || code == 'auto') {
        final fileMatch = RegExp(r'[/_.\-]([a-z]{2})(?:[-_][a-z]{2})?\.(?:vtt|srt)', caseSensitive: false)
            .firstMatch(url);
        if (fileMatch != null) {
          code = normalizeLangCode(fileMatch.group(1)!);
        }
      }
      if (code == null || code.isEmpty || code == 'auto' || code.length > 5) {
        code = 'sub$unknownIdx';
        unknownIdx++;
      }

      if (!foundByCode.containsKey(code)) {
        final label = code.startsWith('sub') ? 'Subtitle $code' : friendlyLanguageName(code);
        foundByCode[code] = SubtitleTrack(
          code: code,
          name: label,
          isAuto: false,
          url: url,
        );
      }
    }

    final list = foundByCode.values.toList();
    // Sort English, Sinhala, Tamil first, then alphabetically
    int priority(SubtitleTrack t) {
      if (t.code == 'en') return 0;
      if (t.code == 'si') return 1;
      if (t.code == 'ta') return 2;
      return 10;
    }

    list.sort((a, b) {
      final pCmp = priority(a).compareTo(priority(b));
      if (pCmp != 0) return pCmp;
      return a.name.compareTo(b.name);
    });
    return list;
  }

  /// Fetches the webpage HTML and scans for embedded `.vtt` / `.srt` subtitle tracks.
  static Future<List<SubtitleTrack>> discoverHtmlSubtitles(
    String pageUrl, {
    String? userAgent,
  }) async {
    final uri = Uri.tryParse(pageUrl.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return const [];
    try {
      final res = await http
          .get(
            uri,
            headers: {
              'User-Agent': (userAgent != null && userAgent.isNotEmpty)
                  ? userAgent
                  : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
              'Accept': 'text/html,application/xhtml+xml,*/*;q=0.8',
            },
          )
          .timeout(const Duration(seconds: 9));
      if (res.statusCode < 200 || res.statusCode >= 300) return const [];
      final html = utf8.decode(res.bodyBytes, allowMalformed: true);
      return parseHtmlSubtitles(html);
    } catch (_) {
      return const [];
    }
  }

  /// Converts a WebVTT (`.vtt`) string into clean, standard `.srt` format while
  /// preserving exact cue timestamps (`HH:MM:SS,mmm --> HH:MM:SS,mmm`).
  static String convertVttToSrt(String vttText) {
    final cleaned = vttText
        .replaceFirst('\uFEFF', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final lines = cleaned.split('\n');
    final blocks = <String>[];
    int seq = 1;
    int i = 0;

    String normTs(String raw) {
      final s = raw.trim().replaceAll('.', ',');
      final parts = s.split(':');
      if (parts.length == 2) {
        return '00:${parts[0].padLeft(2, '0')}:${parts[1]}';
      }
      if (parts.length == 3) {
        return '${parts[0].padLeft(2, '0')}:${parts[1].padLeft(2, '0')}:${parts[2]}';
      }
      return s;
    }

    while (i < lines.length) {
      final line = lines[i].trim();
      if (line.contains('-->')) {
        final parts = line.split('-->');
        if (parts.length >= 2) {
          final startStr = normTs(parts[0].trim());
          final endStr = normTs(parts[1].trim().split(RegExp(r'\s+')).first);
          final textLines = <String>[];
          i++;
          while (i < lines.length && lines[i].trim().isNotEmpty) {
            final cleanLine = lines[i]
                .replaceAll(RegExp(r'<[^>]+>'), '')
                .trim();
            if (cleanLine.isNotEmpty) textLines.add(cleanLine);
            i++;
          }
          if (textLines.isNotEmpty) {
            blocks.add('$seq\n$startStr --> $endStr\n${textLines.join('\n')}');
            seq++;
          }
          continue;
        }
      }
      i++;
    }
    return blocks.join('\n\n');
  }

  /// Downloads a direct `.vtt` or `.srt` subtitle URL and writes a clean UTF-8 BOM `.srt` file.
  static Future<String> downloadDirectSubtitleToSrt({
    required String subtitleUrl,
    required String outPath,
    String? referer,
    String? userAgent,
  }) async {
    final uri = Uri.parse(subtitleUrl);
    final headers = <String, String>{
      'User-Agent': (userAgent != null && userAgent.isNotEmpty)
          ? userAgent
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0.0.0 Safari/537.36',
    };
    if (referer != null && referer.isNotEmpty) {
      headers['Referer'] = referer;
    }
    final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 25));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Subtitle download failed (HTTP ${res.statusCode})');
    }
    final raw = utf8.decode(res.bodyBytes, allowMalformed: true).replaceFirst('\uFEFF', '').trim();
    if (raw.isEmpty) {
      throw Exception('Downloaded subtitle file was empty.');
    }
    final isVtt = raw.startsWith('WEBVTT') || subtitleUrl.toLowerCase().contains('.vtt');
    final srt = isVtt ? convertVttToSrt(raw) : raw;
    if (srt.trim().isEmpty) {
      throw Exception('Subtitle file contained no valid cues.');
    }
    final outFile = File(outPath);
    if (!await outFile.parent.exists()) {
      await outFile.parent.create(recursive: true);
    }
    await outFile.writeAsString('\uFEFF${srt.trim()}\n', encoding: utf8);
    return outPath;
  }

  /// Translates an EXISTING `.srt` subtitle string directly into [targetLang]
  /// using the 4-stage context-aware pipeline (Worker v6 `srt_text` endpoint or
  /// direct Groq BYOK), preserving 100% of original timestamps & sequence numbers.
  static Future<String> translateSrtContent({
    required String srtContent,
    required String targetLang,
    String sourceLang = 'auto',
    String groqApiKey = '',
    String cloudflareWorkerUrl = '',
    void Function(String status)? onStatus,
  }) async {
    final normTarget = normalizeLangCode(targetLang);
    final normSource = normalizeLangCode(sourceLang);
    final cues = parseSrt(srtContent);
    if (cues.isEmpty) {
      throw Exception('Original subtitle file contains no valid cues.');
    }
    if (normTarget == 'auto' || (normSource != 'auto' && normTarget == normSource)) {
      return reconstructSrt(cues, {for (final c in cues) '${c.index}': c.text});
    }

    final trimmedKey = groqApiKey.trim();
    final trimmedWorker = cloudflareWorkerUrl.trim();
    final effectiveWorker = (trimmedWorker.isEmpty && trimmedKey.isEmpty)
        ? defaultCloudflareWorkerUrl
        : trimmedWorker;

    if (effectiveWorker.isEmpty && trimmedKey.isEmpty) {
      throw Exception('AI Subtitles not configured. Add a Groq API key or Cloudflare Worker URL in Settings.');
    }

    // Direct Groq BYOK path
    if (effectiveWorker.isEmpty && trimmedKey.isNotEmpty) {
      final translated = await _translateCuesDirectGroqPipeline(
        cues,
        normSource,
        normTarget,
        trimmedKey,
        onStatus: onStatus,
      );
      return reconstructSrt(cues, translated);
    }

    // Cloudflare Worker v6 `srt_text` path:
    // Batch into <=240 cues per HTTP call so even 1,500-cue full movies stay safely
    // under Cloudflare Workers' per-request subrequest cap!
    const maxCuesPerWorkerCall = 240;
    final totalBatches = (cues.length / maxCuesPerWorkerCall).ceil();
    final translatedBlocks = <String>[];
    final uri = Uri.parse(effectiveWorker);

    for (int b = 0; b < totalBatches; b++) {
      final start = b * maxCuesPerWorkerCall;
      final end = math.min(start + maxCuesPerWorkerCall, cues.length);
      final slice = cues.sublist(start, end);
      final sliceSrt = reconstructSrt(slice, {for (final c in slice) '${c.index}': c.text});

      onStatus?.call(
        totalBatches == 1
            ? 'Translating original subtitle to ${normTarget.toUpperCase()}...'
            : 'Translating subtitle part ${b + 1}/$totalBatches to ${normTarget.toUpperCase()}...',
      );

      final res = await _postJsonWithRetry(
        uri,
        {'Content-Type': 'application/json'},
        jsonEncode({
          'srt_text': sliceSrt,
          'source_language': normSource,
          'target_language': normTarget,
        }),
        maxAttempts: 2,
      );
      final body = utf8.decode(res.bodyBytes, allowMalformed: true).replaceFirst('\uFEFF', '').trim();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        String detail = body;
        try {
          final errJson = jsonDecode(body);
          if (errJson is Map && errJson['error'] != null) {
            detail = errJson['error'].toString();
          }
        } catch (_) {}
        throw Exception('Subtitle translation failed (HTTP ${res.statusCode}): $detail');
      }
      if (body.isNotEmpty) {
        translatedBlocks.add(body);
      }
    }

    return translatedBlocks.join('\n\n').trim();
  }

  /// Generates a synced, context-translated, validated, UTF-8 BOM `.srt` subtitle
  /// file next to [mediaPath] and returns the saved `.srt` path.
  static Future<String> generateSubtitlesForFile({
    required String mediaPath,
    String groqApiKey = '',
    String cloudflareWorkerUrl = '',
    String language = 'auto',
    String sourceLanguage = 'auto',
    void Function(String status)? onStatus,
  }) async {
    final trimmedKey = groqApiKey.trim();
    final trimmedWorker = cloudflareWorkerUrl.trim();
    final effectiveWorker = (trimmedWorker.isEmpty && trimmedKey.isEmpty)
        ? defaultCloudflareWorkerUrl
        : trimmedWorker;
    if (effectiveWorker.isEmpty && trimmedKey.isEmpty) {
      throw Exception(
        'AI Subtitles not configured yet. Add a free Groq API Key (console.groq.com) or Cloudflare Worker URL in Settings.',
      );
    }

    final targetLang = normalizeLangCode(language);
    final srcLang = normalizeLangCode(sourceLanguage);
    final sourceFile = File(mediaPath);
    if (!await sourceFile.exists()) {
      throw Exception('Media file not found on disk.');
    }

    File uploadFile = sourceFile;
    File? tempAudioFile;

    try {
      final sourceSize = await sourceFile.length();
      final ext = p.extension(mediaPath).toLowerCase();
      final isAudioOnly = ext == '.mp3' || ext == '.m4a' || ext == '.ogg' || ext == '.wav' || ext == '.flac';

      if (!isAudioOnly || sourceSize > maxUploadBytes) {
        final tmpDir = await getTemporaryDirectory();
        if (Platform.isAndroid) {
          final candidateTmp = File(p.join(
            tmpDir.path,
            'velograb_sub_${DateTime.now().millisecondsSinceEpoch}.m4a',
          ));
          onStatus?.call('Extracting audio track...');
          try {
            final extracted = await _androidChannel.invokeMethod<String>('extractCompactAudio', {
              'inputPath': mediaPath,
              'outputPath': candidateTmp.path,
            });
            if (extracted != null &&
                extracted.isNotEmpty &&
                await candidateTmp.exists() &&
                await candidateTmp.length() > 0) {
              tempAudioFile = candidateTmp;
              uploadFile = candidateTmp;
            }
          } catch (_) {}
        } else if (!Platform.isIOS) {
          final candidateTmp = File(p.join(
            tmpDir.path,
            'velograb_sub_${DateTime.now().millisecondsSinceEpoch}.mp3',
          ));
          final ffmpeg = await _findDesktopFfmpeg();
          if (ffmpeg != null) {
            onStatus?.call('Extracting compact speech audio...');
            final res = await Process.run(ffmpeg, [
              '-y',
              '-i',
              mediaPath,
              '-vn',
              '-ac',
              '1',
              '-ar',
              '16000',
              '-b:a',
              '32k',
              candidateTmp.path,
            ]);
            if (res.exitCode == 0 && await candidateTmp.exists() && await candidateTmp.length() > 0) {
              tempAudioFile = candidateTmp;
              uploadFile = candidateTmp;
            }
          }
        }
      }

      final uploadSize = await uploadFile.length();
      if (uploadSize > maxUploadBytes) {
        throw Exception(
          'Audio/video file is ${(uploadSize / (1024 * 1024)).toStringAsFixed(1)} MB (max 24 MB for cloud Whisper). '
          '${Platform.isAndroid ? 'For large videos on Android, download the MP3 track or use VeloGrab Desktop (auto-compresses with FFmpeg).' : 'Install FFmpeg in Settings to auto-compress large videos.'}',
        );
      }

      final useWorker = effectiveWorker.isNotEmpty;
      final endpoint = useWorker ? effectiveWorker : groqEndpoint;
      final uri = Uri.tryParse(endpoint);
      if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
        throw Exception('Invalid AI Subtitle endpoint URL.');
      }

      onStatus?.call(
        targetLang == 'auto'
            ? (useWorker ? 'Transcribing via VeloGrab AI...' : 'Transcribing via Groq Whisper...')
            : 'Transcribing & translating to ${targetLang.toUpperCase()}...',
      );

      final req = http.MultipartRequest('POST', uri);
      if (useWorker) {
        req.fields['source_language'] = srcLang;
        req.fields['target_language'] = targetLang;
        req.fields['language'] = targetLang;
      } else {
        req.headers['Authorization'] = 'Bearer $trimmedKey';
        req.fields['model'] = 'whisper-large-v3';
        req.fields['response_format'] = 'verbose_json';
        req.fields['timestamp_granularities[]'] = 'word';
        req.fields['temperature'] = '0';
      }

      req.files.add(await http.MultipartFile.fromPath(
        'file',
        uploadFile.path,
        filename: p.basename(uploadFile.path),
      ));

      final streamed = await req.send().timeout(const Duration(minutes: 5));
      final bodyBytes = await streamed.stream.toBytes();
      final body = utf8.decode(bodyBytes, allowMalformed: true);

      if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
        String detail = body.trim();
        try {
          final parsedErr = jsonDecode(body);
          if (parsedErr is Map && parsedErr['error'] is Map) {
            detail = parsedErr['error']['message']?.toString() ?? detail;
          } else if (parsedErr is Map && parsedErr['error'] != null) {
            detail = parsedErr['error'].toString();
          }
        } catch (_) {}
        throw Exception('AI transcription failed (HTTP ${streamed.statusCode}): $detail');
      }

      onStatus?.call('Reconstructing .srt subtitle file...');
      String srtContent;
      final trimmedBody = body.replaceFirst('\uFEFF', '').trim();
      if (trimmedBody.startsWith('{')) {
        final decoded = jsonDecode(trimmedBody);
        if (decoded is Map<String, dynamic>) {
          if (decoded['srt'] is String && (decoded['srt'] as String).trim().isNotEmpty) {
            srtContent = (decoded['srt'] as String).replaceFirst('\uFEFF', '').trim();
          } else {
            final detectedLang = normalizeLangCode(decoded['language']?.toString() ?? srcLang);
            var rawCues = buildTimedCues(decoded);
            if (rawCues.isEmpty && decoded['text'] is String && (decoded['text'] as String).trim().isNotEmpty) {
              rawCues = [
                {'start': 0.0, 'end': 10.0, 'text': (decoded['text'] as String).trim()}
              ];
            }
            if (rawCues.isEmpty) {
              throw Exception('Whisper returned no speech segments for this file.');
            }
            // Stage 1 lock-in: immutable timestamps & 1..N sequence numbers
            final lockedCues = finalizeTranscribedCues(rawCues);
            // Stage 2 & 3: context-aware chunked translation + validation + targeted retries
            final translatedMap = !useWorker
                ? await _translateCuesDirectGroqPipeline(
                    lockedCues,
                    detectedLang,
                    targetLang,
                    trimmedKey,
                    onStatus: onStatus,
                  )
                : {for (final c in lockedCues) '${c.index}': c.text};
            // Stage 4: strict SRT reconstruction preserving original timestamps
            srtContent = reconstructSrt(lockedCues, translatedMap);
          }
        } else {
          throw Exception('Unexpected JSON response from AI subtitle service.');
        }
      } else {
        srtContent = trimmedBody;
      }

      if (srtContent.isEmpty) {
        throw Exception('No speech detected in this media file.');
      }

      // Write UTF-8 WITH BOM (\uFEFF) so Windows Media Player, VLC, MX Player, and Notepad
      // render Sinhala (සිංහල) and Tamil (தமிழ்) Unicode fonts cleanly without mojibake!
      final dir = p.dirname(mediaPath);
      final base = p.basenameWithoutExtension(mediaPath);
      final langSuffix = targetLang != 'auto' ? '.$targetLang' : '.ai';
      final outPath = p.join(dir, '$base$langSuffix.srt');
      await File(outPath).writeAsString('\uFEFF$srtContent\n', encoding: utf8);
      return outPath;
    } finally {
      if (tempAudioFile != null) {
        try {
          if (await tempAudioFile.exists()) await tempAudioFile.delete();
        } catch (_) {}
      }
    }
  }
}
