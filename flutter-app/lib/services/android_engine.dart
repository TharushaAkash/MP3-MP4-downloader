import 'dart:async';
import 'package:flutter/services.dart';
import '../models/media_info.dart';
import 'format_parser.dart';
import 'media_engine.dart';

class AndroidMediaEngine implements MediaEngine {
  static const _methodChannel = MethodChannel('com.tharusha.mediadownloader/ytdlp');
  static const _progressChannel = EventChannel('com.tharusha.mediadownloader/progress');

  final _progressController = StreamController<DownloadProgressEvent>.broadcast();
  StreamSubscription? _eventSub;

  final Map<String, ({MediaInfo info, DateTime expiresAt})> _cache = {};

  AndroidMediaEngine() {
    _eventSub = _progressChannel.receiveBroadcastStream().listen((event) {
      if (event is Map) {
        final processId = event['processId']?.toString() ?? '';
        final progress = (event['progress'] as num?)?.toDouble() ?? 0.0;
        final etaSec = (event['eta'] as num?)?.toInt() ?? -1;
        final line = event['line']?.toString() ?? '';

        final speedMatch = RegExp(r'at\s+([^\s]+/s)').firstMatch(line);
        final speed = speedMatch?.group(1) ?? '';
        final eta = etaSec >= 0 ? formatDuration(etaSec) : '';

        _progressController.add(DownloadProgressEvent(
          processId: processId,
          progress: progress.clamp(0.0, 100.0),
          speed: speed,
          eta: eta,
          line: line,
        ));
      }
    }, onError: (_) {});
  }

  @override
  Stream<DownloadProgressEvent> get progressStream => _progressController.stream;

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
        defaultDownloadDir: result?['defaultDir']?.toString() ?? '/storage/emulated/0/Download/MediaDownloader',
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
  Future<MediaInfo> extractInfo(String url, {bool forceRefresh = false}) async {
    final trimmed = url.trim();
    if (!forceRefresh) {
      final cached = _cache[trimmed];
      if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
        return cached.info.copyWith(cached: true);
      }
    }

    final rawJson = await _methodChannel.invokeMethod<String>('extractInfo', {'url': trimmed});
    if (rawJson == null || rawJson.trim().isEmpty) {
      throw Exception('yt-dlp returned empty output.');
    }

    final parsed = parseYtDlpJson(rawJson, trimmed);
    _cache[trimmed] = (info: parsed, expiresAt: DateTime.now().add(const Duration(minutes: 15)));
    return parsed;
  }

  @override
  Future<DownloadResult> download({
    required String processId,
    required MediaInfo media,
    required MediaFormat format,
    required String outputDir,
  }) async {
    final fileName = sanitizeFileName(media.title);
    final res = await _methodChannel.invokeMapMethod<String, dynamic>('download', {
      'processId': processId,
      'url': media.url,
      'outputDir': outputDir,
      'fileName': fileName,
      'formatSelector': format.formatSelector,
      'isMp3': format.isMp3,
      'mp3Bitrate': format.mp3Bitrate,
      'mergeMp4': format.needsMerge,
      'remuxMp4': format.isHls,
    });

    return DownloadResult(
      filePath: res?['filePath']?.toString() ?? '',
      fileSize: (res?['fileSize'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<void> cancelDownload(String processId) async {
    await _methodChannel.invokeMethod('cancel', {'processId': processId});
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
    onProgress('Initializing Android yt-dlp + FFmpeg...', null);
    await initialize();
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
  Future<void> openFileOrFolder(String path, {bool revealInFolder = false}) async {
    // Files are automatically scanned into Android MediaStore (Gallery / Music / Downloads)
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _progressController.close();
  }
}
