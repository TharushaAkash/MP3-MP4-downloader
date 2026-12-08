import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/media_info.dart';
import '../services/media_engine.dart';

class RecentMediaEntry {
  final String url;
  final String title;
  final String platform;

  const RecentMediaEntry({required this.url, required this.title, required this.platform});

  Map<String, dynamic> toJson() => {'url': url, 'title': title, 'platform': platform};

  factory RecentMediaEntry.fromJson(Map<String, dynamic> json) => RecentMediaEntry(
        url: json['url']?.toString() ?? '',
        title: json['title']?.toString() ?? 'Media',
        platform: json['platform']?.toString() ?? 'Web',
      );
}

class AppController extends ChangeNotifier {
  static const _historyKey = 'download_history_v1';
  static const _recentKey = 'recent_links_v1';
  static const _downloadDirKey = 'custom_download_dir_v1';

  final MediaEngine _engine = createMediaEngine();
  StreamSubscription<DownloadProgressEvent>? _progressSub;

  EngineStatus? engineStatus;
  bool initializing = true;
  bool installingTools = false;
  String installStatusText = '';
  double? installProgress;

  bool updatingYtDlp = false;
  String? updateMessage;

  String customDownloadDir = '';

  bool extracting = false;
  int _extractSeq = 0;
  MediaInfo? currentMedia;
  String? extractError;
  String? extractErrorDetails;

  final List<DownloadTask> downloads = [];
  final List<RecentMediaEntry> recentLinks = [];

  AppController() {
    _progressSub = _engine.progressStream.listen(_onProgress);
  }

  String get effectiveDownloadDir {
    if (customDownloadDir.isNotEmpty) return customDownloadDir;
    return engineStatus?.defaultDownloadDir ?? '';
  }

  List<DownloadTask> get activeDownloads => downloads.where((d) => d.isActive).toList();
  int get activeDownloadCount => activeDownloads.length;

