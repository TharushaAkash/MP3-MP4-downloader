import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import '../models/media_info.dart';
import 'format_parser.dart';
import 'media_engine.dart';
import 'smart_web_extractor.dart';

class AndroidMediaEngine implements MediaEngine {
  static const _methodChannel = MethodChannel('com.tharusha.mediadownloader/ytdlp');
  static const _progressChannel = EventChannel('com.tharusha.mediadownloader/progress');

  final _progressController = StreamController<DownloadProgressEvent>.broadcast();
  final _sharedTextController = StreamController<String>.broadcast();
  StreamSubscription? _eventSub;
  String? _activeExtractId;

  final Map<String, ({MediaInfo info, DateTime expiresAt})> _cache = {};
  final Map<String, ({PlaylistInfo info, DateTime expiresAt})> _playlistCache = {};

  AndroidMediaEngine() {
    _methodChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText' && call.arguments is String) {
        final text = (call.arguments as String).trim();
        if (text.isNotEmpty && !_sharedTextController.isClosed) {
          _sharedTextController.add(text);
        }
      }
    });

    _eventSub = _progressChannel.receiveBroadcastStream().listen((event) {
      if (event is Map) {
        final processId = event['processId']?.toString() ?? '';
        final rawProgress = (event['progress'] as num?)?.toDouble() ?? -1.0;
        final etaSec = (event['eta'] as num?)?.toInt() ?? -1;
        final line = (event['line']?.toString() ?? '').trim();

        if (line.startsWith('[Merger]') ||
            line.startsWith('[ExtractAudio]') ||
            line.startsWith('[VideoRemuxer]') ||
            line.startsWith('[EmbedThumbnail]') ||
            line.startsWith('[Metadata]')) {
          _progressController.add(DownloadProgressEvent(
            processId: processId,
            progress: 99.0,
            line: line.startsWith('[EmbedThumbnail]') || line.startsWith('[Metadata]')
                ? 'Embedding MP3 cover art & tags...'
                : (line.startsWith('[ExtractAudio]')
                    ? 'Converting to MP3...'
                    : 'Merging HD video + audio...'),
          ));
          return;
        }

        if (rawProgress < 0) return;

        final pct = rawProgress.clamp(0.0, 100.0);
        final speedMatch = RegExp(r'at\s+([^\s]+/s)').firstMatch(line);
        final sizeMatch = RegExp(r'of\s+(~?[\d.]+\s*[KMGTP]?i?B)', caseSensitive: false).firstMatch(line);
        final etaMatch = RegExp(r'ETA\s+([0-9:]+)').firstMatch(line);

        final speed = speedMatch?.group(1) ?? '';
        final totalSizeText = sizeMatch?.group(1) ?? '';
        final eta = etaMatch?.group(1) ?? (etaSec >= 0 ? formatDuration(etaSec) : '');

        String downloadedText = '';
        if (totalSizeText.isNotEmpty) {
          final numMatch = RegExp(r'([\d.]+)\s*([KMGTP]?i?B)', caseSensitive: false).firstMatch(totalSizeText);
          if (numMatch != null) {
            final totalNum = double.tryParse(numMatch.group(1)!) ?? 0;
            final unit = numMatch.group(2)!;
            if (totalNum > 0) {
              downloadedText = '${(totalNum * (pct / 100.0)).toStringAsFixed(1)} $unit';
            }
          }
        }

        _progressController.add(DownloadProgressEvent(
          processId: processId,
          progress: pct,
          speed: speed,
          eta: eta,
          downloadedText: downloadedText,
          totalSizeText: totalSizeText,
          line: line,
        ));
      }
    }, onError: (_) {});
  }

  @override
  Stream<DownloadProgressEvent> get progressStream => _progressController.stream;

  @override
  Stream<String> get sharedTextStream => _sharedTextController.stream;

  @override
  Stream<List<String>> get incomingShareFilesStream => const Stream<List<String>>.empty();

  @override
  Future<EngineStatus> initialize() async {
    try {
      final result = await _methodChannel.invokeMapMethod<String, dynamic>('init');
      return EngineStatus(
        ready: result?['ready'] == true,
        ytDlpVersion: result?['version']?.toString() ?? 'bundled',
        hasYtDlp: true,
        hasFfmpeg: result?['ffmpeg'] == true,
        hasDeno: false,
        defaultDownloadDir: result?['defaultDir']?.toString() ?? '/storage/emulated/0/Download/VeloGrab',
        platformName: 'Android (On-Device yt-dlp)',
      );
    } catch (e) {
      return EngineStatus(
        ready: false,
        ytDlpVersion: 'error',
        hasYtDlp: false,
        hasFfmpeg: false,
        hasDeno: false,
        defaultDownloadDir: '',
        platformName: 'Android',
        errorMessage: e.toString(),
      );
    }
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

    await cancelExtract();
    final processId = 'extract_${DateTime.now().millisecondsSinceEpoch}';
    _activeExtractId = processId;

    String? rawJson;
    Object? extractErr;
    try {
      rawJson = await _methodChannel
          .invokeMethod<String>('extractInfo', {
            'url': trimmed,
            'processId': processId,
            'referer': referer ?? '',
            'userAgent': userAgent ?? '',
          })
          .timeout(const Duration(seconds: 45), onTimeout: () async {
            await cancelExtract();
            throw TimeoutException('Extraction timed out after 45s. Try again or use Browser Sniff (HD).');
          });
    } catch (e) {
      extractErr = e;
    } finally {
      if (_activeExtractId == processId) _activeExtractId = null;
    }

    if (extractErr != null || rawJson == null || rawJson.trim().isEmpty) {
      if (referer == null) {
        final smart = await SmartWebExtractor.extract(trimmed);
        if (smart != null) {
          _cache[trimmed] = (info: smart, expiresAt: DateTime.now().add(const Duration(minutes: 15)));
          return smart;
        }
        final sniffed = await _trySilentSniffHd(trimmed);
        if (sniffed != null) {
          _cache[trimmed] = (info: sniffed, expiresAt: DateTime.now().add(const Duration(minutes: 15)));
          return sniffed;
        }
      }
      if (extractErr != null) throw extractErr;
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

    // Automatic Android HD unlock:
    // 1) Try fast pure-Dart SmartWebExtractor (handles xhaccess.com, teenxy.com <source type="application/x-mpegURL">, etc.)
    // 2) If still <= 360p (e.g. Pornhub missing curl_cffi TLS), silently sniff real 720p/1080p via invisible Chromium WebView.
    final platformLower = parsed.platform.toLowerCase();
    final isExemptPlatform = platformLower.contains('youtube') || platformLower.contains('soundcloud');
    int currentMaxH = SmartWebExtractor.maxVideoHeight(parsed);
    if (referer == null && !isExemptPlatform && currentMaxH <= 360) {
      final smart = await SmartWebExtractor.extract(trimmed, fallbackMeta: parsed);
      if (smart != null && SmartWebExtractor.maxVideoHeight(smart) > currentMaxH) {
        parsed = smart;
        currentMaxH = SmartWebExtractor.maxVideoHeight(parsed);
      }
    }
    if (referer == null && !isExemptPlatform && currentMaxH <= 360) {
      final hdInfo = await _trySilentSniffHd(trimmed, fallbackMeta: parsed);
      if (hdInfo != null && SmartWebExtractor.maxVideoHeight(hdInfo) > currentMaxH) {
        parsed = hdInfo;
      }
    }

    _cache[trimmed] = (info: parsed, expiresAt: DateTime.now().add(const Duration(minutes: 15)));
    return parsed;
  }

  Future<MediaInfo?> _trySilentSniffHd(String url, {MediaInfo? fallbackMeta}) async {
    try {
      final rawSniff = await _methodChannel
          .invokeMethod<String>('silentSniffHd', {'url': url})
          .timeout(const Duration(seconds: 16), onTimeout: () => '{}');
      if (rawSniff == null || rawSniff.isEmpty) return null;
      final decoded = jsonDecode(rawSniff);
      if (decoded is! Map<String, dynamic>) return null;
      return await SmartWebExtractor.extractFromSniffedResult(
        url,
        decoded,
        fallbackMeta: fallbackMeta,
      );
    } catch (_) {
      return null;
    }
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

    if (!isBackgroundFeed) {
      await cancelExtract();
    }
    final processId = 'pl_${DateTime.now().millisecondsSinceEpoch}';
    if (!isBackgroundFeed) {
      _activeExtractId = processId;
    }

    String? rawJson;
    try {
      rawJson = await _methodChannel
          .invokeMethod<String>('extractPlaylist', {
            'url': trimmed,
            'processId': processId,
            if (isBackgroundFeed) 'maxItems': maxItems,
          })
          .timeout(const Duration(seconds: 60), onTimeout: () async {
            await cancelExtract();
            throw TimeoutException('Playlist extraction timed out after 60s. Please try again.');
          });
    } finally {
      if (_activeExtractId == processId) _activeExtractId = null;
    }

    if (rawJson == null || rawJson.trim().isEmpty) {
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
    final id = _activeExtractId;
    _activeExtractId = null;
    if (id != null) {
      try {
        await _methodChannel.invokeMethod('cancel', {'processId': id});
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
    final fileName = (customFileName != null && customFileName.trim().isNotEmpty)
        ? customFileName.trim()
        : sanitizeFileName(media.title);
    final targetUrl = (format.directUrl != null && format.directUrl!.isNotEmpty)
        ? format.directUrl!
        : media.url;
    final res = await _methodChannel.invokeMapMethod<String, dynamic>('download', {
      'processId': processId,
      'url': targetUrl,
      'title': media.title,
      'outputDir': outputDir,
      'fileName': fileName,
      'formatSelector': format.formatSelector,
      'isMp3': format.isMp3,
      'mp3Bitrate': format.mp3Bitrate,
      'mergeMp4': format.needsMerge,
      'remuxMp4': format.isHls,
      'referer': media.referer ?? '',
      'userAgent': media.userAgent ?? '',
      'speedLimit': speedLimit ?? '',
      'embedMp3Metadata': embedMp3Metadata,
      'subtitleLang': subtitleLang ?? '',
      'embedSubtitles': embedSubtitles,
      'trimStartSec': trimStartSec ?? -1,
      'trimEndSec': trimEndSec ?? -1,
    });

    final subPath = res?['subtitlePath']?.toString();
    return DownloadResult(
      filePath: res?['filePath']?.toString() ?? '',
      fileSize: (res?['fileSize'] as num?)?.toInt() ?? 0,
      subtitlePath: (subPath != null && subPath.isNotEmpty) ? subPath : null,
    );
  }

  @override
  Future<DownloadResult> downloadSubtitleOnly({
    required String processId,
    required MediaInfo media,
    required String subtitleLang,
    required String outputDir,
    String? customFileName,
  }) async {
    final fileName = (customFileName != null && customFileName.trim().isNotEmpty)
        ? customFileName.trim()
        : sanitizeFileName(media.title);
    final res = await _methodChannel.invokeMapMethod<String, dynamic>('downloadSubtitleOnly', {
      'processId': processId,
      'url': media.url,
      'outputDir': outputDir,
      'fileName': fileName,
      'subtitleLang': subtitleLang.trim(),
      'referer': media.referer ?? '',
      'userAgent': media.userAgent ?? '',
    });
    final filePath = res?['filePath']?.toString() ?? '';
    return DownloadResult(
      filePath: filePath,
      fileSize: (res?['fileSize'] as num?)?.toInt() ?? 0,
      subtitlePath: filePath.isNotEmpty ? filePath : null,
    );
  }

  @override
  Future<void> cancelDownload(String processId) async {
    await _methodChannel.invokeMethod('cancel', {'processId': processId});
  }

  @override
  Future<void> cleanupPartialFiles(String outputDir, String fileName) async {
    try {
      await _methodChannel.invokeMethod('cleanupPartial', {
        'outputDir': outputDir,
        'fileName': fileName,
      });
    } catch (_) {}
  }

  @override
  Future<String> updateYtDlp({bool nightly = false}) async {
    final res = await _methodChannel.invokeMapMethod<String, dynamic>('updateYtDlp', {'nightly': nightly});
    final status = res?['status']?.toString() ?? 'DONE';
    final ver = res?['version']?.toString() ?? '';
    return '$status${ver.isNotEmpty ? ' ($ver)' : ''}';
  }

  @override
  Future<void> installMissingTools(void Function(String status, double? progress) onProgress) async {
    onProgress('Initializing bundled Android yt-dlp + FFmpeg...', null);
    final status = await initialize();
    if (!status.ready) {
      throw Exception(status.errorMessage ?? 'Android engine initialization failed.');
    }
    onProgress('Ready!', 1.0);
  }

  @override
  Future<String?> getInitialSharedText() async {
    try {
      return await _methodChannel.invokeMethod<String>('getSharedText');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<SniffedStream>> openNativeSniffer(String url) async {
    final raw = await _methodChannel.invokeMethod<String>('openSniffer', {'url': url});
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded
        .whereType<Map>()
        .map((m) => SniffedStream.fromJson(Map<String, dynamic>.from(m)))
        .where((s) => s.url.isNotEmpty)
        .toList();
  }

  @override
  Future<void> openFileOrFolder(String path, {bool revealInFolder = false}) async {}

  @override
  Future<void> showCompletionNotification({
    required String title,
    required String body,
  }) async {
    try {
      await _methodChannel.invokeMethod('showNotification', {
        'title': title,
        'body': body,
      });
    } catch (_) {}
  }

  @override
  void configureDesktopCookies({String browser = '', String cookiesFilePath = ''}) {}

  @override
  Future<bool> openSocialCookieLogin({String? url, String? title}) async {
    try {
      final res = await _methodChannel.invokeMapMethod<String, dynamic>('openCookieLogin', {
        'url': url ?? 'https://www.instagram.com/accounts/login/',
        'title': title ?? 'Sign in to Instagram',
      });
      _cache.clear();
      return res?['connected'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> hasSocialCookies() async {
    try {
      return await _methodChannel.invokeMethod<bool>('getCookieStatus') == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> importSocialCookiesFile(String filePath) async {
    try {
      final ok = await _methodChannel.invokeMethod<bool>('importCookiesFile', {'path': filePath}) == true;
      if (ok) _cache.clear();
      return ok;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> clearSocialCookies() async {
    try {
      await _methodChannel.invokeMethod('clearCookies');
      _cache.clear();
    } catch (_) {}
  }

  @override
  Future<String?> scanQrCode() async {
    try {
      final raw = await _methodChannel.invokeMethod<String>('scanQrCode');
      final trimmed = raw?.trim() ?? '';
      return trimmed.isNotEmpty ? trimmed : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> notifyMediaSaved(String path) async {
    try {
      await _methodChannel.invokeMethod('scanMediaFile', {'path': path});
    } catch (_) {}
  }

  @override
  Future<bool> canUseBiometrics() async {
    try {
      return await _methodChannel.invokeMethod<bool>('canUseBiometrics') == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> authenticateBiometric({String reason = 'Verify to unlock Private Vault'}) async {
    try {
      return await _methodChannel.invokeMethod<bool>('authenticateBiometric', {'reason': reason}) == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String> getDesktopBridgeToken() async => '';

  @override
  Future<String> regenerateDesktopBridgeToken() async => '';

  @override
  void dispose() {
    _eventSub?.cancel();
    _progressController.close();
    _sharedTextController.close();
  }
}
