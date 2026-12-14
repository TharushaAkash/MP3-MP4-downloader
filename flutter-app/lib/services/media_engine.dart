import 'dart:io';
import '../models/media_info.dart';
import 'android_engine.dart';
import 'desktop_engine.dart';

abstract class MediaEngine {
  Stream<DownloadProgressEvent> get progressStream;
  Stream<String> get sharedTextStream;
  Stream<List<String>> get incomingShareFilesStream;

  Future<EngineStatus> initialize();

  Future<MediaInfo> extractInfo(
    String url, {
    bool forceRefresh = false,
    String? referer,
    String? userAgent,
  });

  Future<PlaylistInfo> extractPlaylist(
    String url, {
    bool forceRefresh = false,
    int? maxItems,
  });

  Future<void> cancelExtract();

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
  });

  Future<DownloadResult> downloadSubtitleOnly({
    required String processId,
    required MediaInfo media,
    required String subtitleLang,
    required String outputDir,
    String? customFileName,
  });

  Future<void> cancelDownload(String processId);

  Future<void> cleanupPartialFiles(String outputDir, String fileName);

  Future<String> updateYtDlp({bool nightly = false});

  Future<void> installMissingTools(void Function(String status, double? progress) onProgress);

  Future<String?> getInitialSharedText();

  Future<List<SniffedStream>> openNativeSniffer(String url);

  Future<void> openFileOrFolder(String path, {bool revealInFolder = false});

  Future<void> showCompletionNotification({
    required String title,
    required String body,
  });

  void configureDesktopCookies({String browser = '', String cookiesFilePath = ''});

  Future<bool> openSocialCookieLogin({String? url, String? title});

  Future<bool> hasSocialCookies();

  Future<bool> importSocialCookiesFile(String filePath);

  Future<void> clearSocialCookies();

  Future<String?> scanQrCode();

  Future<void> notifyMediaSaved(String path);

  Future<bool> canUseBiometrics();

  Future<bool> authenticateBiometric({String reason = 'Verify to unlock Private Vault'});

  Future<String> getDesktopBridgeToken();

  Future<String> regenerateDesktopBridgeToken();

  void dispose();
}

MediaEngine createMediaEngine() {
  if (Platform.isAndroid) {
    return AndroidMediaEngine();
  }
  return DesktopMediaEngine();
}