  Future<void> init() async {
    initializing = true;
    notifyListeners();

    await _loadPrefs();
    engineStatus = await _engine.initialize();
    initializing = false;
    notifyListeners();

    final shared = await _engine.getInitialSharedText();
    if (shared != null && shared.trim().isNotEmpty) {
      final urlMatch = RegExp(r'https?://\S+').firstMatch(shared);
      if (urlMatch != null) {
        unawaited(extract(urlMatch.group(0)!));
      }
    }
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      customDownloadDir = prefs.getString(_downloadDirKey) ?? '';

      final rawHistory = prefs.getString(_historyKey);
      if (rawHistory != null && rawHistory.isNotEmpty) {
        final list = jsonDecode(rawHistory);
        if (list is List) {
          downloads
            ..clear()
            ..addAll(list.whereType<Map>().map((m) => DownloadTask.fromJson(Map<String, dynamic>.from(m))));
        }
      }

      final rawRecent = prefs.getString(_recentKey);
      if (rawRecent != null && rawRecent.isNotEmpty) {
        final list = jsonDecode(rawRecent);
        if (list is List) {
          recentLinks
            ..clear()
            ..addAll(list.whereType<Map>().map((m) => RecentMediaEntry.fromJson(Map<String, dynamic>.from(m))));
        }
      }
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final serialized = jsonEncode(downloads.take(50).map((d) => d.toJson()).toList());
      await prefs.setString(_historyKey, serialized);
    } catch (_) {}
  }

  Future<void> _saveRecent(RecentMediaEntry entry) async {
    recentLinks.removeWhere((e) => e.url == entry.url);
    recentLinks.insert(0, entry);
    if (recentLinks.length > 6) recentLinks.removeRange(6, recentLinks.length);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_recentKey, jsonEncode(recentLinks.map((e) => e.toJson()).toList()));
    } catch (_) {}
  }

  Future<void> setDownloadDir(String dir) async {
    customDownloadDir = dir.trim();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (customDownloadDir.isEmpty) {
        await prefs.remove(_downloadDirKey);
      } else {
        await prefs.setString(_downloadDirKey, customDownloadDir);
      }
    } catch (_) {}
  }

  Future<void> installMissingTools() async {
    if (installingTools) return;
    installingTools = true;
    installStatusText = 'Preparing...';
    installProgress = null;
    notifyListeners();

    try {
      await _engine.installMissingTools((status, progress) {
        installStatusText = status;
        installProgress = progress;
        notifyListeners();
      });
      engineStatus = await _engine.initialize();
    } catch (e) {
      installStatusText = 'Install failed: $e';
    } finally {
      installingTools = false;
      notifyListeners();
    }
  }

  Future<String> updateYtDlp({bool nightly = false}) async {
    updatingYtDlp = true;
    updateMessage = null;
    notifyListeners();
    try {
      final msg = await _engine.updateYtDlp(nightly: nightly);
      engineStatus = await _engine.initialize();
      updateMessage = msg;
      return msg;
    } catch (e) {
      updateMessage = 'Update error: $e';
      rethrow;
    } finally {
      updatingYtDlp = false;
      notifyListeners();
    }
  }

  Future<List<SniffedStream>> openAndroidSniffer(String url) async {
    return _engine.openNativeSniffer(url);
  }

  Future<void> cancelExtract() async {
    _extractSeq++;
    extracting = false;
    notifyListeners();
    await _engine.cancelExtract();
  }

  Future<void> extract(
    String rawUrl, {
    bool forceRefresh = false,
    String? referer,
    String? userAgent,
  }) async {
    final url = rawUrl.trim();
    if (url.isEmpty || !RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      extractError = 'Please enter a valid http:// or https:// media URL.';
      extractErrorDetails = null;
      notifyListeners();
      return;
    }

    final mySeq = ++_extractSeq;
    extracting = true;
    extractError = null;
    extractErrorDetails = null;
    notifyListeners();

    try {
      final info = await _engine.extractInfo(
        url,
        forceRefresh: forceRefresh,
        referer: referer,
        userAgent: userAgent,
      );
      if (mySeq != _extractSeq) return;
      currentMedia = info;
      if (referer == null) {
        await _saveRecent(RecentMediaEntry(
          url: url,
          title: info.title,
          platform: info.platform,
        ));
      }
    } catch (e) {
      if (mySeq != _extractSeq) return;
      final raw = e.toString().replaceFirst('Exception: ', '');
      extractError = 'Could not extract video details directly.';
      extractErrorDetails = raw;
    } finally {
      if (mySeq == _extractSeq) {
        extracting = false;
        notifyListeners();
      }
    }
  }

  Future<void> startDownload(MediaInfo media, MediaFormat format) async {
    final dir = effectiveDownloadDir;
    final processId = 'dl_${DateTime.now().millisecondsSinceEpoch}_${format.formatId}';

    final task = DownloadTask(
      id: processId,
      url: media.url,
      title: media.title,
      thumbnail: media.thumbnail,
      platform: media.platform,
      formatLabel: format.label,
      ext: format.ext,
      status: DownloadStatus.downloading,
      progress: 0,
      statusLine: 'Connecting...',
    );

    downloads.insert(0, task);
    notifyListeners();

    try {
      final res = await _engine.download(
        processId: processId,
        media: media,
        format: format,
        outputDir: dir,
      );

      if (task.status == DownloadStatus.cancelled) return;

      task.status = DownloadStatus.completed;
      task.progress = 100.0;
      task.speed = '';
      task.eta = '';
      task.statusLine = 'Saved to ${res.filePath}';
      task.filePath = res.filePath;
      task.fileSize = res.fileSize;
      await _saveHistory();
    } catch (e) {
      if (task.status == DownloadStatus.cancelled) return;
      task.status = DownloadStatus.failed;
      task.error = e.toString().replaceFirst('Exception: ', '');
      task.statusLine = 'Download failed';
      await _saveHistory();
    } finally {
      notifyListeners();
    }
  }

  void _onProgress(DownloadProgressEvent event) {
    final idx = downloads.indexWhere((d) => d.id == event.processId);
    if (idx == -1) return;
    final task = downloads[idx];
    if (!task.isActive) return;

    task.progress = event.progress;
    if (event.speed.isNotEmpty) task.speed = event.speed;
    if (event.eta.isNotEmpty) task.eta = event.eta;
    if (event.downloadedText.isNotEmpty) task.downloadedText = event.downloadedText;
    if (event.totalSizeText.isNotEmpty) task.totalSizeText = event.totalSizeText;
    if (event.line.isNotEmpty) {
      task.statusLine = event.line;
      if (event.line.toLowerCase().contains('merging') ||
          event.line.toLowerCase().contains('converting')) {
        task.status = DownloadStatus.processing;
      }
    }
    notifyListeners();
  }

  Future<void> cancelDownload(String processId) async {
    final idx = downloads.indexWhere((d) => d.id == processId);
    if (idx != -1) {
      downloads[idx].status = DownloadStatus.cancelled;
      downloads[idx].statusLine = 'Cancelled';
      notifyListeners();
    }
    await _engine.cancelDownload(processId);
    await _saveHistory();
  }

  Future<void> removeDownloadRecord(String id, {bool deleteFile = false}) async {
    final idx = downloads.indexWhere((d) => d.id == id);
    if (idx == -1) return;
    final task = downloads[idx];
    if (deleteFile && task.filePath != null && task.filePath!.isNotEmpty) {
      try {
        final f = File(task.filePath!);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    downloads.removeAt(idx);
    notifyListeners();
    await _saveHistory();
  }

  Future<void> clearCompletedHistory() async {
    downloads.removeWhere((d) => !d.isActive);
    notifyListeners();
    await _saveHistory();
  }

  Future<void> openFile(String path, {bool revealInFolder = false}) async {
    await _engine.openFileOrFolder(path, revealInFolder: revealInFolder);
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    _engine.dispose();
    super.dispose();
  }
}
