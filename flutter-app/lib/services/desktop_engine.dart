import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/media_info.dart';
import 'desktop_bridge.dart';
import 'format_parser.dart';
import 'media_engine.dart';
import 'smart_web_extractor.dart';

class DesktopMediaEngine implements MediaEngine {
  static const _dropChannel = MethodChannel('com.tharusha.mediadownloader/desktop_drop');

  final _progressController = StreamController<DownloadProgressEvent>.broadcast();
  final _sharedTextController = StreamController<String>.broadcast();
  final _incomingShareFilesController = StreamController<List<String>>.broadcast();
  final DesktopBridge _bridge = DesktopBridge();
  bool _dropHandlerRegistered = false;
  final Map<String, Process> _activeProcesses = {};
  final Map<String, ({MediaInfo info, DateTime expiresAt})> _cache = {};
  final Map<String, ({PlaylistInfo info, DateTime expiresAt})> _playlistCache = {};
  Process? _activeExtractProc;

  String? _binDir;
  String? _ytDlpPath;
  String? _ffmpegPath;
  String? _denoPath;
  String _browserCookies = '';
  String _cookiesFilePath = '';

  @override
  Stream<DownloadProgressEvent> get progressStream => _progressController.stream;

  @override
  Stream<String> get sharedTextStream => _sharedTextController.stream;

  @override
  Stream<List<String>> get incomingShareFilesStream => _incomingShareFilesController.stream;

  String get _exeSuffix => Platform.isWindows ? '.exe' : '';

  Future<String> _ensureBinDir() async {
    if (_binDir != null) return _binDir!;
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory(p.join(supportDir.path, 'bin'));
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _binDir = dir.path;
    return dir.path;
  }

  Future<String> _defaultDownloadDir() async {
    final dlDir = await getDownloadsDirectory();
    if (dlDir != null) {
      final sub = Directory(p.join(dlDir.path, 'VeloGrab'));
      if (!await sub.exists()) {
        await sub.create(recursive: true);
      }
      return sub.path;
    }
    final docs = await getApplicationDocumentsDirectory();
    final fallback = Directory(p.join(docs.path, 'VeloGrab'));
    if (!await fallback.exists()) {
      await fallback.create(recursive: true);
    }
    return fallback.path;
  }

