import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Generates accurate, word-timed, auto-translated .srt subtitles for any local
/// video/audio file using either the built-in free Cloudflare Worker or direct
/// Groq Whisper Large v3 + Llama 3.3 70B translation.
class SubtitleAiService {
  static const MethodChannel _androidChannel = MethodChannel('com.tharusha.mediadownloader/ytdlp');
  static const int maxUploadBytes = 24 * 1024 * 1024; // 24 MB (Groq limit is 25 MB)
  static const String groqEndpoint = 'https://api.groq.com/openai/v1/audio/transcriptions';
  static const String groqChatEndpoint = 'https://api.groq.com/openai/v1/chat/completions';
  static const String defaultCloudflareWorkerUrl =
      'https://velograb-ai-subtitles.tharushaakasha22.workers.dev';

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
    'en': 'English',
    'si': 'Sinhala (proper Sinhala Unicode script — සිංහල, never Romanized Singlish)',
    'ta': 'Tamil (proper Tamil Unicode script — தமிழ்)',
    'hi': 'Hindi (Devanagari Unicode script)',
    'es': 'Spanish',
    'fr': 'French',
    'de': 'German',
    'ja': 'Japanese',
    'ko': 'Korean',
    'ar': 'Arabic',
  };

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
        if (noSpeech > 0.78) continue;
        final start = (raw['start'] as num?)?.toDouble() ?? 0.0;
        var end = (raw['end'] as num?)?.toDouble() ?? (start + 2.0);
        if (end <= start) end = start + 1.5;
        fallback.add({'start': start, 'end': end, 'text': text});
      }
    }
    return fallback;
  }

  /// Converts timed cues / Whisper `verbose_json` segments into standard `.srt` text
  /// with overlap protection.
  static String segmentsToSrt(List<dynamic> segments) {
    final clean = <Map<String, dynamic>>[];
    for (final raw in segments) {
      if (raw is! Map) continue;
      final text = (raw['text']?.toString() ?? '').trim();
      if (text.isEmpty) continue;
      final start = (raw['start'] as num?)?.toDouble() ?? 0.0;
      var end = (raw['end'] as num?)?.toDouble() ?? (start + 2.0);
      if (end <= start) end = start + 1.5;
      clean.add({'start': start, 'end': end, 'text': text});
    }

    final buf = StringBuffer();
    for (int i = 0; i < clean.length; i++) {
      final start = clean[i]['start'] as double;
      var end = clean[i]['end'] as double;
      if (i + 1 < clean.length) {
        final nextStart = clean[i + 1]['start'] as double;
        if (end > nextStart - 0.04) {
          end = (nextStart - 0.04) > (start + 0.3) ? (nextStart - 0.04) : (start + 0.3);
        }
      }
      buf.writeln(i + 1);
      buf.writeln('${formatSrtTimestamp(start)} --> ${formatSrtTimestamp(end)}');
      buf.writeln(clean[i]['text']);
      buf.writeln();
    }
    return buf.toString().trim();
  }

  static Future<List<Map<String, dynamic>>> _translateCuesDirectGroq(
    List<Map<String, dynamic>> cues,
    String targetLang,
    String detectedLang,
    String apiKey,
  ) async {
    if (cues.isEmpty || apiKey.isEmpty) return cues;
    final targetName = _translationTargetNames[targetLang] ?? targetLang;
    final isCleanupOnly = targetLang == detectedLang;
    const batchSize = 35;
    final out = cues.map((c) => Map<String, dynamic>.from(c)).toList();

    for (int offset = 0; offset < cues.length; offset += batchSize) {
      final end = (offset + batchSize < cues.length) ? offset + batchSize : cues.length;
      final payload = <String, String>{};
      for (int i = offset; i < end; i++) {
        payload['${i - offset}'] = cues[i]['text'] as String;
      }

      final systemPrompt = isCleanupOnly
          ? 'You are a professional subtitle editor. Fix broken Unicode characters, spelling, and punctuation in these $targetName subtitle lines while keeping the exact meaning and concise subtitle length. Return ONLY a JSON object with the exact same numeric string keys ("0", "1", ...).'
          : 'You are a professional movie subtitle translator. Translate every subtitle line naturally and accurately into $targetName. Keep each line concise for on-screen subtitles. NEVER merge or skip keys. Return ONLY a JSON object mapping the exact same numeric string keys ("0", "1", ...) to translated strings.';

      for (final model in const ['openai/gpt-oss-120b', 'qwen/qwen3.8-27b', 'openai/gpt-oss-20b']) {
        try {
          final res = await http
              .post(
                Uri.parse(groqChatEndpoint),
                headers: {
                  'Authorization': 'Bearer $apiKey',
                  'Content-Type': 'application/json',
                },
                body: jsonEncode({
                  'model': model,
                  'temperature': 0.15,
                  'response_format': {'type': 'json_object'},
                  'messages': [
                    {'role': 'system', 'content': systemPrompt},
                    {'role': 'user', 'content': 'Return valid JSON with exact same keys:\n${jsonEncode(payload)}'},
                  ],
                }),
              )
              .timeout(const Duration(seconds: 60));

          if (res.statusCode < 200 || res.statusCode >= 300) continue;
          final decoded = jsonDecode(utf8.decode(res.bodyBytes));
          final content = decoded['choices']?[0]?['message']?['content']?.toString();
          if (content == null || content.isEmpty) continue;
          final mapped = jsonDecode(content);
          if (mapped is Map) {
            for (int i = offset; i < end; i++) {
              final v = mapped['${i - offset}'];
              if (v is String && v.trim().isNotEmpty) {
                out[i]['text'] = v.trim();
              }
            }
            break;
          }
        } catch (_) {}
      }
    }

    return out;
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
    };
    return extra[norm] ?? norm.toUpperCase();
  }

  /// Generates a synced, UTF-8 BOM `.srt` subtitle file next to [mediaPath]
  /// (with automatic translation into [language] when requested) and returns the saved `.srt` path.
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

      // Compress large/video files into a compact 16kHz mono 32kbps speech MP3 on BOTH Desktop & Android
      // so even 500 MB 1080p videos fit easily under Groq's 25 MB upload limit!
      if (!isAudioOnly || sourceSize > maxUploadBytes) {
        final tmpDir = await getTemporaryDirectory();
        if (Platform.isAndroid) {
          // Use Android native MediaExtractor + MediaMuxer to strip video -> tiny .m4a audio in <0.5s!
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
        // Never force targetLang as Whisper's input language — auto-detect spoken language first!
      }

      req.files.add(await http.MultipartFile.fromPath(
        'file',
        uploadFile.path,
        filename: p.basename(uploadFile.path),
      ));

      final streamed = await req.send().timeout(const Duration(minutes: 3));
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

      onStatus?.call('Formatting .srt subtitle file...');
      String srtContent;
      final trimmedBody = body.replaceFirst('\uFEFF', '').trim();
      if (trimmedBody.startsWith('{')) {
        final decoded = jsonDecode(trimmedBody);
        if (decoded is Map<String, dynamic>) {
          if (decoded['srt'] is String && (decoded['srt'] as String).trim().isNotEmpty) {
            srtContent = (decoded['srt'] as String).replaceFirst('\uFEFF', '').trim();
          } else {
            final detectedLang = normalizeLangCode(decoded['language']?.toString() ?? '');
            var cues = buildTimedCues(decoded);
            if (cues.isEmpty && decoded['text'] is String && (decoded['text'] as String).trim().isNotEmpty) {
              cues = [
                {'start': 0.0, 'end': 10.0, 'text': (decoded['text'] as String).trim()}
              ];
            }
            if (cues.isEmpty) {
              throw Exception('Whisper returned no speech segments for this file.');
            }
            if (!useWorker &&
                targetLang != 'auto' &&
                (targetLang != detectedLang || targetLang == 'si' || targetLang == 'ta')) {
              onStatus?.call('Translating subtitles to ${targetLang.toUpperCase()}...');
              cues = await _translateCuesDirectGroq(cues, targetLang, detectedLang, trimmedKey);
            }
            srtContent = segmentsToSrt(cues);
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
