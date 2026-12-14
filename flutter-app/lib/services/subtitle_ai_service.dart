import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Generates accurate timestamped .srt subtitles for any local video/audio file
/// using either a free Cloudflare Worker endpoint or direct Groq Whisper API
/// (`whisper-large-v3-turbo`).
class SubtitleAiService {
  static const int maxUploadBytes = 24 * 1024 * 1024; // 24 MB (Groq limit is 25 MB)
  static const String groqEndpoint = 'https://api.groq.com/openai/v1/audio/transcriptions';
  static const String defaultCloudflareWorkerUrl =
      'https://velograb-ai-subtitles.tharushaakasha22.workers.dev';

  static const List<(String, String)> supportedLanguages = [
    ('auto', 'Auto-Detect'),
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

  /// Converts Whisper `verbose_json` segments into standard UTF-8 `.srt` subtitle text.
  static String segmentsToSrt(List<dynamic> segments) {
    final buf = StringBuffer();
    int idx = 1;
    for (final raw in segments) {
      if (raw is! Map) continue;
      final text = (raw['text']?.toString() ?? '').trim();
      if (text.isEmpty) continue;
      final start = (raw['start'] as num?)?.toDouble() ?? 0.0;
      var end = (raw['end'] as num?)?.toDouble() ?? (start + 2.0);
      if (end <= start) end = start + 1.5;

      buf.writeln(idx);
      buf.writeln('${formatSrtTimestamp(start)} --> ${formatSrtTimestamp(end)}');
      buf.writeln(text);
      buf.writeln();
      idx++;
    }
    return buf.toString().trim();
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

  /// Generates a synced `.srt` subtitle file next to [mediaPath] and returns the saved `.srt` path.
  static Future<String> generateSubtitlesForFile({
    required String mediaPath,
    String groqApiKey = '',
    String cloudflareWorkerUrl = '',
    String language = 'auto',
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

      // On Desktop, extract a compact 16kHz mono 32kbps speech MP3 so even long 4K videos fit easily under 25 MB.
      if (!Platform.isAndroid && !Platform.isIOS && (!isAudioOnly || sourceSize > maxUploadBytes)) {
        final ffmpeg = await _findDesktopFfmpeg();
        if (ffmpeg != null) {
          onStatus?.call('Extracting compact speech audio...');
          final tmpDir = await getTemporaryDirectory();
          tempAudioFile = File(p.join(
            tmpDir.path,
            'velograb_sub_${DateTime.now().millisecondsSinceEpoch}.mp3',
          ));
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
            tempAudioFile.path,
          ]);
          if (res.exitCode == 0 && await tempAudioFile.exists() && await tempAudioFile.length() > 0) {
            uploadFile = tempAudioFile;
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

      onStatus?.call(useWorker ? 'Transcribing via Cloudflare AI...' : 'Transcribing via Groq Whisper...');

      final req = http.MultipartRequest('POST', uri);
      if (!useWorker) {
        req.headers['Authorization'] = 'Bearer $trimmedKey';
        req.fields['model'] = 'whisper-large-v3-turbo';
        req.fields['response_format'] = 'verbose_json';
        req.fields['temperature'] = '0';
      }
      if (language.isNotEmpty && language != 'auto') {
        req.fields['language'] = language;
      }

      req.files.add(await http.MultipartFile.fromPath(
        'file',
        uploadFile.path,
        filename: p.basename(uploadFile.path),
      ));

      final streamed = await req.send().timeout(const Duration(minutes: 3));
      final body = await streamed.stream.bytesToString();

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
      if (body.trimLeft().startsWith('{')) {
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          if (decoded['srt'] is String && (decoded['srt'] as String).trim().isNotEmpty) {
            srtContent = (decoded['srt'] as String).trim();
          } else if (decoded['segments'] is List && (decoded['segments'] as List).isNotEmpty) {
            srtContent = segmentsToSrt(decoded['segments'] as List);
          } else if (decoded['text'] is String && (decoded['text'] as String).trim().isNotEmpty) {
            srtContent = '1\n00:00:00,000 --> 00:00:10,000\n${(decoded['text'] as String).trim()}\n';
          } else {
            throw Exception('Whisper returned no speech segments for this file.');
          }
        } else {
          throw Exception('Unexpected JSON response from AI subtitle service.');
        }
      } else {
        srtContent = body.trim();
      }

      if (srtContent.isEmpty) {
        throw Exception('No speech detected in this media file.');
      }

      final dir = p.dirname(mediaPath);
      final base = p.basenameWithoutExtension(mediaPath);
      final langSuffix = (language.isNotEmpty && language != 'auto') ? '.$language' : '.ai';
      final outPath = p.join(dir, '$base$langSuffix.srt');
      await File(outPath).writeAsString('$srtContent\n', encoding: utf8);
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