  Future<String?> _findExecutable(String name) async {
    final binDir = await _ensureBinDir();
    final localFile = File(p.join(binDir, '$name$_exeSuffix'));
    if (await localFile.exists()) return localFile.path;

    try {
      final locator = Platform.isWindows ? 'where' : 'which';
      final result = await Process.run(locator, [name]);
      if (result.exitCode == 0) {
        final found = result.stdout.toString().split(RegExp(r'\r?\n')).firstWhere(
              (line) => line.trim().isNotEmpty,
              orElse: () => '',
            );
        if (found.isNotEmpty) return found.trim();
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<EngineStatus> initialize() async {
    if (!_dropHandlerRegistered && Platform.isWindows) {
      _dropHandlerRegistered = true;
      _dropChannel.setMethodCallHandler((call) async {
        if (call.method == 'onFilesDropped' && call.arguments is List) {
          final dropped = (call.arguments as List)
              .map((e) => e?.toString().trim() ?? '')
              .where((p) => p.isNotEmpty && File(p).existsSync())
              .toList();
          if (dropped.isNotEmpty && !_incomingShareFilesController.isClosed) {
            _incomingShareFilesController.add(dropped);
          }
        }
      });
    }

    unawaited(_bridge.start(
      (payload) {
        if (!_sharedTextController.isClosed) {
          _sharedTextController.add(payload.toWireString());
        }
      },
      onShareFilesReceived: (filePaths) {
        if (filePaths.isNotEmpty && !_incomingShareFilesController.isClosed) {
          _incomingShareFilesController.add(filePaths);
        }
      },
    ));
    unawaited(DesktopBridge.registerWindowsProtocol());

    _ytDlpPath = await _findExecutable('yt-dlp');
    _ffmpegPath = await _findExecutable('ffmpeg');
    _denoPath = await _findExecutable('deno');

    String version = 'Not installed';
    if (_ytDlpPath != null) {
      try {
        final res = await Process.run(_ytDlpPath!, ['--version']);
        if (res.exitCode == 0) {
          version = res.stdout.toString().trim();
        }
      } catch (_) {}
    }

    final defaultDir = await _defaultDownloadDir();
    final platformName = Platform.isWindows
        ? 'Windows Desktop (Local yt-dlp)'
        : Platform.isMacOS
            ? 'macOS Desktop (Local yt-dlp)'
            : 'Linux Desktop (Local yt-dlp)';

    return EngineStatus(
      ready: _ytDlpPath != null && _ffmpegPath != null,
      ytDlpVersion: version,
      hasYtDlp: _ytDlpPath != null,
      hasFfmpeg: _ffmpegPath != null,
      hasDeno: _denoPath != null,
      defaultDownloadDir: defaultDir,
      platformName: platformName,
    );
  }

  bool _shouldAttachCookies(String url) {
    final lower = url.toLowerCase();
    return lower.contains('instagram.com') ||
        lower.contains('facebook.com') ||
        lower.contains('fb.watch') ||
        lower.contains('threads.net') ||
        lower.contains('tiktok.com') ||
        lower.contains('x.com') ||
        lower.contains('twitter.com');
  }

  List<String> _commonArgs({
    String? referer,
    String? userAgent,
    bool noPlaylist = true,
    bool forDownload = false,
    String? targetUrl,
  }) {
    final args = <String>[
      '--no-update',
      if (noPlaylist) '--no-playlist',
      '--encoding',
      'utf-8',
      '--socket-timeout',
      forDownload ? '30' : '15',
      '--retries',
      forDownload ? '10' : '2',
      if (forDownload) ...['--fragment-retries', '10'] else ...['--extractor-retries', '2'],
    ];
    if (targetUrl != null && _shouldAttachCookies(targetUrl)) {
      if (_cookiesFilePath.isNotEmpty && File(_cookiesFilePath).existsSync()) {
        args.addAll(['--cookies', _cookiesFilePath]);
      } else if (_browserCookies.isNotEmpty) {
        args.addAll(['--cookies-from-browser', _browserCookies]);
      }
    }
    if (_ffmpegPath != null) {
      args.addAll(['--ffmpeg-location', p.dirname(_ffmpegPath!)]);
    }
    if (_denoPath != null) {
      args.addAll(['--js-runtimes', 'deno:${_denoPath!}']);
    }
    if (referer != null && referer.trim().isNotEmpty) {
      args.addAll(['--referer', referer.trim()]);
    }
    if (userAgent != null && userAgent.trim().isNotEmpty) {
      args.addAll(['--user-agent', userAgent.trim()]);
    }
    return args;
  }

  @override
  Future<MediaInfo> extractInfo(
    String url, {
    bool forceRefresh = false,
    String? referer,
    String? userAgent,
  }) async {
    final trimmed = url.trim();
    if (!forceRefresh && referer == null) {
      final cached = _cache[trimmed];
      if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
        return cached.info.copyWith(cached: true);
      }
    }

    _ytDlpPath ??= await _findExecutable('yt-dlp');
    if (_ytDlpPath == null) {
      throw Exception('yt-dlp is not installed yet. Click "Auto-Install" in Settings or the top banner.');
    }

    await cancelExtract();

    final proc = await Process.start(
      _ytDlpPath!,
      [
        ..._commonArgs(referer: referer, userAgent: userAgent, targetUrl: trimmed),
        '--skip-download',
        '--no-warnings',
        '-J',
        trimmed,
      ],
    );
    _activeExtractProc = proc;

    final stdoutBuf = StringBuffer();
    final stderrBuf = StringBuffer();
    final outDone = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(stdoutBuf.write).asFuture<void>();
    final errDone = proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(stderrBuf.write).asFuture<void>();

    int exitCode;
    try {
      exitCode = await proc.exitCode.timeout(
        const Duration(seconds: 45),
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          throw TimeoutException('Extraction timed out after 45s. Try again or use Browser Sniff (HD).');
        },
      );
      await Future.wait([outDone, errDone]).timeout(const Duration(seconds: 3), onTimeout: () => []);
    } finally {
      if (_activeExtractProc == proc) _activeExtractProc = null;
    }

    if (exitCode != 0) {
      if (referer == null) {
        final smart = await SmartWebExtractor.extract(trimmed);
        if (smart != null) {
          _cache[trimmed] = (info: smart, expiresAt: DateTime.now().add(const Duration(minutes: 15)));
          return smart;
        }
      }
      final err = stderrBuf.toString().trim();
      throw Exception(err.isNotEmpty ? err : 'yt-dlp failed (exit $exitCode)');
    }

    final rawJson = stdoutBuf.toString();
    if (rawJson.trim().isEmpty) {
      if (referer == null) {
        final smart = await SmartWebExtractor.extract(trimmed);
        if (smart != null) {
          _cache[trimmed] = (info: smart, expiresAt: DateTime.now().add(const Duration(minutes: 15)));
          return smart;
        }
      }
      throw Exception('yt-dlp returned empty output.');
    }

    MediaInfo parsed = (await parseYtDlpJsonAsync(rawJson, trimmed)).copyWith(
      referer: referer,
      userAgent: userAgent,
    );
    if (referer == null && SmartWebExtractor.needsEnrichment(parsed)) {
      final enriched = await SmartWebExtractor.extract(trimmed, fallbackMeta: parsed);
      if (enriched != null && enriched.videoFormats.any((v) => v.height > 0)) {
        parsed = enriched;
      }
    }
    _cache[trimmed] = (info: parsed, expiresAt: DateTime.now().add(const Duration(minutes: 15)));
    return parsed;
  }

  @override
  Future<PlaylistInfo> extractPlaylist(
    String url, {
    bool forceRefresh = false,
    int? maxItems,
  }) async {
    final trimmed = canonicalPlaylistUrl(url);
    final isBackgroundFeed = maxItems != null && maxItems > 0;
    if (!forceRefresh && !isBackgroundFeed) {
      final cached = _playlistCache[trimmed];
      if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
        return cached.info.copyWith(cached: true);
      }
    }

    _ytDlpPath ??= await _findExecutable('yt-dlp');
    if (_ytDlpPath == null) {
      throw Exception('yt-dlp is not installed yet. Click "Auto-Install" in Settings or the top banner.');
    }

    if (!isBackgroundFeed) {
      await cancelExtract();
    }

    final proc = await Process.start(
      _ytDlpPath!,
      [
        ..._commonArgs(noPlaylist: false),
        '--flat-playlist',
        if (isBackgroundFeed) ...['--playlist-end', '$maxItems'],
        '--skip-download',
        '--no-warnings',
        '-J',
        trimmed,
      ],
    );
    if (!isBackgroundFeed) {
      _activeExtractProc = proc;
    }

    final stdoutBuf = StringBuffer();
    final stderrBuf = StringBuffer();
    final outDone = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(stdoutBuf.write).asFuture<void>();
    final errDone = proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(stderrBuf.write).asFuture<void>();

    int exitCode;
    try {
      exitCode = await proc.exitCode.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          proc.kill(ProcessSignal.sigkill);
          throw TimeoutException('Playlist extraction timed out after 60s. Please try again.');
        },
      );
      await Future.wait([outDone, errDone]).timeout(const Duration(seconds: 3), onTimeout: () => []);
    } finally {
      if (_activeExtractProc == proc) _activeExtractProc = null;
    }

    if (exitCode != 0) {
      final err = stderrBuf.toString().trim();
      throw Exception(err.isNotEmpty ? err : 'yt-dlp playlist extract failed (exit $exitCode)');
    }

    final rawJson = stdoutBuf.toString();
    if (rawJson.trim().isEmpty) {
      throw Exception('yt-dlp returned empty playlist output.');
    }

    final parsed = await parsePlaylistJsonAsync(rawJson, url.trim());
    if (parsed.entries.isEmpty) {
      throw Exception('This playlist has no downloadable public videos.');
    }
    _playlistCache[trimmed] = (info: parsed, expiresAt: DateTime.now().add(const Duration(minutes: 15)));
    return parsed;
  }

  @override
  Future<void> cancelExtract() async {
    final proc = _activeExtractProc;
    _activeExtractProc = null;
    if (proc != null) {
      try {
        proc.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
  }

  @override
  Future<DownloadResult> download({
    required String processId,
    required MediaInfo media,
    required MediaFormat format,
    required String outputDir,
    String? customFileName,
    String? speedLimit,
    bool embedMp3Metadata = true,
    String? subtitleLang,
    bool embedSubtitles = false,
    int? trimStartSec,
    int? trimEndSec,
  }) async {
    _ytDlpPath ??= await _findExecutable('yt-dlp');
    _ffmpegPath ??= await _findExecutable('ffmpeg');

    if (_ytDlpPath == null) {
      throw Exception('yt-dlp is not installed. Click "Auto-Install Tools" first.');
    }
    if ((format.isMp3 || format.needsMerge || format.isHls) && _ffmpegPath == null) {
      throw Exception('FFmpeg is required for MP3 / HD merge. Click "Auto-Install Tools" first.');
    }

    final targetDir = Directory(outputDir);
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final safeName = (customFileName != null && customFileName.trim().isNotEmpty)
        ? customFileName.trim()
        : sanitizeFileName(media.title);
    final outputTemplate = p.join(outputDir, '$safeName.%(ext)s');

    final targetUrl = (format.directUrl != null && format.directUrl!.isNotEmpty)
        ? format.directUrl!
        : media.url;

    final args = <String>[
      ..._commonArgs(
        referer: media.referer,
        userAgent: media.userAgent,
        forDownload: true,
        targetUrl: targetUrl,
      ),
      '--continue',
      '--no-mtime',
      '--newline',
      '--progress',
      '-N',
      '4',
      '--http-chunk-size',
      '10M',
      if (speedLimit != null && speedLimit.trim().isNotEmpty) ...[
        '--limit-rate',
        speedLimit.trim(),
      ],
      if (trimStartSec != null && trimEndSec != null && trimEndSec > trimStartSec) ...[
        '--download-sections',
        '*${_formatTrimClock(trimStartSec)}-${_formatTrimClock(trimEndSec)}',
        '--force-keyframes-at-cuts',
      ],
    ];

    if (format.isMp3) {
      args.addAll([
        '-f',
        'bestaudio/best',
        '-x',
        '--audio-format',
        'mp3',
        '--audio-quality',
        '${format.mp3Bitrate}K',
        if (embedMp3Metadata) ...[
          '--add-metadata',
          '--embed-thumbnail',
          '--convert-thumbnails',
          'jpg',
        ],
      ]);
    } else {
      args.addAll(['-f', format.formatSelector]);
      if (format.needsMerge) {
        args.addAll([
          '--merge-output-format',
          'mp4',
          '--postprocessor-args',
          'Merger+ffmpeg:-movflags +faststart',
        ]);
      } else if (format.isHls) {
        args.addAll(['--remux-video', 'mp4']);
      }
      if (subtitleLang != null && subtitleLang.trim().isNotEmpty) {
        args.addAll([
          '--write-subs',
          '--write-auto-subs',
          '--sub-langs',
          subtitleLang.trim(),
          '--convert-subs',
          'srt',
          if (embedSubtitles && _ffmpegPath != null) '--embed-subs',
        ]);
      }
    }

    args.addAll(['-o', outputTemplate, '--print', 'after_move:filepath', targetUrl]);

    final process = await Process.start(_ytDlpPath!, args);
    _activeProcesses[processId] = process;

    final stdoutLines = <String>[];
    final stderrLines = <String>[];

    void handleLine(String line) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) return;

      final pctMatch = RegExp(r'(\d+(?:\.\d+)?)%').firstMatch(trimmed);
      final sizeMatch = RegExp(r'of\s+(~?[\d.]+\s*[KMGTP]?i?B)', caseSensitive: false).firstMatch(trimmed);
      final speedMatch = RegExp(r'at\s+([^\s]+/s)').firstMatch(trimmed);
      final etaMatch = RegExp(r'ETA\s+([0-9:]+)').firstMatch(trimmed);

      if (pctMatch != null) {
        final pct = double.tryParse(pctMatch.group(1)!) ?? 0;
        final totalStr = sizeMatch?.group(1) ?? '';
        String downloadedStr = '';
        if (totalStr.isNotEmpty) {
          final numMatch = RegExp(r'([\d.]+)\s*([KMGTP]?i?B)', caseSensitive: false).firstMatch(totalStr);
          if (numMatch != null) {
            final totalNum = double.tryParse(numMatch.group(1)!) ?? 0;
            final unit = numMatch.group(2)!;
            if (totalNum > 0) {
              downloadedStr = '${(totalNum * (pct / 100.0)).toStringAsFixed(1)} $unit';
            }
          }
        }
        _progressController.add(DownloadProgressEvent(
          processId: processId,
          progress: pct.clamp(0.0, 100.0),
          speed: speedMatch?.group(1) ?? '',
          eta: etaMatch?.group(1) ?? '',
          downloadedText: downloadedStr,
          totalSizeText: totalStr,
          line: trimmed,
        ));
      } else if (trimmed.startsWith('[Merger]') ||
          trimmed.startsWith('[ExtractAudio]') ||
          trimmed.startsWith('[VideoRemuxer]') ||
          trimmed.startsWith('[EmbedThumbnail]') ||
          trimmed.startsWith('[Metadata]')) {
        _progressController.add(DownloadProgressEvent(
          processId: processId,
          progress: 99.0,
          line: trimmed.startsWith('[EmbedThumbnail]') || trimmed.startsWith('[Metadata]')
              ? 'Embedding MP3 cover art & tags...'
              : (trimmed.startsWith('[ExtractAudio]')
                  ? 'Converting to MP3...'
                  : 'Merging HD video + audio...'),
        ));
      }
    }

    final subOut = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((line) {
      stdoutLines.add(line);
      handleLine(line);
    });
    final subErr = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((line) {
      stderrLines.add(line);
      handleLine(line);
    });

    final exitCode = await process.exitCode;
    await subOut.cancel();
    await subErr.cancel();
    _activeProcesses.remove(processId);

    if (exitCode != 0) {
      final err = stderrLines.join('\n').trim();
      throw Exception(err.isNotEmpty ? err : 'Download failed (exit $exitCode)');
    }

    String finalPath = stdoutLines.lastWhere(
      (line) => line.trim().isNotEmpty && File(line.trim()).existsSync(),
      orElse: () => '',
    ).trim();

    if (finalPath.isEmpty) {
      final files = targetDir
          .listSync()
          .whereType<File>()
          .where((f) {
            final base = p.basename(f.path).toLowerCase();
            return base.startsWith(safeName.toLowerCase()) &&
                !base.endsWith('.srt') &&
                !base.endsWith('.vtt') &&
                !base.endsWith('.ass') &&
                !base.endsWith('.part') &&
                !base.endsWith('.ytdl');
          })
          .toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      if (files.isNotEmpty) finalPath = files.first.path;
    }

    String? subtitlePath;
    if (subtitleLang != null && subtitleLang.trim().isNotEmpty) {
      final subs = targetDir
          .listSync()
          .whereType<File>()
          .where((f) {
            final base = p.basename(f.path).toLowerCase();
            return base.startsWith(safeName.toLowerCase()) &&
                (base.endsWith('.srt') || base.endsWith('.vtt'));
          })
          .toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      if (subs.isNotEmpty) subtitlePath = subs.first.path;
    }

    final size = finalPath.isNotEmpty && File(finalPath).existsSync() ? File(finalPath).lengthSync() : 0;
    return DownloadResult(filePath: finalPath, fileSize: size, subtitlePath: subtitlePath);
  }

  static String _formatTrimClock(int totalSec) {
    final safe = totalSec < 0 ? 0 : totalSec;
    final h = safe ~/ 3600;
    final m = (safe % 3600) ~/ 60;
    final s = safe % 60;
    String p2(int v) => v.toString().padLeft(2, '0');
    return '${p2(h)}:${p2(m)}:${p2(s)}';
  }

  @override
  Future<DownloadResult> downloadSubtitleOnly({
    required String processId,
    required MediaInfo media,
    required String subtitleLang,
    required String outputDir,
    String? customFileName,
  }) async {
    _ytDlpPath ??= await _findExecutable('yt-dlp');
    _ffmpegPath ??= await _findExecutable('ffmpeg');
    if (_ytDlpPath == null) {
      throw Exception('yt-dlp is not installed. Click "Auto-Install Tools" first.');
    }

    final targetDir = Directory(outputDir);
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final safeName = (customFileName != null && customFileName.trim().isNotEmpty)
        ? customFileName.trim()
        : sanitizeFileName(media.title);
    final outputTemplate = p.join(outputDir, '$safeName.%(ext)s');

    final args = <String>[
      ..._commonArgs(
        referer: media.referer,
        userAgent: media.userAgent,
        forDownload: true,
        targetUrl: media.url,
      ),
      '--skip-download',
      '--write-subs',
      '--write-auto-subs',
      '--sub-langs',
      subtitleLang.trim(),
      '--convert-subs',
      'srt',
      '-o',
      outputTemplate,
      media.url,
    ];

    final process = await Process.start(_ytDlpPath!, args);
    _activeProcesses[processId] = process;
    final stderrLines = <String>[];
    final subOut = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen((_) {});
    final subErr = process.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen((line) => stderrLines.add(line));

    final exitCode = await process.exitCode;
    await subOut.cancel();
    await subErr.cancel();
    _activeProcesses.remove(processId);

    if (exitCode != 0) {
      final err = stderrLines.join('\n').trim();
      throw Exception(err.isNotEmpty ? err : 'Subtitle download failed (exit $exitCode)');
    }

    final subs = targetDir
        .listSync()
        .whereType<File>()
        .where((f) {
          final base = p.basename(f.path).toLowerCase();
          return base.startsWith(safeName.toLowerCase()) &&
              (base.endsWith('.srt') || base.endsWith('.vtt'));
        })
        .toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));

    if (subs.isEmpty) {
      return const DownloadResult(filePath: '', fileSize: 0);
    }

    final subFile = subs.first;
    // Ensure UTF-8 BOM so Sinhala/Tamil subtitles render cleanly in VLC/WMP/Notepad
    try {
      final raw = await subFile.readAsString(encoding: utf8);
      if (!raw.startsWith('\uFEFF')) {
        await subFile.writeAsString('\uFEFF$raw', encoding: utf8);
      }
    } catch (_) {}

    final size = await subFile.length();
    return DownloadResult(filePath: subFile.path, fileSize: size, subtitlePath: subFile.path);
  }

  @override
  Future<void> cancelDownload(String processId) async {
    final proc = _activeProcesses.remove(processId);
    proc?.kill(ProcessSignal.sigterm);
  }

  @override
  Future<void> cleanupPartialFiles(String outputDir, String fileName) async {
    if (outputDir.isEmpty || fileName.isEmpty) return;
    try {
      final dir = Directory(outputDir);
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is File) {
          final base = p.basename(entity.path);
          if (base.startsWith(fileName) &&
              (base.endsWith('.part') || base.endsWith('.ytdl') || base.contains('.part-'))) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
    } catch (_) {}
  }

  @override
  Future<String> updateYtDlp({bool nightly = false}) async {
    _ytDlpPath ??= await _findExecutable('yt-dlp');
    if (_ytDlpPath == null) {
      throw Exception('yt-dlp is not installed yet.');
    }
    final args = nightly ? ['--update-to', 'nightly'] : ['--update-to', 'stable'];
    final res = await Process.run(_ytDlpPath!, args);
    final output = '${res.stdout}\n${res.stderr}'.trim();
    if (res.exitCode != 0) {
      throw Exception(output.isNotEmpty ? output : 'Update failed');
    }
    return output.split('\n').last.trim();
  }

  Future<void> _downloadBinary(
    String url,
    String destPath,
    void Function(double? progress) onProgress,
  ) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url));
      final response = await client.send(request);
      if (response.statusCode != 200) {
        throw Exception('HTTP ${response.statusCode} downloading $url');
      }
      final total = response.contentLength ?? 0;
      int received = 0;
      final outFile = File(destPath);
      final sink = outFile.openWrite();
      await for (final chunk in response.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.close();
      if (!Platform.isWindows) {
        await Process.run('chmod', ['+x', destPath]);
      }
    } finally {
      client.close();
    }
  }

  @override
  Future<void> installMissingTools(void Function(String status, double? progress) onProgress) async {
    final binDir = await _ensureBinDir();

    if (await _findExecutable('yt-dlp') == null) {
      final ytUrl = Platform.isWindows
          ? 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe'
          : Platform.isMacOS
              ? 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos'
              : 'https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp';
      onProgress('Downloading yt-dlp...', 0);
      await _downloadBinary(ytUrl, p.join(binDir, 'yt-dlp$_exeSuffix'), (pct) {
        onProgress('Downloading yt-dlp...', pct);
      });
    }

    if (Platform.isWindows && await _findExecutable('deno') == null) {
      onProgress('Downloading Deno JS runtime...', 0);
      final zipPath = p.join(binDir, 'deno.zip');
      try {
        await _downloadBinary(
          'https://github.com/denoland/deno/releases/latest/download/deno-x86_64-pc-windows-msvc.zip',
          zipPath,
          (pct) => onProgress('Downloading Deno JS runtime...', pct),
        );
        onProgress('Extracting Deno...', null);
        final bytes = await File(zipPath).readAsBytes();
        final archive = ZipDecoder().decodeBytes(bytes);
        for (final file in archive) {
          if (file.isFile && p.basename(file.name).toLowerCase() == 'deno.exe') {
            await File(p.join(binDir, 'deno.exe')).writeAsBytes(file.content as List<int>);
            break;
          }
        }
      } finally {
        if (await File(zipPath).exists()) await File(zipPath).delete();
      }
    }

    if (Platform.isWindows && await _findExecutable('ffmpeg') == null) {
      onProgress('Downloading FFmpeg...', 0);
      final zipPath = p.join(binDir, 'ffmpeg.zip');
      try {
        await _downloadBinary(
          'https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-gpl.zip',
          zipPath,
          (pct) => onProgress('Downloading FFmpeg...', pct),
        );
        onProgress('Extracting FFmpeg...', null);
        final bytes = await File(zipPath).readAsBytes();
        final archive = ZipDecoder().decodeBytes(bytes);
        for (final file in archive) {
          if (!file.isFile) continue;
          final base = p.basename(file.name).toLowerCase();
          if (base == 'ffmpeg.exe' || base == 'ffprobe.exe') {
            await File(p.join(binDir, base)).writeAsBytes(file.content as List<int>);
          }
        }
      } finally {
        if (await File(zipPath).exists()) await File(zipPath).delete();
      }
    }

    await initialize();
    onProgress('All tools installed and ready!', 1.0);
  }

  @override
  Future<String?> getInitialSharedText() async => null;

  @override
  Future<List<SniffedStream>> openNativeSniffer(String url) async => [];

  @override
  Future<void> openFileOrFolder(String path, {bool revealInFolder = false}) async {
    if (path.isEmpty) return;
    if (Platform.isWindows) {
      if (revealInFolder && File(path).existsSync()) {
        await Process.start('explorer.exe', ['/select,', path]);
      } else {
        await Process.start('explorer.exe', [path]);
      }
    } else if (Platform.isMacOS) {
      await Process.start('open', revealInFolder ? ['-R', path] : [path]);
    } else if (Platform.isLinux) {
      final target = revealInFolder && File(path).existsSync() ? p.dirname(path) : path;
      await Process.start('xdg-open', [target]);
    }
  }

  String _escapeXml(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  String _encodeUtf16LeBase64(String script) {
    final units = script.codeUnits;
    final bytes = <int>[];
    for (final u in units) {
      bytes.add(u & 0xFF);
      bytes.add((u >> 8) & 0xFF);
    }
    return base64Encode(bytes);
  }

  @override
  Future<void> showCompletionNotification({
    required String title,
    required String body,
  }) async {
    try {
      if (Platform.isWindows) {
        final safeTitle = _escapeXml(title);
        final safeBody = _escapeXml(body);
        final psScript = '''
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
\$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
\$xml.LoadXml('<toast><visual><binding template="ToastGeneric"><text>$safeTitle</text><text>$safeBody</text></binding></visual></toast>')
\$toast = [Windows.UI.Notifications.ToastNotification]::new(\$xml)
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\\WindowsPowerShell\\v1.0\\powershell.exe').Show(\$toast)
''';
        final encoded = _encodeUtf16LeBase64(psScript);
        await Process.start(
          'powershell',
          ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-EncodedCommand', encoded],
        );
      } else if (Platform.isMacOS) {
        final safeTitle = title.replaceAll('"', '\\"');
        final safeBody = body.replaceAll('"', '\\"');
        await Process.start('osascript', [
          '-e',
          'display notification "$safeBody" with title "$safeTitle"',
        ]);
      } else if (Platform.isLinux) {
        await Process.start('notify-send', [title, body]);
      }
    } catch (_) {}
  }

  @override
  void configureDesktopCookies({String browser = '', String cookiesFilePath = ''}) {
    _browserCookies = browser.trim().toLowerCase();
    _cookiesFilePath = cookiesFilePath.trim();
    _cache.clear();
  }

  @override
  Future<bool> openSocialCookieLogin({String? url, String? title}) async => false;

  @override
  Future<bool> hasSocialCookies() async =>
      _browserCookies.isNotEmpty || (_cookiesFilePath.isNotEmpty && File(_cookiesFilePath).existsSync());

  @override
  Future<bool> importSocialCookiesFile(String filePath) async => false;

  @override
  Future<void> clearSocialCookies() async {
    _browserCookies = '';
    _cookiesFilePath = '';
    _cache.clear();
  }

  @override
  Future<String?> scanQrCode() async => null;

  @override
  Future<void> notifyMediaSaved(String path) async {}

  @override
  Future<bool> canUseBiometrics() async => false;

  @override
  Future<bool> authenticateBiometric({String reason = 'Verify to unlock Private Vault'}) async => false;

  @override
  Future<String> getDesktopBridgeToken() async {
    if (_bridge.authToken.isNotEmpty) return _bridge.authToken;
    return DesktopBridge.loadOrCreateAuthToken();
  }

  @override
  Future<String> regenerateDesktopBridgeToken() async {
    return _bridge.regenerateAuthToken();
  }

  @override
  void dispose() {
    _bridge.stop();
    _activeExtractProc?.kill(ProcessSignal.sigkill);
    _activeExtractProc = null;
    for (final proc in _activeProcesses.values) {
      proc.kill();
    }
    _activeProcesses.clear();
    _progressController.close();
    _sharedTextController.close();
    _incomingShareFilesController.close();
  }
}
