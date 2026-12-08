import 'dart:io';
import '../models/media_info.dart';
import 'android_engine.dart';
import 'desktop_engine.dart';

abstract class MediaEngine {
  Stream<DownloadProgressEvent> get progressStream;

  Future<EngineStatus> initialize();

  Future<MediaInfo> extractInfo(String url, {bool forceRefresh = false});

  Future<DownloadResult> download({
    required String processId,
    required MediaInfo media,
    required MediaFormat format,
    required String outputDir,
  });

  Future<void> cancelDownload(String processId);

  Future<String> updateYtDlp({bool nightly = false});

  Future<void> installMissingTools(void Function(String status, double? progress) onProgress);

  Future<String?> getInitialSharedText();

  Future<void> openFileOrFolder(String path, {bool revealInFolder = false});

  void dispose();
}

MediaEngine createMediaEngine() {
  if (Platform.isAndroid) {
    return AndroidMediaEngine();
  }
  return DesktopMediaEngine();
}
