import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../l10n/app_strings.dart';
import '../models/media_info.dart';
import '../models/watchlist_item.dart';
import '../services/desktop_bridge.dart';
import '../services/desktop_tray.dart';
import '../services/format_parser.dart';
import '../services/lan_beam_server.dart';
import '../services/license_service.dart';
import '../services/media_engine.dart';
import '../services/quick_radar_service.dart';
import '../services/sha256_hasher.dart';
import '../services/subtitle_ai_service.dart';
import '../services/update_checker.dart';
import '../services/velo_share_server.dart';
import '../ui/app_theme.dart';

class ResumableShareJob {
  final String kind; // 'qr_pull' | 'qr_push' | 'radar_send'
  final String label;
  final String? qrUrl;
  final RadarDevice? targetDevice;
  final List<String> filePaths;
  final String errorReason;
  final DateTime timestamp;

  const ResumableShareJob({
    required this.kind,
    required this.label,
    this.qrUrl,
    this.targetDevice,
    this.filePaths = const [],
    required this.errorReason,
    required this.timestamp,
  });
}

class AppController extends ChangeNotifier {
  static const _historyKey = 'download_history_v1';
  static const _downloadDirKey = 'custom_download_dir_v1';
  static const _maxConcurrentKey = 'max_concurrent_downloads_v1';
  static const _speedLimitKey = 'download_speed_limit_v1';
  static const _accentPresetKey = 'accent_preset_v1';
  static const _themeModeKey = 'app_theme_mode_v1';
  static const _liteModeKey = 'app_lite_performance_mode_v1';
  static const _languageKey = 'app_language_v1';
  static const _radarDeviceNameKey = 'radar_device_name_v1';
  static const _onboardingCompletedKey = 'onboarding_tour_completed_v1';
  static const _embedMp3MetadataKey = 'embed_mp3_metadata_v1';
  static const _desktopBrowserCookiesKey = 'desktop_browser_cookies_v1';
  static const _customCookiesFileKey = 'custom_cookies_file_v1';
  static const _vaultPinHashKey = 'private_vault_pin_hash_v1';
  static const _autoVaultAdultKey = 'auto_vault_adult_v1';
  static const _biometricVaultKey = 'private_vault_biometric_v1';
  static const _vaultAutoLockKey = 'private_vault_autolock_v1';
  static const _totalDataBytesKey = 'stats_total_data_bytes_v1';
  static const _monthlyDataBytesKey = 'stats_monthly_data_bytes_v1';
  static const _monthlyBucketKey = 'stats_monthly_bucket_v1';
  static const _wifiBeamBytesKey = 'stats_wifi_beam_bytes_v1';
  static const _totalFilesCountKey = 'stats_total_files_v1';
  static const _watchlistKey = 'watchlist_items_v1';
  static const _radarDeviceIdKey = 'velograb_radar_device_id_v1';
  static const _trustedRadarDevicesKey = 'trusted_radar_devices_v1';
  static const _radarAutoAcceptKey = 'radar_auto_accept_trusted_v1';
  static const _groqApiKeyPref = 'ai_subtitle_groq_key_v1';
  static const _subtitleWorkerUrlPref = 'ai_subtitle_worker_url_v1';
  static const _aiSubtitleLangPref = 'ai_subtitle_default_lang_v1';
  static const _deviceCodeKey = 'velograb_device_code_v1';
  static const _trialStartEpochKey = 'velograb_trial_start_epoch_v1';
  static const _proLicenseKeyPref = 'velograb_pro_license_key_v1';
  static const _dailyShareDateKey = 'velograb_daily_share_date_v1';
  static const _dailyShareCountKey = 'velograb_daily_share_count_v1';

  final MediaEngine _engine = createMediaEngine();
  final _completedController = StreamController<DownloadTask>.broadcast();
  StreamSubscription<DownloadProgressEvent>? _progressSub;
  StreamSubscription<String>? _sharedSub;
  StreamSubscription<List<String>>? _incomingShareFilesSub;
  final Set<String> _runningTaskIds = {};
  final Map<String, http.Client> _activeBeamClients = {};
  final Map<String, HttpClient> _activePushClients = {};
  Timer? _vaultAutoLockTimer;
  Timer? _scheduleTimer;

  Stream<DownloadTask> get completedStream => _completedController.stream;

  EngineStatus? engineStatus;
  bool initializing = true;
  bool refreshingHome = false;
  bool installingTools = false;
  String installStatusText = '';
  double? installProgress;

  bool updatingYtDlp = false;
  String? updateMessage;

  // App Release Update Checker state
  AppUpdateInfo? appUpdateInfo;
  bool checkingAppUpdate = false;
  String? appUpdateError;

  // User preferences
  String customDownloadDir = '';
  int maxConcurrentDownloads = 2; // 1..4
  String speedLimit = ''; // '' = Unlimited, else '1M', '2M', '5M', '10M', '20M'
  AccentPreset accentPreset = AccentPreset.indigo;
  ThemeMode themeMode = ThemeMode.dark;
  bool liteMode = false;
  AppLanguage appLanguage = AppLanguage.en;
  bool prefsLoaded = false;
  bool onboardingCompleted = true;
  bool embedMp3Metadata = true;
  String desktopBrowserCookies = '';
  String customCookiesFile = '';
  bool androidCookiesConnected = false;
  String desktopBridgeToken = '';
  String groqApiKey = '';
  String subtitleWorkerUrl = '';
  String defaultAiSubtitleLang = 'auto';

  // Pro License & 1-Day (24h) Trial state
  String deviceCode = '';
  DateTime? trialStartedAt;
  String savedProLicenseKey = '';
  LicenseVerificationResult? activeLicense;
  String _dailyShareDate = '';
  int dailyShareUsed = 0;

  bool get hasPaidPro {
    if (activeLicense == null || !activeLicense!.valid) return false;
    if (!activeLicense!.isLifetime &&
        activeLicense!.expiresAt != null &&
        DateTime.now().isAfter(activeLicense!.expiresAt!)) {
      return false;
    }
    return true;
  }

  Duration get trialRemaining {
    final start = trialStartedAt;
    if (start == null) return Duration.zero;
    final ends = start.add(LicenseService.trialDuration);
    final diff = ends.difference(DateTime.now());
    return diff.isNegative ? Duration.zero : diff;
  }

  bool get isTrialActive => !hasPaidPro && trialRemaining > Duration.zero;

  bool get isProActive => hasPaidPro || isTrialActive;

  UserPlanStatus get planStatus {
    if (hasPaidPro) return UserPlanStatus.pro;
    if (isTrialActive) return UserPlanStatus.trial;
    return UserPlanStatus.free;
  }

  String get trialRemainingText {
    final rem = trialRemaining;
    if (rem <= Duration.zero) return 'Expired';
    final h = rem.inHours;
    final m = rem.inMinutes % 60;
    if (h > 0) return '${h}h ${m}m left';
    return '${m.clamp(1, 59)}m left';
  }

  static String _todayDateKey() {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  int get freeSharesRemainingToday {
    if (isProActive) return 999;
    if (_dailyShareDate != _todayDateKey()) return LicenseService.freeDailyShareLimit;
    return (LicenseService.freeDailyShareLimit - dailyShareUsed)
        .clamp(0, LicenseService.freeDailyShareLimit);
  }

  bool canShareFilesToday(int fileCount) {
    if (isProActive) return true;
    final used = _dailyShareDate == _todayDateKey() ? dailyShareUsed : 0;
    return (used + fileCount) <= LicenseService.freeDailyShareLimit;
  }

  bool get usingBuiltInAiSubtitles =>
      groqApiKey.trim().isEmpty && subtitleWorkerUrl.trim().isEmpty;

  bool get hasAiSubtitlesConfigured =>
      groqApiKey.trim().isNotEmpty ||
      subtitleWorkerUrl.trim().isNotEmpty ||
      SubtitleAiService.defaultCloudflareWorkerUrl.isNotEmpty;

  // Private Vault state (hides private items from normal Download Center; no .nomedia)
  String _vaultPinHash = '';
  bool vaultUnlocked = false;
  bool autoVaultAdultSites = false;
  bool biometricAvailable = false;
  bool biometricVaultEnabled = true;
  String vaultAutoLockMode = 'leave'; // 'leave', '1m', '5m', 'minimize'

  // Persistent Data Usage telemetry (MB / GB)
  int totalDataUsedBytes = 0;
  int monthlyDataUsedBytes = 0;
  int wifiBeamBytes = 0;
  int totalFilesDownloaded = 0;
  String _currentMonthBucket = '';

  bool get hasVaultPin => _vaultPinHash.isNotEmpty;

  String currentInputUrl = '';
  int sharedUrlVersion = 0;
  int navigateToDownloadsVersion = 0;
  int navigateToShareVersion = 0;

  // Dedicated VeloShare (Device Files & Clipboard Share) state — separate from Downloads
  final List<String> stagedShareFiles = [];
  final List<VeloShareTransferItem> shareHistory = [];
  final List<VeloShareTransferItem> recentReceivedFiles = [];
  final List<TrustedRadarDevice> trustedRadarDevices = [];
  String localRadarDeviceId = '';
  bool radarAutoAcceptTrusted = false;
  String? pendingVeloShareQrUrl;
  String? latestReceivedClipboard;
  ResumableShareJob? pendingResumableShare;

  // Global Auto-Active Quick Radar Presence (auto-ON while app is open, auto-OFF on close)
  final QuickRadarLanService radarService = QuickRadarLanService();
  StreamSubscription<List<RadarDevice>>? _radarDevicesSub;
  StreamSubscription<VeloShareProgress>? _radarProgressSub;
  List<RadarDevice> discoveredWifiRadarDevices = const [];
  VeloShareProgress? globalRadarProgress;
  String radarDeviceName = '';
  bool radarVisible = false;
  bool radarUserDisabled = false;
  bool radarAllowNewPairing = true;
  bool radarWifiListening = false;
  bool radarBtListening = false;
  bool btSupported = false;
  bool btEnabled = false;
  String radarLocalIp = '';

  Future<QuickRadarPairDecision> Function(QuickRadarPairRequest req)? _uiWifiPairHandler;
  Future<bool> Function(QuickRadarIncomingOffer offer)? _uiIncomingOfferHandler;
  void Function(String title, String? subtitle, {bool isError})? _uiToastHandler;

  bool extracting = false;
  int _extractSeq = 0;
  MediaInfo? currentMedia;
  PlaylistInfo? currentPlaylist;
  final Set<String> selectedPlaylistIds = {};
  String? extractError;
  String? extractErrorDetails;

  final List<DownloadTask> downloads = [];

  // Creator / Playlist Watchlist state
  final List<WatchlistItem> watchlist = [];
  bool refreshingWatchlist = false;
  String? watchlistError;

  int get totalNewWatchlistCount => watchlist.fold(0, (sum, item) => sum + item.newCount);

  int activeTabIndex = 0;
  List<String> importedBatchLinks = [];
  String? importedBatchSourceName;
  int importedBatchVersion = 0;

  AppController() {
    _progressSub = _engine.progressStream.listen(_onProgress);
    _sharedSub = _engine.sharedTextStream.listen(_handleIncomingSharedText);
    _incomingShareFilesSub = _engine.incomingShareFilesStream.listen((paths) {
      if (activeTabIndex == 0 &&
          paths.length == 1 &&
          paths.first.trim().toLowerCase().endsWith('.txt')) {
        unawaited(importLinksFromTxtFile(paths.first.trim()));
        return;
      }
      stageShareFiles(paths, navigateToTab: true);
    });
    _scheduleTimer = Timer.periodic(const Duration(seconds: 15), (_) => _checkScheduledTasks());
  }

  String get veloShareOutputDir {
    final base = effectiveDownloadDir;
    if (base.isEmpty) return '';
    if (p.basename(base).toLowerCase() == 'veloshare') return base;
    return p.join(base, 'VeloShare');
  }

  static const Set<String> _audioExtensions = {
    'mp3',
    'm4a',
    'wav',
    'flac',
    'aac',
    'opus',
    'ogg',
    'wma',
  };

  /// Returns true when [format] represents an audio-only / MP3 download.
  static bool isAudioFormat(MediaFormat format) {
    if (format.isMp3) return true;
    if (format.type.toLowerCase() == 'audio') return true;
    return _audioExtensions.contains(format.ext.toLowerCase());
  }

  /// Auto-routes default downloads into `<baseDir>/Audio` or `<baseDir>/Video`
  /// while guarding against double-nesting if the user's folder already has that name.
  static String categorizedDir(String baseDir, {required bool isAudio}) {
    final clean = baseDir.trim();
    if (clean.isEmpty) return '';
    final sub = isAudio ? 'Audio' : 'Video';
    if (p.basename(clean).toLowerCase() == sub.toLowerCase()) return clean;
    return p.join(clean, sub);
  }

  String resolveCategorizedOutputDir({
    required bool isAudio,
    String? overrideOutputDir,
  }) {
    if (overrideOutputDir != null && overrideOutputDir.trim().isNotEmpty) {
      return overrideOutputDir.trim();
    }
    return categorizedDir(effectiveDownloadDir, isAudio: isAudio);
  }

  void stageShareFiles(List<String> paths, {bool navigateToTab = true}) {
    bool added = false;
    for (final raw in paths) {
      final clean = raw.trim();
      if (clean.isEmpty) continue;
      if (!stagedShareFiles.contains(clean) && File(clean).existsSync()) {
        stagedShareFiles.add(clean);
        added = true;
      }
    }
    if (navigateToTab) {
      navigateToShareVersion++;
      unawaited(DesktopTrayService.showWindow());
    }
    if (added || navigateToTab) {
      notifyListeners();
    }
  }

  void removeStagedShareFile(String path) {
    if (stagedShareFiles.remove(path)) {
      notifyListeners();
    }
  }

  void clearStagedShareFiles() {
    if (stagedShareFiles.isEmpty) return;
    stagedShareFiles.clear();
    notifyListeners();
  }

  void clearShareHistory() {
    if (shareHistory.isEmpty) return;
    shareHistory.clear();
    notifyListeners();
  }

  String? consumePendingVeloShareQr() {
    final v = pendingVeloShareQrUrl;
    pendingVeloShareQrUrl = null;
    return v;
  }

  void clearReceivedClipboard() {
    if (latestReceivedClipboard == null) return;
    latestReceivedClipboard = null;
    notifyListeners();
  }

  void dismissReceivedFilePreview(String id) {
    recentReceivedFiles.removeWhere((item) => item.id == id);
    notifyListeners();
  }

  void clearReceivedFilePreviews() {
    if (recentReceivedFiles.isEmpty) return;
    recentReceivedFiles.clear();
    notifyListeners();
  }

  TrustedRadarDevice? findTrustedRadarDevice(String deviceId) {
    for (final d in trustedRadarDevices) {
      if (d.deviceId == deviceId) return d;
    }
    return null;
  }

  TrustedRadarDevice? findTrustedRadarDeviceByBt(String btAddress) {
    final target = btAddress.trim().toUpperCase();
    for (final d in trustedRadarDevices) {
      if ((d.btAddress ?? '').trim().toUpperCase() == target && target.isNotEmpty) {
        return d;
      }
    }
    return null;
  }

  Future<void> saveTrustedRadarDevice(TrustedRadarDevice device) async {
    final idx = trustedRadarDevices.indexWhere((d) => d.deviceId == device.deviceId);
    if (idx != -1) {
      trustedRadarDevices[idx] = device;
    } else {
      trustedRadarDevices.insert(0, device);
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _trustedRadarDevicesKey,
        jsonEncode(trustedRadarDevices.map((d) => d.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> removeTrustedRadarDevice(String deviceId) async {
    trustedRadarDevices.removeWhere((d) => d.deviceId == deviceId);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _trustedRadarDevicesKey,
        jsonEncode(trustedRadarDevices.map((d) => d.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> setRadarAutoAcceptTrusted(bool value) async {
    radarAutoAcceptTrusted = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_radarAutoAcceptKey, value);
    } catch (_) {}
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    if (themeMode == mode) return;
    themeMode = mode;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final str = mode == ThemeMode.light
          ? 'light'
          : (mode == ThemeMode.system ? 'system' : 'dark');
      await prefs.setString(_themeModeKey, str);
    } catch (_) {}
  }

  Future<void> setLanguage(AppLanguage lang) async {
    if (appLanguage == lang) return;
    appLanguage = lang;
    AppStrings.setLanguage(lang);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_languageKey, lang.code);
    } catch (_) {}
  }

  Future<void> markOnboardingCompleted() async {
    if (onboardingCompleted) return;
    onboardingCompleted = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_onboardingCompletedKey, true);
    } catch (_) {}
  }

  void setPendingResumableShare(ResumableShareJob? job) {
    pendingResumableShare = job;
    notifyListeners();
  }

  Future<void> setRadarDeviceName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    radarDeviceName = trimmed;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_radarDeviceNameKey, trimmed);
    } catch (_) {}
  }

  void setRadarAllowNewPairing(bool allow) {
    radarAllowNewPairing = allow;
    radarService.setAllowNewPairing(allow);
    notifyListeners();
  }

  void attachRadarUiCallbacks({
    required Future<QuickRadarPairDecision> Function(QuickRadarPairRequest req) onWifiPairRequest,
    required Future<bool> Function(QuickRadarIncomingOffer offer) onIncomingOffer,
    required void Function(String title, String? subtitle, {bool isError}) onToast,
  }) {
    _uiWifiPairHandler = onWifiPairRequest;
    _uiIncomingOfferHandler = onIncomingOffer;
    _uiToastHandler = onToast;
  }

  void detachRadarUiCallbacks() {
    _uiWifiPairHandler = null;
    _uiIncomingOfferHandler = null;
    _uiToastHandler = null;
  }

  String get effectiveRadarDeviceName {
    if (radarDeviceName.trim().isNotEmpty) return radarDeviceName.trim();
    try {
      final h = Platform.localHostname.trim();
      if (h.isNotEmpty && h.toLowerCase() != 'localhost') return h;
    } catch (_) {}
    return Platform.isWindows ? 'Windows PC' : 'Android Phone';
  }

  /// Automatically starts Quick Radar Receiver (with Pairing Mode ON) + continuous
  /// auto-updating Radar scanning whenever VeloGrab is open in the foreground.
  Future<void> startGlobalQuickRadar({bool forceEnable = false}) async {
    if (radarUserDisabled && !forceEnable) {
      await _startRadarScannerOnly();
      return;
    }
    if (forceEnable) radarUserDisabled = false;
    final outDir = veloShareOutputDir;
    if (outDir.isEmpty) return;

    if (localRadarDeviceId.isNotEmpty) {
      radarService.setLocalDeviceId(localRadarDeviceId);
    }

    _radarDevicesSub ??= radarService.devicesStream.listen((devs) {
      discoveredWifiRadarDevices = devs;
      for (final d in devs) {
        final td = findTrustedRadarDevice(d.deviceId);
        if (td != null && d.ip != null && d.ip!.isNotEmpty && td.lastIp != d.ip) {
          unawaited(saveTrustedRadarDevice(td.copyWith(lastIp: d.ip)));
        }
      }
      notifyListeners();
    });
    _radarProgressSub ??= radarService.progressStream.listen((prog) {
      globalRadarProgress = prog.active ? prog : null;
      notifyListeners();
    });

    BluetoothQuickShareChannel.attachCallbacks(
      onIncomingOffer: _handleGlobalBtOfferOrPair,
      onProgress: (prog) {
        globalRadarProgress = prog.active ? prog : null;
        notifyListeners();
      },
      onItemReceived: (item) async {
        if (item.kind == 'clipboard' &&
            (item.textContent ?? '').startsWith('__VELOGRAB_PAIR_REQ__:')) {
          return;
        }
        await recordVeloShareItem(item);
        _uiToastHandler?.call(
          item.kind == 'clipboard' ? 'Clipboard Received' : 'File Received via Quick Radar',
          item.title,
        );
      },
      onError: (msg) {
        _uiToastHandler?.call('Quick Radar Notice', msg, isError: true);
      },
    );

    bool wifiOk = false;
    bool btOk = false;

    try {
      await radarService.startVisibleReceiver(
        outputDir: outDir,
        deviceName: effectiveRadarDeviceName,
        allowNewPairing: radarAllowNewPairing,
        trustedLookup: findTrustedRadarDevice,
        autoAcceptTrusted: () => radarAutoAcceptTrusted,
        onPairRequest: (req) async {
          final h = _uiWifiPairHandler;
          if (h == null) {
            return const QuickRadarPairDecision(accepted: false, reason: 'App UI is busy');
          }
          return h(req);
        },
        onIncomingOffer: (offer) async {
          final h = _uiIncomingOfferHandler;
          if (h == null) return false;
          return h(offer);
        },
        onItemReceived: (item) async {
          await recordVeloShareItem(item);
          _uiToastHandler?.call(
            item.kind == 'clipboard' ? 'Clipboard Received ✓' : 'File Received ✓',
            item.title,
          );
        },
      );
      wifiOk = true;
    } catch (_) {}

    try {
      final st = await BluetoothQuickShareChannel.getStatus();
      btSupported = st.supported;
      btEnabled = st.enabled;
      if (radarDeviceName.isEmpty && st.name.isNotEmpty && !Platform.isWindows) {
        radarDeviceName = st.name;
      }
      if (st.supported && st.enabled) {
        btOk = await BluetoothQuickShareChannel.startServer(
          outputDir: outDir,
          deviceName: effectiveRadarDeviceName,
        );
      }
    } catch (_) {}

    radarLocalIp = await LanBeamServer.detectLocalLanIp() ?? '';
    radarWifiListening = wifiOk;
    radarBtListening = btOk;
    radarVisible = wifiOk || btOk;
    await _startRadarScannerOnly();
    notifyListeners();
  }

  Future<void> _startRadarScannerOnly() async {
    try {
      final knownIps = trustedRadarDevices
          .map((d) => d.lastIp)
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .toList();
      await radarService.startScanning(knownPeerIps: knownIps);
    } catch (_) {}
  }

  Future<void> setRadarVisibleManual(bool enable) async {
    if (!enable) {
      radarUserDisabled = true;
      await radarService.stopVisibleReceiver();
      await BluetoothQuickShareChannel.stopServer();
      radarVisible = false;
      radarWifiListening = false;
      radarBtListening = false;
      notifyListeners();
      return;
    }
    await startGlobalQuickRadar(forceEnable: true);
  }

  /// Called by HomeShell lifecycle observer:
  /// - Background / Close -> broadcasts `bye` & stops receiver so device disappears from Radars immediately!
  /// - Foreground / Open -> auto-resumes presence & scanning!
  Future<void> setAppForeground(bool foreground) async {
    if (!foreground) {
      await radarService.stopVisibleReceiver();
      await radarService.stopScanning();
      await BluetoothQuickShareChannel.stopServer();
      radarVisible = false;
      radarWifiListening = false;
      radarBtListening = false;
      discoveredWifiRadarDevices = const [];
      notifyListeners();
    } else {
      await startGlobalQuickRadar();
    }
  }

  Future<bool> _handleGlobalBtOfferOrPair(QuickRadarIncomingOffer offer) async {
    if (offer.pin.startsWith('PAIR:')) {
      if (!radarAllowNewPairing) return false;
      final parts = offer.pin.split(':');
      if (parts.length < 3) return false;
      final expectedPrefix = parts[1];
      final nonce = parts[2];
      final h = _uiWifiPairHandler;
      if (h == null) return false;
      final preview = offer.clipboardPreview ?? '';
      final remoteId = preview.startsWith('__VELOGRAB_PAIR_REQ__:')
          ? preview.substring('__VELOGRAB_PAIR_REQ__:'.length).trim()
          : 'bt_${offer.senderName}';
      final decision = await h(QuickRadarPairRequest(
        requestId: offer.requestId,
        requesterId: remoteId.isNotEmpty ? remoteId : 'bt_${DateTime.now().millisecondsSinceEpoch}',
        requesterName: offer.senderName,
        requesterPlatform: offer.senderPlatform,
        transport: RadarTransport.bluetooth,
        nonce: nonce,
        pinHash: 'PREFIX:$expectedPrefix',
      ));
      return decision.accepted;
    }
    if (radarAutoAcceptTrusted && trustedRadarDevices.isNotEmpty) {
      return true;
    }
    final h = _uiIncomingOfferHandler;
    if (h == null) return false;
    return h(offer);
  }

  Future<void> recordVeloShareItem(VeloShareTransferItem item) async {
    shareHistory.insert(0, item);
    if (item.kind == 'clipboard' &&
        item.direction == 'received' &&
        item.textContent != null &&
        item.textContent!.isNotEmpty) {
      latestReceivedClipboard = item.textContent;
      try {
        await Clipboard.setData(ClipboardData(text: item.textContent!));
      } catch (_) {}
      unawaited(_engine.showCompletionNotification(
        title: 'Clipboard Received — VeloShare',
        body: 'Copied to clipboard: ${item.title}',
      ));
    } else if (item.kind == 'file' && item.direction == 'received' && item.filePath != null) {
      recentReceivedFiles.removeWhere((e) => e.id == item.id);
      recentReceivedFiles.insert(0, item);
      if (recentReceivedFiles.length > 12) {
        recentReceivedFiles.removeRange(12, recentReceivedFiles.length);
      }
      await _recordDataUsage(item.sizeBytes, isLocalBeam: true, countAsFile: false);
      await _engine.notifyMediaSaved(item.filePath!);
      unawaited(_engine.showCompletionNotification(
        title: 'File Received — VeloShare',
        body: '${item.title} (${formatFileSize(item.sizeBytes)})',
      ));
    } else if (item.kind == 'file' && item.direction == 'sent') {
      await _recordDataUsage(item.sizeBytes, isLocalBeam: true, countAsFile: false);
    }
    notifyListeners();
  }

  static bool isLanBeamUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null && uri.queryParameters['velograb_beam'] == '1';
  }

  static bool isLanBeamPushUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null && uri.queryParameters['velograb_push'] == '1';
  }

  void _handleIncomingSharedText(String text) {
    final payload = IncomingMediaPayload.parseWireString(text);
    if (payload == null) return;

    if (isLanBeamUrl(payload.url)) {
      unawaited(receiveLanBeamFile(payload.url));
      return;
    }

    currentInputUrl = payload.url;
    sharedUrlVersion++;
    unawaited(DesktopTrayService.showWindow());
    notifyListeners();
    unawaited(extract(
      payload.url,
      forceRefresh: payload.referer != null,
      referer: payload.referer,
      userAgent: payload.userAgent,
      preferredTitle: payload.title,
    ));
  }

  String get effectiveDownloadDir {
    if (customDownloadDir.isNotEmpty) return customDownloadDir;
    return engineStatus?.defaultDownloadDir ?? '';
  }

  List<DownloadTask> get publicDownloads => downloads.where((d) => !d.isPrivate).toList();
  List<DownloadTask> get privateDownloads => downloads.where((d) => d.isPrivate).toList();

  List<DownloadTask> get activeDownloads => downloads.where((d) => d.isActive).toList();
  List<DownloadTask> get activePublicDownloads => publicDownloads.where((d) => d.isActive).toList();
  int get activeDownloadCount =>
      vaultUnlocked ? activeDownloads.length : activePublicDownloads.length;

  int get selectedPlaylistCount => selectedPlaylistIds.length;
  bool get allPlaylistSelected =>
      currentPlaylist != null &&
      currentPlaylist!.entries.isNotEmpty &&
      selectedPlaylistIds.length == currentPlaylist!.entries.length;

  Future<void> init({String? initialUrl, List<String> initialShareFiles = const []}) async {
    initializing = true;
    notifyListeners();

    await _loadPrefs();
    engineStatus = await _engine.initialize();
    androidCookiesConnected = await _engine.hasSocialCookies();
    biometricAvailable = await _engine.canUseBiometrics();
    desktopBridgeToken = await _engine.getDesktopBridgeToken();
    initializing = false;
    notifyListeners();

    if (initialShareFiles.isNotEmpty) {
      stageShareFiles(initialShareFiles, navigateToTab: true);
    } else if (initialUrl != null && initialUrl.trim().isNotEmpty) {
      _handleIncomingSharedText(initialUrl);
    } else {
      final shared = await _engine.getInitialSharedText();
      if (shared != null && shared.trim().isNotEmpty) {
        _handleIncomingSharedText(shared);
      }
    }

    // Auto-activate Quick Radar presence + pairing mode while app is open
    unawaited(startGlobalQuickRadar());

    // Silent background check for newer GitHub releases
    unawaited(checkForAppUpdate(silent: true));

    // Silent background check for followed Creators & Playlists (if stale >= 30 mins)
    if (watchlist.isNotEmpty) {
      final now = DateTime.now();
      final needsCheck = watchlist.any(
        (w) => w.lastCheckedAt == null || now.difference(w.lastCheckedAt!).inMinutes >= 30,
      );
      if (needsCheck) {
        unawaited(checkAllWatchlistUpdates(silent: true));
      }
    }
  }

  /// Refreshes the Home / Extract tab:
  /// - If a valid URL is entered, force-re-extracts fresh formats/playlist.
  /// - Otherwise resets stale results/errors and refreshes local engine status.
  Future<void> refreshHome(String urlText) async {
    final trimmed = urlText.trim();
    if (trimmed.isNotEmpty && RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed)) {
      await extract(trimmed, forceRefresh: true);
      return;
    }

    refreshingHome = true;
    currentMedia = null;
    currentPlaylist = null;
    selectedPlaylistIds.clear();
    extractError = null;
    extractErrorDetails = null;
    notifyListeners();

    try {
      engineStatus = await _engine.initialize();
    } finally {
      refreshingHome = false;
      notifyListeners();
    }
  }

  void clearExtractResult() {
    currentMedia = null;
    currentPlaylist = null;
    selectedPlaylistIds.clear();
    extractError = null;
    extractErrorDetails = null;
    notifyListeners();
  }

  void togglePlaylistItem(String entryId) {
    if (!selectedPlaylistIds.remove(entryId)) {
      selectedPlaylistIds.add(entryId);
    }
    notifyListeners();
  }

  void selectAllPlaylistItems() {
    final pl = currentPlaylist;
    if (pl == null) return;
    selectedPlaylistIds
      ..clear()
      ..addAll(pl.entries.map((e) => e.id));
    notifyListeners();
  }

  void deselectAllPlaylistItems() {
    selectedPlaylistIds.clear();
    notifyListeners();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      customDownloadDir = prefs.getString(_downloadDirKey) ?? '';
      maxConcurrentDownloads = (prefs.getInt(_maxConcurrentKey) ?? 2).clamp(1, 4);
      speedLimit = prefs.getString(_speedLimitKey) ?? '';
      accentPreset = AccentPreset.fromId(prefs.getString(_accentPresetKey));
      AppTheme.setAccent(accentPreset);
      final savedTheme = prefs.getString(_themeModeKey) ?? 'dark';
      themeMode = savedTheme == 'light'
          ? ThemeMode.light
          : (savedTheme == 'system' ? ThemeMode.system : ThemeMode.dark);
      liteMode = prefs.getBool(_liteModeKey) ?? false;
      AppTheme.setLiteMode(liteMode);
      appLanguage = AppLanguage.fromCode(prefs.getString(_languageKey));
      AppStrings.setLanguage(appLanguage);
      radarDeviceName = prefs.getString(_radarDeviceNameKey) ?? '';
      onboardingCompleted = prefs.getBool(_onboardingCompletedKey) ?? false;
      prefsLoaded = true;
      embedMp3Metadata = prefs.getBool(_embedMp3MetadataKey) ?? true;
      desktopBrowserCookies = prefs.getString(_desktopBrowserCookiesKey) ?? '';
      customCookiesFile = prefs.getString(_customCookiesFileKey) ?? '';
      _vaultPinHash = prefs.getString(_vaultPinHashKey) ?? '';
      autoVaultAdultSites = prefs.getBool(_autoVaultAdultKey) ?? false;
      biometricVaultEnabled = prefs.getBool(_biometricVaultKey) ?? true;
      vaultAutoLockMode = prefs.getString(_vaultAutoLockKey) ?? 'leave';
      radarAutoAcceptTrusted = prefs.getBool(_radarAutoAcceptKey) ?? false;
      groqApiKey = prefs.getString(_groqApiKeyPref) ?? '';
      subtitleWorkerUrl = prefs.getString(_subtitleWorkerUrlPref) ?? '';
      defaultAiSubtitleLang = prefs.getString(_aiSubtitleLangPref) ?? 'auto';

      // Load or initialize persistent Device Code, 24h Pro Trial, and Pro License Key
      deviceCode = prefs.getString(_deviceCodeKey) ?? '';
      if (deviceCode.isEmpty) {
        deviceCode = LicenseService.generateDeviceCode();
        await prefs.setString(_deviceCodeKey, deviceCode);
      }
      int? trialEpoch = prefs.getInt(_trialStartEpochKey);
      try {
        final support = await getApplicationSupportDirectory();
        final marker = File(p.join(support.path, '.vg_trial_ts'));
        if (await marker.exists()) {
          final fileEpoch = int.tryParse((await marker.readAsString()).trim());
          if (fileEpoch != null && (trialEpoch == null || fileEpoch < trialEpoch)) {
            trialEpoch = fileEpoch;
          }
        }
        if (trialEpoch == null) {
          trialEpoch = DateTime.now().millisecondsSinceEpoch;
          await prefs.setInt(_trialStartEpochKey, trialEpoch);
        }
        if (!await marker.exists()) {
          await marker.writeAsString('$trialEpoch');
        }
      } catch (_) {
        trialEpoch ??= DateTime.now().millisecondsSinceEpoch;
        await prefs.setInt(_trialStartEpochKey, trialEpoch);
      }
      trialStartedAt = DateTime.fromMillisecondsSinceEpoch(trialEpoch);

      savedProLicenseKey = prefs.getString(_proLicenseKeyPref) ?? '';
      if (savedProLicenseKey.isNotEmpty) {
        final verified = LicenseService.verifyKey(savedProLicenseKey, localDeviceCode: deviceCode);
        activeLicense = verified.valid ? verified : null;
      }

      final todayKey = _todayDateKey();
      _dailyShareDate = prefs.getString(_dailyShareDateKey) ?? todayKey;
      dailyShareUsed = _dailyShareDate == todayKey ? (prefs.getInt(_dailyShareCountKey) ?? 0) : 0;
      if (!isProActive && maxConcurrentDownloads > LicenseService.freeMaxConcurrentDownloads) {
        maxConcurrentDownloads = LicenseService.freeMaxConcurrentDownloads;
      }
      localRadarDeviceId = prefs.getString(_radarDeviceIdKey) ?? '';
      if (localRadarDeviceId.isEmpty) {
        localRadarDeviceId = QuickRadarLanService.generateDeviceId();
        await prefs.setString(_radarDeviceIdKey, localRadarDeviceId);
      }
      final trustedRaw = prefs.getString(_trustedRadarDevicesKey);
      if (trustedRaw != null && trustedRaw.isNotEmpty) {
        try {
          final list = (jsonDecode(trustedRaw) as List<dynamic>)
              .whereType<Map<String, dynamic>>()
              .map(TrustedRadarDevice.fromJson)
              .where((d) => d.deviceId.isNotEmpty && d.sharedSecret.isNotEmpty)
              .toList();
          trustedRadarDevices
            ..clear()
            ..addAll(list);
        } catch (_) {}
      }
      _engine.configureDesktopCookies(
        browser: desktopBrowserCookies,
        cookiesFilePath: customCookiesFile,
      );

      final rawHistory = prefs.getString(_historyKey);
      if (rawHistory != null && rawHistory.isNotEmpty) {
        final list = jsonDecode(rawHistory);
        if (list is List) {
          downloads
            ..clear()
            ..addAll(list.whereType<Map>().map((m) => DownloadTask.fromJson(Map<String, dynamic>.from(m))));
        }
      }

      final rawWatchlist = prefs.getString(_watchlistKey);
      if (rawWatchlist != null && rawWatchlist.isNotEmpty) {
        final list = jsonDecode(rawWatchlist);
        if (list is List) {
          watchlist
            ..clear()
            ..addAll(list.whereType<Map>().map((m) => WatchlistItem.fromJson(Map<String, dynamic>.from(m))));
        }
      }

      // Load persistent Data Usage counters (auto-resets monthly bucket on new month)
      final nowBucket = _monthBucketNow();
      _currentMonthBucket = prefs.getString(_monthlyBucketKey) ?? nowBucket;
      if (!prefs.containsKey(_totalDataBytesKey)) {
        // First-run smart backfill from existing completed downloads
        int seededBytes = 0;
        int seededBeam = 0;
        int seededFiles = 0;
        for (final d in downloads) {
          if (d.status == DownloadStatus.completed && d.fileSize > 0) {
            seededFiles++;
            if (d.platform == 'Wi-Fi Beam') {
              seededBeam += d.fileSize;
            } else {
              seededBytes += d.fileSize;
            }
          }
        }
        totalDataUsedBytes = seededBytes;
        monthlyDataUsedBytes = seededBytes;
        wifiBeamBytes = seededBeam;
        totalFilesDownloaded = seededFiles;
        _currentMonthBucket = nowBucket;
        unawaited(_saveDataUsageStats());
      } else {
        totalDataUsedBytes = prefs.getInt(_totalDataBytesKey) ?? 0;
        wifiBeamBytes = prefs.getInt(_wifiBeamBytesKey) ?? 0;
        totalFilesDownloaded = prefs.getInt(_totalFilesCountKey) ?? 0;
        if (_currentMonthBucket != nowBucket) {
          _currentMonthBucket = nowBucket;
          monthlyDataUsedBytes = 0;
          unawaited(_saveDataUsageStats());
        } else {
          monthlyDataUsedBytes = prefs.getInt(_monthlyDataBytesKey) ?? 0;
        }
      }
    } catch (_) {}
  }

  static String _monthBucketNow() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}';
  }

  Future<void> _saveDataUsageStats() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_totalDataBytesKey, totalDataUsedBytes);
      await prefs.setInt(_monthlyDataBytesKey, monthlyDataUsedBytes);
      await prefs.setString(_monthlyBucketKey, _currentMonthBucket);
      await prefs.setInt(_wifiBeamBytesKey, wifiBeamBytes);
      await prefs.setInt(_totalFilesCountKey, totalFilesDownloaded);
    } catch (_) {}
  }

  Future<void> _recordDataUsage(int bytes, {bool isLocalBeam = false, bool countAsFile = true}) async {
    if (bytes <= 0 && !countAsFile) return;
    final nowBucket = _monthBucketNow();
    if (_currentMonthBucket != nowBucket) {
      _currentMonthBucket = nowBucket;
      monthlyDataUsedBytes = 0;
    }
    if (bytes > 0) {
      if (isLocalBeam) {
        wifiBeamBytes += bytes;
      } else {
        totalDataUsedBytes += bytes;
        monthlyDataUsedBytes += bytes;
      }
    }
    if (countAsFile) {
      totalFilesDownloaded++;
    }
    notifyListeners();
    await _saveDataUsageStats();
  }

  Future<void> resetDataUsageStats() async {
    totalDataUsedBytes = 0;
    monthlyDataUsedBytes = 0;
    wifiBeamBytes = 0;
    totalFilesDownloaded = 0;
    _currentMonthBucket = _monthBucketNow();
    notifyListeners();
    await _saveDataUsageStats();
  }

  Future<void> _saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final serialized = jsonEncode(downloads.take(80).map((d) => d.toJson()).toList());
      await prefs.setString(_historyKey, serialized);
    } catch (_) {}
  }

  Future<LicenseVerificationResult> activateProKey(String rawKey) async {
    if (deviceCode.isEmpty) {
      deviceCode = LicenseService.generateDeviceCode();
    }
    final result = LicenseService.verifyKey(rawKey, localDeviceCode: deviceCode);
    if (result.valid) {
      savedProLicenseKey = rawKey.trim().replaceAll(RegExp(r'\s+'), '');
      activeLicense = result;
      notifyListeners();
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_proLicenseKeyPref, savedProLicenseKey);
      } catch (_) {}
    }
    return result;
  }

  Future<void> deactivateProKey() async {
    savedProLicenseKey = '';
    activeLicense = null;
    if (!isProActive && maxConcurrentDownloads > LicenseService.freeMaxConcurrentDownloads) {
      maxConcurrentDownloads = LicenseService.freeMaxConcurrentDownloads;
    }
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_proLicenseKeyPref);
    } catch (_) {}
  }

  Future<void> recordDailySharesUsed(int count) async {
    if (count <= 0) return;
    final today = _todayDateKey();
    if (_dailyShareDate != today) {
      _dailyShareDate = today;
      dailyShareUsed = 0;
    }
    dailyShareUsed += count;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_dailyShareDateKey, _dailyShareDate);
      await prefs.setInt(_dailyShareCountKey, dailyShareUsed);
    } catch (_) {}
  }

  Future<void> setLiteMode(bool enabled) async {
    if (liteMode == enabled) return;
    liteMode = enabled;
    AppTheme.setLiteMode(enabled);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_liteModeKey, enabled);
    } catch (_) {}
  }

  Future<void> setGroqApiKey(String key) async {
    groqApiKey = key.trim();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (groqApiKey.isEmpty) {
        await prefs.remove(_groqApiKeyPref);
      } else {
        await prefs.setString(_groqApiKeyPref, groqApiKey);
      }
    } catch (_) {}
  }

  Future<void> setSubtitleWorkerUrl(String url) async {
    subtitleWorkerUrl = url.trim();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (subtitleWorkerUrl.isEmpty) {
        await prefs.remove(_subtitleWorkerUrlPref);
      } else {
        await prefs.setString(_subtitleWorkerUrlPref, subtitleWorkerUrl);
      }
    } catch (_) {}
  }

  Future<void> setDefaultAiSubtitleLang(String lang) async {
    defaultAiSubtitleLang = lang.trim().isEmpty ? 'auto' : lang.trim();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_aiSubtitleLangPref, defaultAiSubtitleLang);
    } catch (_) {}
  }

  Future<String> generateAiSubtitlesForTask(
    DownloadTask task, {
    String? language,
    void Function(String status)? onStatus,
  }) async {
    final mediaPath = task.filePath;
    if (mediaPath == null || mediaPath.isEmpty) {
      throw Exception('Downloaded media file path is missing.');
    }
    final srtPath = await SubtitleAiService.generateSubtitlesForFile(
      mediaPath: mediaPath,
      groqApiKey: groqApiKey,
      cloudflareWorkerUrl: subtitleWorkerUrl,
      language: language ?? defaultAiSubtitleLang,
      sourceLanguage: task.sourceLanguage ?? 'auto',
      onStatus: onStatus,
    );
    task.subtitlePath = srtPath;
    notifyListeners();
    await _saveHistory();
    return srtPath;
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

  Future<void> setMaxConcurrentDownloads(int count) async {
    final clamped = count.clamp(1, 4);
    if (maxConcurrentDownloads == clamped) return;
    maxConcurrentDownloads = clamped;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_maxConcurrentKey, clamped);
    } catch (_) {}
    _pumpQueue();
  }

  Future<void> setSpeedLimit(String limit) async {
    speedLimit = limit.trim();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (speedLimit.isEmpty) {
        await prefs.remove(_speedLimitKey);
      } else {
        await prefs.setString(_speedLimitKey, speedLimit);
      }
    } catch (_) {}
  }

  Future<void> setAccentPreset(AccentPreset preset) async {
    accentPreset = preset;
    AppTheme.setAccent(preset);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_accentPresetKey, preset.id);
    } catch (_) {}
  }

  Future<void> setEmbedMp3Metadata(bool enabled) async {
    if (embedMp3Metadata == enabled) return;
    embedMp3Metadata = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_embedMp3MetadataKey, enabled);
    } catch (_) {}
  }

  Future<void> setDesktopBrowserCookies(String browser) async {
    desktopBrowserCookies = browser.trim().toLowerCase();
    _engine.configureDesktopCookies(
      browser: desktopBrowserCookies,
      cookiesFilePath: customCookiesFile,
    );
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (desktopBrowserCookies.isEmpty) {
        await prefs.remove(_desktopBrowserCookiesKey);
      } else {
        await prefs.setString(_desktopBrowserCookiesKey, desktopBrowserCookies);
      }
    } catch (_) {}
  }

  Future<void> setCustomCookiesFile(String path) async {
    customCookiesFile = path.trim();
    _engine.configureDesktopCookies(
      browser: desktopBrowserCookies,
      cookiesFilePath: customCookiesFile,
    );
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (customCookiesFile.isEmpty) {
        await prefs.remove(_customCookiesFileKey);
      } else {
        await prefs.setString(_customCookiesFileKey, customCookiesFile);
      }
    } catch (_) {}
  }

  Future<bool> connectSocialCookies({
    String url = 'https://www.instagram.com/accounts/login/',
    String title = 'Sign in to Instagram',
  }) async {
    final connected = await _engine.openSocialCookieLogin(url: url, title: title);
    androidCookiesConnected = connected || await _engine.hasSocialCookies();
    notifyListeners();
    return androidCookiesConnected;
  }

  Future<bool> importAndroidCookiesFile(String filePath) async {
    final ok = await _engine.importSocialCookiesFile(filePath);
    androidCookiesConnected = ok || await _engine.hasSocialCookies();
    notifyListeners();
    return ok;
  }

  Future<String> regenerateDesktopBridgeToken() async {
    desktopBridgeToken = await _engine.regenerateDesktopBridgeToken();
    notifyListeners();
    return desktopBridgeToken;
  }

  Future<bool?> reverifyTaskSha256(String taskId) async {
    final idx = downloads.indexWhere((d) => d.id == taskId);
    if (idx == -1) return null;
    final task = downloads[idx];
    final path = task.filePath;
    if (path == null || path.isEmpty) return null;
    final currentHash = await Sha256Hasher.hashFileAsync(path);
    if (currentHash == null) return null;
    if (task.sha256 == null || task.sha256!.isEmpty) {
      task.sha256 = currentHash;
      notifyListeners();
      await _saveHistory();
      return true;
    }
    return task.sha256!.toLowerCase() == currentHash.toLowerCase();
  }

  Future<void> _computeAndAttachSha256(DownloadTask task) async {
    final path = task.filePath;
    if (path == null || path.isEmpty) return;
    final digest = await Sha256Hasher.hashFileAsync(path);
    if (digest == null || digest.isEmpty) return;
    task.sha256 = digest;
    notifyListeners();
    await _saveHistory();
  }

  Future<void> clearSocialCookies() async {
    await _engine.clearSocialCookies();
    androidCookiesConnected = false;
    notifyListeners();
  }

  /// Salted deterministic hash for the local Private Vault PIN (4–6 digits).
  static String hashVaultPin(String pin) {
    final clean = pin.trim();
    const salt = 'VeloGrab#Vault!2026:';
    final bytes = utf8.encode('$salt$clean');
    int h1 = 0x811c9dc5;
    int h2 = 0x01000193;
    for (int round = 0; round < 64; round++) {
      for (final b in bytes) {
        h1 = ((h1 ^ (b + round)) * 0x01000193) & 0xFFFFFFFF;
        h2 = ((h2 ^ ((h1 >> 3) + b + round * 7)) * 0x85ebca6b) & 0xFFFFFFFF;
      }
    }
    return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
  }

  /// Detects common adult domains & TLDs (works across hundreds of sites & mirrors).
  static bool isLikelyPrivateSite(String rawUrl) {
    final host = (Uri.tryParse(rawUrl.trim())?.host ?? '').toLowerCase();
    if (host.isEmpty) return false;
    if (host.endsWith('.xxx') || host.endsWith('.porn') || host.endsWith('.sex') || host.endsWith('.adult')) {
      return true;
    }
    const markers = [
      'porn',
      'xxx',
      'xhamster',
      'xhaccess',
      'xvideos',
      'xv-videos',
      'xnxx',
      'redtube',
      'spankbang',
      'eporner',
      'tube8',
      'teenxy',
      'brazzers',
      'onlyfans',
      'chaturbate',
      'stripchat',
      'beeg',
      'tnaflix',
      'drtuber',
      'txxx',
      'hclips',
      'ahcdn',
      'naughtyamerica',
      'bangbros',
      'youjizz',
      'motherless',
      'javhd',
      'missav',
      'supjav',
      'jable',
      'thisvid',
      'daftsex',
      'sxyprn',
      'sunporno',
      'nuvid',
      'faphouse',
      'hentai',
      'hanime',
      'rule34',
      'e621',
      'bongacams',
      'cam4',
      'myfreecams',
      'erothots',
      'erome',
      'coomer',
      'kemono',
      '4tube',
      'fuq',
      'zbporn',
      'thumbzilla',
      'gotporn',
      'xtapes',
      'yespornplease',
      'fullxcinema',
    ];
    return markers.any((m) => host.contains(m));
  }

  static final RegExp _sensitiveKeywordPattern = RegExp(
    r'\b(porn|xxx|nsfw|hentai|milf|blowjob|handjob|creampie|gangbang|stepmom|stepsis|stepmother|stepson|orgy|squirting|squirt|anal|pussy|cock|dick|boobs|tits|nude|naked|sex\s*tape|hardcore|threesome|bdsm|onlyfans|fuck|fucking|fucked|cumshot|deepthroat|doggystyle|cowgirl|masturbat\w*|erotic|fetish|bukkake|paizuri|jav|uncensored|18\+|adult\s*video)\b',
    caseSensitive: false,
  );

  /// 4-layer universal detector:
  /// 1) yt-dlp native `age_limit >= 18` (covers hundreds of sites automatically!)
  /// 2) Domain & TLD heuristics (`.xxx`, `.porn`, `porn`, `xxx`, mirrors, CDNs)
  /// 3) Explicit keywords in title, URL, webpageUrl, or description
  /// 4) Explicit tags & categories reported by yt-dlp
  static bool isSensitiveMedia(MediaInfo media) {
    if (media.ageLimit >= 18) return true;
    if (isLikelyPrivateSite(media.url) ||
        isLikelyPrivateSite(media.webpageUrl) ||
        isLikelyPrivateSite(media.referer ?? '')) {
      return true;
    }
    if (_sensitiveKeywordPattern.hasMatch(media.title) ||
        _sensitiveKeywordPattern.hasMatch(media.url) ||
        _sensitiveKeywordPattern.hasMatch(media.webpageUrl) ||
        _sensitiveKeywordPattern.hasMatch(media.description ?? '')) {
      return true;
    }
    if (media.tags.any((t) => _sensitiveKeywordPattern.hasMatch(t))) {
      return true;
    }
    return false;
  }

  /// Detects sensitive/18+ URLs by domain, TLD, or explicit path keywords.
  static bool isSensitiveUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    if (isLikelyPrivateSite(trimmed)) return true;
    return _sensitiveKeywordPattern.hasMatch(trimmed);
  }

  /// Detects whether a DownloadTask should be shielded in the Download Center & toasts.
  static bool isSensitiveTask(DownloadTask task) {
    if (task.isPrivate) return true;
    if (isSensitiveUrl(task.url)) return true;
    if (_sensitiveKeywordPattern.hasMatch(task.title)) return true;
    if (_sensitiveKeywordPattern.hasMatch(task.platform)) return true;
    return false;
  }

  /// Hides sensitive URLs completely for shoulder-surfing privacy.
  static String maskSensitiveUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    final scheme = trimmed.toLowerCase().startsWith('http://') ? 'http://' : 'https://';
    return '$scheme••••••••••/••••••';
  }

  /// Parses valid HTTP/HTTPS URLs from a `.txt` batch file (ignores comments/blanks, deduplicates).
  static List<String> parseLinksFromText(String rawText) {
    final urlRx = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);
    final seen = <String>{};
    final out = <String>[];
    for (final rawLine in rawText.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) continue;
      for (final match in urlRx.allMatches(line)) {
        var url = match.group(0)!.trim();
        url = url.replaceAll(RegExp(r'[),.;]+$'), '');
        final uri = Uri.tryParse(url);
        if (uri != null &&
            (uri.scheme == 'http' || uri.scheme == 'https') &&
            uri.host.contains('.') &&
            seen.add(url)) {
          out.add(url);
        }
      }
    }
    return out;
  }

  Future<int> importLinksFromTxtFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return 0;
    final content = await file.readAsString();
    final links = parseLinksFromText(content);
    importedBatchLinks = links;
    importedBatchSourceName = p.basename(filePath);
    importedBatchVersion++;
    unawaited(DesktopTrayService.showWindow());
    notifyListeners();
    return links.length;
  }

  void removeImportedBatchLink(String url) {
    if (importedBatchLinks.remove(url)) {
      if (importedBatchLinks.isEmpty) {
        importedBatchSourceName = null;
      }
      notifyListeners();
    }
  }

  void clearImportedBatchLinks() {
    if (importedBatchLinks.isEmpty && importedBatchSourceName == null) return;
    importedBatchLinks = [];
    importedBatchSourceName = null;
    notifyListeners();
  }

  /// Extracts full `MediaInfo` (including HTML mirror `.vtt`/`.srt` subtitles)
  /// for a single link inside a `.txt` batch without clobbering `currentMedia`.
  Future<MediaInfo> extractMediaForBatch(String url) async {
    MediaInfo info = await _engine.extractInfo(url);
    if (info.subtitles.isEmpty) {
      final scanUrl = info.webpageUrl.isNotEmpty ? info.webpageUrl : url;
      final htmlSubs = await SubtitleAiService.discoverHtmlSubtitles(
        scanUrl,
        userAgent: info.userAgent,
      );
      if (htmlSubs.isNotEmpty) {
        info = info.copyWith(subtitles: htmlSubs);
      }
    }
    return info;
  }

  /// Replaces sensitive words in a title with `***` for shoulder-surfing privacy.
  static String maskSensitiveTitle(String rawTitle) {
    final words = rawTitle.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '*** *** ***';
    final count = words.length.clamp(3, 6);
    return List.filled(count, '***').join(' ');
  }

  Future<void> setVaultPin(String pin) async {
    final clean = pin.trim();
    if (clean.length < 4) return;
    _vaultPinHash = hashVaultPin(clean);
    vaultUnlocked = true;
    _scheduleVaultAutoLock();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_vaultPinHashKey, _vaultPinHash);
    } catch (_) {}
  }

  bool verifyVaultPin(String pin) {
    if (_vaultPinHash.isEmpty) return false;
    return hashVaultPin(pin) == _vaultPinHash;
  }

  bool unlockVault(String pin) {
    if (!verifyVaultPin(pin)) return false;
    vaultUnlocked = true;
    _scheduleVaultAutoLock();
    notifyListeners();
    return true;
  }

  Future<bool> unlockVaultWithBiometrics() async {
    if (!biometricAvailable || !biometricVaultEnabled) return false;
    final ok = await _engine.authenticateBiometric(
      reason: 'Verify with Fingerprint or Face to open Private Vault',
    );
    if (!ok) return false;
    vaultUnlocked = true;
    _scheduleVaultAutoLock();
    notifyListeners();
    return true;
  }

  void _scheduleVaultAutoLock() {
    _vaultAutoLockTimer?.cancel();
    _vaultAutoLockTimer = null;
    if (!vaultUnlocked) return;
    Duration? delay;
    if (vaultAutoLockMode == '1m') {
      delay = const Duration(minutes: 1);
    } else if (vaultAutoLockMode == '5m') {
      delay = const Duration(minutes: 5);
    }
    if (delay != null) {
      _vaultAutoLockTimer = Timer(delay, lockVault);
    }
  }

  void onTabChanged(int newTabIndex) {
    activeTabIndex = newTabIndex;
    if (vaultUnlocked && vaultAutoLockMode == 'leave' && newTabIndex != 1) {
      lockVault();
    }
  }

  void lockVault() {
    _vaultAutoLockTimer?.cancel();
    _vaultAutoLockTimer = null;
    if (!vaultUnlocked) return;
    vaultUnlocked = false;
    notifyListeners();
  }

  Future<void> setBiometricVaultEnabled(bool enabled) async {
    if (biometricVaultEnabled == enabled) return;
    biometricVaultEnabled = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_biometricVaultKey, enabled);
    } catch (_) {}
  }

  Future<void> setVaultAutoLockMode(String mode) async {
    if (vaultAutoLockMode == mode) return;
    vaultAutoLockMode = mode;
    _scheduleVaultAutoLock();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_vaultAutoLockKey, mode);
    } catch (_) {}
  }

  Future<bool> changeVaultPin(String currentPin, String newPin) async {
    if (!verifyVaultPin(currentPin)) return false;
    await setVaultPin(newPin);
    return true;
  }

  Future<void> setAutoVaultAdultSites(bool enabled) async {
    if (autoVaultAdultSites == enabled) return;
    autoVaultAdultSites = enabled;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoVaultAdultKey, enabled);
    } catch (_) {}
  }

  Future<void> toggleTaskPrivacy(String id) async {
    final idx = downloads.indexWhere((d) => d.id == id);
    if (idx == -1) return;
    downloads[idx].isPrivate = !downloads[idx].isPrivate;
    notifyListeners();
    await _saveHistory();
  }

  Future<AppUpdateInfo?> checkForAppUpdate({bool silent = false}) async {
    if (checkingAppUpdate) return appUpdateInfo;
    checkingAppUpdate = true;
    if (!silent) appUpdateError = null;
    notifyListeners();
    try {
      final info = await UpdateChecker.checkForUpdate();
      appUpdateInfo = info;
      appUpdateError = null;
      return info;
    } catch (e) {
      if (!silent) {
        appUpdateError = e.toString().replaceFirst('Exception: ', '');
      }
      return null;
    } finally {
      checkingAppUpdate = false;
      notifyListeners();
    }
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
    bool forceSingleVideo = false,
    String? referer,
    String? userAgent,
    String? preferredTitle,
  }) async {
    final url = rawUrl.trim();
    if (url.isEmpty || !RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      extractError = 'Please enter a valid http:// or https:// media URL.';
      extractErrorDetails = null;
      notifyListeners();
      return;
    }

    if (isLanBeamUrl(url)) {
      unawaited(receiveLanBeamFile(url));
      return;
    }

    final mySeq = ++_extractSeq;
    extracting = true;
    extractError = null;
    extractErrorDetails = null;
    notifyListeners();

    final isPlaylist = !forceSingleVideo && referer == null && isYouTubePlaylistUrl(url);

    try {
      if (isPlaylist) {
        final playlist = await _engine.extractPlaylist(url, forceRefresh: forceRefresh);
        if (mySeq != _extractSeq) return;
        currentMedia = null;
        currentPlaylist = playlist;
        selectedPlaylistIds
          ..clear()
          ..addAll(playlist.entries.map((e) => e.id));
      } else {
        MediaInfo info = await _engine.extractInfo(
          url,
          forceRefresh: forceRefresh,
          referer: referer,
          userAgent: userAgent,
        );
        if (mySeq != _extractSeq) return;
        if (preferredTitle != null && preferredTitle.trim().isNotEmpty) {
          final lowerTitle = info.title.trim().toLowerCase();
          final isGeneric = lowerTitle.isEmpty ||
              lowerTitle == 'master' ||
              lowerTitle == 'playlist' ||
              lowerTitle == 'index' ||
              lowerTitle == 'video' ||
              lowerTitle == 'stream' ||
              lowerTitle == 'media' ||
              lowerTitle == 'manifest' ||
              RegExp(r'^(master|index|playlist|video|hls|chunklist)[\w.-]*$').hasMatch(lowerTitle);
          if (isGeneric) {
            info = info.copyWith(title: preferredTitle.trim());
          }
        }
        if (info.subtitles.isEmpty) {
          final scanUrl = info.webpageUrl.isNotEmpty ? info.webpageUrl : url;
          final htmlSubs = await SubtitleAiService.discoverHtmlSubtitles(
            scanUrl,
            userAgent: info.userAgent ?? userAgent,
          );
          if (mySeq != _extractSeq) return;
          if (htmlSubs.isNotEmpty) {
            info = info.copyWith(subtitles: htmlSubs);
          }
        }
        currentPlaylist = null;
        selectedPlaylistIds.clear();
        currentMedia = info;
      }
    } catch (e) {
      if (mySeq != _extractSeq) return;
      final raw = e.toString().replaceFirst('Exception: ', '');
      extractError = isPlaylist
          ? 'Could not load playlist details.'
          : 'Could not extract video details directly.';
      extractErrorDetails = raw;
    } finally {
      if (mySeq == _extractSeq) {
        extracting = false;
        notifyListeners();
      }
    }
  }

  Future<void> startDownload(
    MediaInfo media,
    MediaFormat format, {
    String? overrideOutputDir,
    bool isPrivate = false,
    DateTime? scheduledAt,
    String? subtitleLang,
    String? subtitleUrl,
    bool embedSubtitles = false,
    bool generateAiSubtitles = false,
    String? aiSubtitleLang,
    int? trimStartSec,
    int? trimEndSec,
    bool discreetFileName = false,
  }) async {
    final isAudio = isAudioFormat(format);
    final dir = resolveCategorizedOutputDir(
      isAudio: isAudio,
      overrideOutputDir: overrideOutputDir,
    );
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final processId = 'dl_${nowMs}_${format.formatId}';
    final safeName = discreetFileName
        ? 'Media_${nowMs.toString().substring(nowMs.toString().length - 7)}'
        : sanitizeFileName(media.title);
    final downloadUrl = (format.directUrl != null && format.directUrl!.isNotEmpty)
        ? format.directUrl!
        : media.url;
    final effectiveSchedule =
        (scheduledAt != null && scheduledAt.isAfter(DateTime.now())) ? scheduledAt : null;

    final task = DownloadTask(
      id: processId,
      url: downloadUrl,
      title: media.title,
      thumbnail: media.thumbnail,
      platform: media.platform,
      formatLabel: format.label,
      ext: format.ext,
      durationString: media.durationString,
      resolution: format.resolution.isNotEmpty ? format.resolution : format.quality,
      outputDir: dir,
      fileName: safeName,
      formatSelector: format.formatSelector,
      isMp3: format.isMp3,
      mp3Bitrate: format.mp3Bitrate,
      needsMerge: format.needsMerge,
      isHls: format.isHls,
      referer: media.referer,
      userAgent: media.userAgent,
      subtitleLang: (!isAudio && subtitleLang != null && subtitleLang.trim().isNotEmpty)
          ? subtitleLang.trim()
          : null,
      subtitleUrl: (!isAudio && subtitleUrl != null && subtitleUrl.trim().isNotEmpty)
          ? subtitleUrl.trim()
          : null,
      embedSubtitles: !isAudio && embedSubtitles,
      generateAiSubtitles: !isAudio && generateAiSubtitles,
      aiSubtitleLang: (!isAudio && generateAiSubtitles) ? (aiSubtitleLang ?? defaultAiSubtitleLang) : null,
      sourceLanguage: media.language,
      trimStartSec: (trimStartSec != null && trimEndSec != null && trimEndSec > trimStartSec)
          ? trimStartSec
          : null,
      trimEndSec: (trimStartSec != null && trimEndSec != null && trimEndSec > trimStartSec)
          ? trimEndSec
          : null,
      isPrivate: isPrivate,
      scheduledAt: effectiveSchedule,
      status: DownloadStatus.queued,
      progress: 0,
      statusLine: effectiveSchedule != null ? 'Scheduled' : 'Queued...',
    );

    downloads.insert(0, task);
    notifyListeners();
    unawaited(_saveHistory());
    _pumpQueue();
  }

  /// Downloads ONLY the `.srt` subtitle file (no video) — either from built-in
  /// captions via `yt-dlp --skip-download` (with automatic Gemini AI fallback if
  /// YouTube blocks the caption track) or directly via Gemini AI Audio translation.
  Future<void> startSubtitleOnlyDownload(
    MediaInfo media, {
    required String langCode,
    required String langLabel,
    bool useAi = false,
    String? sourceTrackUrl,
    String? translateToLang,
    String? translateToLabel,
    String? overrideOutputDir,
    bool isPrivate = false,
  }) async {
    final baseDir = (overrideOutputDir != null && overrideOutputDir.trim().isNotEmpty)
        ? overrideOutputDir.trim()
        : effectiveDownloadDir;
    final subDir = baseDir.isEmpty ? '' : p.join(baseDir, 'Subtitles');
    final effectiveOutCode = (translateToLang != null && translateToLang.isNotEmpty)
        ? translateToLang
        : langCode;
    final effectiveOutLabel = (translateToLabel != null && translateToLabel.isNotEmpty)
        ? '$langLabel → $translateToLabel'
        : langLabel;
    final processId = 'srt_${DateTime.now().millisecondsSinceEpoch}_${effectiveOutCode.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '')}';
    final safeName = sanitizeFileName(media.title);

    final task = DownloadTask(
      id: processId,
      url: media.url,
      title: media.title,
      thumbnail: media.thumbnail,
      platform: media.platform,
      formatLabel: translateToLang != null
          ? 'Translated SRT ($effectiveOutLabel)'
          : (useAi ? 'AI Audio SRT ($langLabel)' : 'Original SRT ($langLabel)'),
      ext: 'srt',
      durationString: media.durationString,
      resolution: effectiveOutLabel,
      outputDir: subDir,
      fileName: safeName,
      formatSelector: 'bestaudio/best',
      referer: media.referer,
      userAgent: media.userAgent,
      subtitleLang: langCode,
      subtitleUrl: sourceTrackUrl,
      generateAiSubtitles: useAi || translateToLang != null,
      aiSubtitleLang: translateToLang ?? (useAi ? langCode : null),
      sourceLanguage: media.language,
      isPrivate: isPrivate,
      status: DownloadStatus.downloading,
      progress: 10,
      statusLine: translateToLang != null
          ? 'Fetching original subtitle for translation...'
          : (useAi ? 'Preparing AI subtitle generation...' : 'Downloading original .SRT subtitle...'),
    );

    downloads.insert(0, task);
    notifyListeners();
    unawaited(_saveHistory());

    unawaited(_executeSubtitleOnlyTask(
      task,
      media,
      langCode: langCode,
      useAi: useAi,
      sourceTrackUrl: sourceTrackUrl,
      translateToLang: translateToLang,
    ));
  }

  Future<void> _executeSubtitleOnlyTask(
    DownloadTask task,
    MediaInfo media, {
    required String langCode,
    required bool useAi,
    String? sourceTrackUrl,
    String? translateToLang,
  }) async {
    try {
      if (task.outputDir.isNotEmpty) {
        final dir = Directory(task.outputDir);
        if (!await dir.exists()) await dir.create(recursive: true);
      }

      String finalSrtPath = '';
      int finalSize = 0;

      // Path A: Download original subtitle (either directly from HTML VTT/SRT URL or via yt-dlp)
      if (!useAi || (translateToLang != null && translateToLang.isNotEmpty)) {
        task.progress = 30;
        task.statusLine = 'Fetching original subtitle ($langCode)...';
        notifyListeners();
        String? fetchedOriginalPath;
        try {
          if (sourceTrackUrl != null && sourceTrackUrl.isNotEmpty) {
            final targetPath = p.join(task.outputDir, '${task.fileName}.$langCode.srt');
            fetchedOriginalPath = await SubtitleAiService.downloadDirectSubtitleToSrt(
              subtitleUrl: sourceTrackUrl,
              outPath: targetPath,
              referer: media.referer ?? media.webpageUrl,
              userAgent: media.userAgent,
            );
          } else {
            final res = await _engine.downloadSubtitleOnly(
              processId: task.id,
              media: media,
              subtitleLang: langCode,
              outputDir: task.outputDir,
              customFileName: task.fileName,
            );
            if (res.filePath.isNotEmpty && File(res.filePath).existsSync()) {
              fetchedOriginalPath = res.filePath;
            }
          }
        } catch (_) {}

        if (fetchedOriginalPath != null && File(fetchedOriginalPath).existsSync()) {
          if (translateToLang != null && translateToLang.isNotEmpty) {
            // Translate the downloaded ORIGINAL subtitle directly (fast & exact timestamps!)
            task.progress = 60;
            task.status = DownloadStatus.processing;
            task.statusLine = 'Translating original subtitle to ${translateToLang.toUpperCase()}...';
            notifyListeners();
            final origText = await File(fetchedOriginalPath).readAsString();
            final translatedSrt = await SubtitleAiService.translateSrtContent(
              srtContent: origText,
              targetLang: translateToLang,
              sourceLang: SubtitleAiService.normalizeLangCode(langCode),
              groqApiKey: groqApiKey,
              cloudflareWorkerUrl: subtitleWorkerUrl,
              onStatus: (s) {
                task.statusLine = s;
                notifyListeners();
              },
            );
            final normTarget = SubtitleAiService.normalizeLangCode(translateToLang);
            final destPath = p.join(task.outputDir, '${task.fileName}.$normTarget.srt');
            await File(destPath).writeAsString('\uFEFF$translatedSrt\n', encoding: utf8);
            if (destPath != fetchedOriginalPath) {
              try {
                await File(fetchedOriginalPath).delete();
              } catch (_) {}
            }
            finalSrtPath = destPath;
            finalSize = await File(destPath).length();
          } else {
            finalSrtPath = fetchedOriginalPath;
            finalSize = await File(fetchedOriginalPath).length();
          }
        }
      }

      // Path B: No original subtitle available (or AI from Audio requested) -> transcribe & translate audio
      if (finalSrtPath.isEmpty) {
        final effectiveAudioLang = (translateToLang != null && translateToLang.isNotEmpty)
            ? translateToLang
            : langCode;
        if (!hasAiSubtitlesConfigured) {
          throw Exception('No built-in caption track could be downloaded for "$langCode".');
        }
        final tmpDir = await getTemporaryDirectory();
        final tmpAudioName = 'velograb_srtonly_${DateTime.now().millisecondsSinceEpoch}';
        task.progress = 25;
        task.statusLine = 'Fetching audio track for Gemini AI...';
        notifyListeners();

        const audioFmt = MediaFormat(
          formatId: 'srt_tmp_audio',
          formatSelector: 'bestaudio[ext=m4a]/bestaudio/best',
          quality: 'Audio',
          label: 'Temp Audio',
          badge: '',
          resolution: '',
          height: 0,
          fps: null,
          bitrate: 64,
          ext: 'm4a',
          type: 'Audio',
          vcodec: '',
          acodec: 'AAC',
          filesize: null,
          filesizeEstimated: true,
          needsMerge: false,
          isHls: false,
          isMp3: false,
        );

        final audioRes = await _engine.download(
          processId: '${task.id}_aud',
          media: media,
          format: audioFmt,
          outputDir: tmpDir.path,
          customFileName: tmpAudioName,
          embedMp3Metadata: false,
        );
        final tmpAudioFile = File(audioRes.filePath);
        try {
          task.progress = 65;
          task.status = DownloadStatus.processing;
          task.statusLine = 'Generating & translating .SRT via Gemini AI...';
          notifyListeners();

          final generatedTmpSrt = await SubtitleAiService.generateSubtitlesForFile(
            mediaPath: audioRes.filePath,
            groqApiKey: groqApiKey,
            cloudflareWorkerUrl: subtitleWorkerUrl,
            language: SubtitleAiService.normalizeLangCode(effectiveAudioLang),
            sourceLanguage: media.language ?? 'auto',
            onStatus: (s) {
              task.statusLine = s;
              notifyListeners();
            },
          );

          final normLang = SubtitleAiService.normalizeLangCode(effectiveAudioLang);
          final suffix = normLang != 'auto' ? '.$normLang' : '.ai';
          final destPath = p.join(task.outputDir, '${task.fileName}$suffix.srt');
          await File(generatedTmpSrt).copy(destPath);
          try {
            await File(generatedTmpSrt).delete();
          } catch (_) {}

          finalSrtPath = destPath;
          finalSize = await File(destPath).length();
        } finally {
          try {
            if (await tmpAudioFile.exists()) await tmpAudioFile.delete();
          } catch (_) {}
        }
      }

      task.status = DownloadStatus.completed;
      task.progress = 100.0;
      task.statusLine = 'Completed (.SRT Saved)';
      task.filePath = finalSrtPath;
      task.subtitlePath = finalSrtPath;
      task.fileSize = finalSize;
      await _recordDataUsage(finalSize, isLocalBeam: false, countAsFile: true);
      await _saveHistory();
      unawaited(_computeAndAttachSha256(task));

      if (!_completedController.isClosed) {
        _completedController.add(task);
      }
      final sizeLabel = finalSize > 0 ? ' • ${formatFileSize(finalSize)}' : '';
      unawaited(_engine.showCompletionNotification(
        title: 'Subtitle Saved — VeloGrab',
        body: '${task.title} (SRT$sizeLabel)',
      ));
    } catch (e) {
      task.status = DownloadStatus.failed;
      task.error = e.toString().replaceFirst('Exception: ', '');
      task.statusLine = 'Subtitle failed';
      await _saveHistory();
    } finally {
      notifyListeners();
    }
  }

  /// Queues all currently selected playlist entries with the chosen quality preset.
  Future<int> startPlaylistDownloads(
    MediaFormat presetFormat, {
    String? overrideOutputDir,
    bool isPrivate = false,
    DateTime? scheduledAt,
  }) async {
    final pl = currentPlaylist;
    if (pl == null) return 0;

    final chosen = pl.entries.where((e) => selectedPlaylistIds.contains(e.id)).toList();
    if (chosen.isEmpty) return 0;

    final dir = resolveCategorizedOutputDir(
      isAudio: isAudioFormat(presetFormat),
      overrideOutputDir: overrideOutputDir,
    );
    final baseTs = DateTime.now().millisecondsSinceEpoch;
    final effectiveSchedule =
        (scheduledAt != null && scheduledAt.isAfter(DateTime.now())) ? scheduledAt : null;

    // Insert in reverse so entry #1 appears at the top of Downloads and starts first
    for (int i = chosen.length - 1; i >= 0; i--) {
      final entry = chosen[i];
      final processId = 'pl_${baseTs}_${entry.index}_${entry.id}';
      final safeName = sanitizeFileName(entry.title);
      final task = DownloadTask(
        id: processId,
        url: entry.url,
        title: entry.title,
        thumbnail: entry.thumbnail,
        platform: pl.platform,
        formatLabel: presetFormat.label,
        ext: presetFormat.ext,
        durationString: entry.durationString,
        resolution: presetFormat.resolution.isNotEmpty ? presetFormat.resolution : presetFormat.quality,
        outputDir: dir,
        fileName: safeName,
        formatSelector: presetFormat.formatSelector,
        isMp3: presetFormat.isMp3,
        mp3Bitrate: presetFormat.mp3Bitrate,
        needsMerge: presetFormat.needsMerge,
        isHls: presetFormat.isHls,
        isPrivate: isPrivate,
        scheduledAt: effectiveSchedule,
        status: DownloadStatus.queued,
        progress: 0,
        statusLine: effectiveSchedule != null ? 'Scheduled' : 'Queued...',
      );
      downloads.insert(0, task);
    }

    notifyListeners();
    unawaited(_saveHistory());
    _pumpQueue();
    return chosen.length;
  }

  void _checkScheduledTasks() {
    final now = DateTime.now();
    bool wokeAny = false;
    for (final t in downloads) {
      if (t.status == DownloadStatus.queued &&
          t.scheduledAt != null &&
          !t.scheduledAt!.isAfter(now)) {
        t.scheduledAt = null;
        t.statusLine = 'Starting scheduled download...';
        wokeAny = true;
      }
    }
    if (wokeAny) {
      notifyListeners();
      unawaited(_saveHistory());
      _pumpQueue();
    }
  }

  Future<void> startScheduledDownloadNow(String taskId) async {
    final idx = downloads.indexWhere((d) => d.id == taskId);
    if (idx == -1) return;
    final task = downloads[idx];
    task.scheduledAt = null;
    task.status = DownloadStatus.queued;
    task.statusLine = 'Queued...';
    notifyListeners();
    await _saveHistory();
    _pumpQueue();
  }

  void _pumpQueue() {
    while (_runningTaskIds.length < maxConcurrentDownloads) {
      final nextIdx = downloads.indexWhere(
        (t) =>
            t.status == DownloadStatus.queued &&
            !t.isScheduled &&
            !_runningTaskIds.contains(t.id),
      );
      if (nextIdx == -1) break;
      final nextTask = downloads[nextIdx];
      _runningTaskIds.add(nextTask.id);
      unawaited(_executeTask(nextTask));
    }
  }

  Future<void> _executeTask(DownloadTask task) async {
    final dir = task.outputDir.isNotEmpty
        ? task.outputDir
        : resolveCategorizedOutputDir(isAudio: task.isMp3);
    task.status = DownloadStatus.downloading;
    task.error = null;
    task.speed = '';
    task.eta = '';
    task.statusLine = task.progress > 0 ? 'Resuming...' : 'Connecting...';
    notifyListeners();

    final media = MediaInfo(
      url: task.url,
      webpageUrl: task.url,
      id: task.id,
      title: task.title,
      thumbnail: task.thumbnail,
      duration: 0,
      durationString: task.durationString,
      uploader: '',
      channelUrl: '',
      viewCount: null,
      likeCount: null,
      commentCount: null,
      uploadDate: null,
      description: null,
      maxResolution: task.resolution,
      platform: task.platform,
      videoFormats: const [],
      audioFormats: const [],
      referer: task.referer,
      userAgent: task.userAgent,
    );

    final format = MediaFormat(
      formatId: task.id,
      formatSelector: task.formatSelector,
      quality: task.resolution,
      label: task.formatLabel,
      badge: '',
      resolution: task.resolution,
      height: 0,
      fps: null,
      bitrate: task.isMp3 ? task.mp3Bitrate : null,
      ext: task.ext,
      type: task.isMp3 ? 'Audio' : 'Video',
      vcodec: '',
      acodec: '',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: task.needsMerge,
      isHls: task.isHls,
      isMp3: task.isMp3,
      mp3Bitrate: task.mp3Bitrate,
    );

    try {
      final res = await _engine.download(
        processId: task.id,
        media: media,
        format: format,
        outputDir: dir,
        customFileName: task.fileName.isNotEmpty ? task.fileName : sanitizeFileName(task.title),
        speedLimit: speedLimit.isNotEmpty ? speedLimit : null,
        embedMp3Metadata: embedMp3Metadata,
        subtitleLang: task.subtitleLang,
        embedSubtitles: task.embedSubtitles,
        trimStartSec: task.trimStartSec,
        trimEndSec: task.trimEndSec,
      );

      if (task.status == DownloadStatus.cancelled || task.status == DownloadStatus.paused) {
        return;
      }

      task.status = DownloadStatus.completed;
      task.progress = 100.0;
      task.speed = '';
      task.eta = '';
      task.statusLine = 'Completed';
      task.filePath = res.filePath;
      task.subtitlePath = res.subtitlePath ?? task.subtitlePath;
      task.fileSize = res.fileSize;
      await _recordDataUsage(res.fileSize, isLocalBeam: false, countAsFile: true);
      await _saveHistory();
      unawaited(_computeAndAttachSha256(task));

      // 1) If a direct HTML-discovered original subtitle URL was selected (e.g. xhaccess.com),
      //    download & convert it to .srt right next to the video!
      if ((task.subtitlePath == null || task.subtitlePath!.isEmpty) &&
          task.subtitleUrl != null &&
          task.subtitleUrl!.isNotEmpty &&
          task.filePath != null &&
          task.filePath!.isNotEmpty) {
        try {
          final vDir = p.dirname(task.filePath!);
          final vBase = p.basenameWithoutExtension(task.filePath!);
          final sLang = SubtitleAiService.normalizeLangCode(task.subtitleLang ?? 'en');
          final directSrtPath = p.join(vDir, '$vBase.$sLang.srt');
          task.subtitlePath = await SubtitleAiService.downloadDirectSubtitleToSrt(
            subtitleUrl: task.subtitleUrl!,
            outPath: directSrtPath,
            referer: task.referer ?? task.url,
            userAgent: task.userAgent,
          );
          await _saveHistory();
        } catch (_) {}
      }

      // 2) If original subtitle was downloaded AND user also asked to translate it via AI:
      //    translate the original .srt directly (fast & exact timestamps)!
      if (task.subtitlePath != null &&
          task.subtitlePath!.isNotEmpty &&
          task.generateAiSubtitles &&
          task.aiSubtitleLang != null &&
          task.aiSubtitleLang!.isNotEmpty &&
          hasAiSubtitlesConfigured) {
        final targetLang = SubtitleAiService.normalizeLangCode(task.aiSubtitleLang!);
        final origLang = SubtitleAiService.normalizeLangCode(task.subtitleLang ?? 'auto');
        if (targetLang != 'auto' && targetLang != origLang) {
          unawaited(_runTranslateExistingSrt(task, targetLang: targetLang, sourceLang: origLang));
        }
      } else {
        // 3) Generate AI subtitles from video audio if requested (or if native yt-dlp failed to fetch)
        final needsAiSubs = task.generateAiSubtitles ||
            (task.subtitleLang != null && task.subtitleLang!.isNotEmpty);
        if (needsAiSubs &&
            (task.subtitlePath == null || task.subtitlePath!.isEmpty) &&
            hasAiSubtitlesConfigured) {
          final targetLang = task.generateAiSubtitles
              ? (task.aiSubtitleLang ?? defaultAiSubtitleLang)
              : SubtitleAiService.normalizeLangCode(task.subtitleLang!);
          unawaited(_runRequestedAiSubtitles(task, languageOverride: targetLang));
        }
      }

      // Trigger both OS-level notification and in-app completion banner
      if (!_completedController.isClosed) {
        _completedController.add(task);
      }
      final sizeLabel = res.fileSize > 0 ? ' • ${formatFileSize(res.fileSize)}' : '';
      unawaited(_engine.showCompletionNotification(
        title: 'Download Completed — VeloGrab',
        body: task.isPrivate
            ? '1 private file saved to Vault$sizeLabel'
            : '${task.title} (${task.ext.toUpperCase()}$sizeLabel)',
      ));
    } catch (e) {
      if (task.status == DownloadStatus.cancelled || task.status == DownloadStatus.paused) {
        return;
      }
      task.status = DownloadStatus.failed;
      task.speed = '';
      task.eta = '';
      task.error = e.toString().replaceFirst('Exception: ', '');
      task.statusLine = 'Download failed';
      await _saveHistory();
    } finally {
      _runningTaskIds.remove(task.id);
      notifyListeners();
      _pumpQueue();
    }
  }

  Future<void> _runTranslateExistingSrt(
    DownloadTask task, {
    required String targetLang,
    required String sourceLang,
  }) async {
    try {
      final origPath = task.subtitlePath;
      if (origPath == null || origPath.isEmpty || !File(origPath).existsSync()) return;
      task.statusLine = 'Translating original subtitle to ${targetLang.toUpperCase()}...';
      notifyListeners();
      final origText = await File(origPath).readAsString();
      final translated = await SubtitleAiService.translateSrtContent(
        srtContent: origText,
        targetLang: targetLang,
        sourceLang: sourceLang,
        groqApiKey: groqApiKey,
        cloudflareWorkerUrl: subtitleWorkerUrl,
        onStatus: (s) {
          task.statusLine = s;
          notifyListeners();
        },
      );
      final dir = p.dirname(origPath);
      final base = task.filePath != null && task.filePath!.isNotEmpty
          ? p.basenameWithoutExtension(task.filePath!)
          : p.basenameWithoutExtension(origPath);
      final outPath = p.join(dir, '$base.$targetLang.srt');
      await File(outPath).writeAsString('\uFEFF$translated\n', encoding: utf8);
      task.subtitlePath = outPath;
      task.statusLine = 'Completed • Translated SRT (${targetLang.toUpperCase()}) Ready';
      notifyListeners();
      await _saveHistory();
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      task.statusLine = 'Completed (Translate SRT: ${msg.length > 50 ? '${msg.substring(0, 50)}…' : msg})';
      notifyListeners();
    }
  }

  Future<void> _runRequestedAiSubtitles(DownloadTask task, {String? languageOverride}) async {
    try {
      task.statusLine = 'Generating AI Subtitles...';
      notifyListeners();
      await generateAiSubtitlesForTask(
        task,
        language: languageOverride ?? task.aiSubtitleLang ?? defaultAiSubtitleLang,
      );
      task.statusLine = 'Completed • AI Subtitles Ready';
      notifyListeners();
      await _saveHistory();
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      task.statusLine = 'Completed (AI Subs: ${msg.length > 55 ? '${msg.substring(0, 55)}…' : msg})';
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
          event.line.toLowerCase().contains('converting') ||
          event.line.toLowerCase().contains('embedding')) {
        task.status = DownloadStatus.processing;
      }
    }
    notifyListeners();
  }

  /// Pauses an active or queued download while keeping partial (.part) files intact for Resume.
  Future<void> pauseDownload(String processId) async {
    final idx = downloads.indexWhere((d) => d.id == processId);
    if (idx == -1) return;
    final task = downloads[idx];
    if (!task.canPause) return;

    final wasRunning = _runningTaskIds.contains(processId);
    task.status = DownloadStatus.paused;
    task.speed = '';
    task.eta = '';
    task.statusLine = 'Paused';
    notifyListeners();

    if (wasRunning) {
      await _engine.cancelDownload(processId);
    }
    await _saveHistory();
    _pumpQueue();
  }

  /// Resumes a paused download seamlessly using yt-dlp --continue on the same filename.
  Future<void> resumeDownload(String processId) async {
    final idx = downloads.indexWhere((d) => d.id == processId);
    if (idx == -1) return;
    final task = downloads[idx];
    if (!task.canResume) return;

    task.status = DownloadStatus.queued;
    task.error = null;
    task.statusLine = 'Resuming...';
    notifyListeners();
    await _saveHistory();
    _pumpQueue();
  }

  /// Retries a cancelled or failed download from the beginning.
  Future<void> retryDownload(String processId) async {
    final idx = downloads.indexWhere((d) => d.id == processId);
    if (idx == -1) return;
    final task = downloads[idx];
    if (!task.canRetry) return;

    if (task.platform == 'Wi-Fi Beam' || isLanBeamUrl(task.url)) {
      downloads.removeAt(idx);
      notifyListeners();
      unawaited(receiveLanBeamFile(task.url));
      return;
    }

    // SRT-only / Translated-SRT tasks MUST retry via the subtitle-only pipeline (NEVER download video!)
    if (task.ext.toLowerCase() == 'srt') {
      final origLang = task.subtitleLang ?? task.aiSubtitleLang ?? 'en';
      final hasTranslateTarget = task.generateAiSubtitles &&
          task.aiSubtitleLang != null &&
          task.aiSubtitleLang!.isNotEmpty &&
          task.subtitleLang != null &&
          task.subtitleLang!.isNotEmpty &&
          (task.formatLabel.startsWith('Translated SRT') ||
              (task.subtitleUrl != null && task.subtitleUrl!.isNotEmpty));
      final useAiAudio = task.generateAiSubtitles && !hasTranslateTarget;

      task.status = DownloadStatus.downloading;
      task.progress = 10;
      task.speed = '';
      task.eta = '';
      task.downloadedText = '';
      task.error = null;
      task.statusLine = hasTranslateTarget
          ? 'Retrying original subtitle translation...'
          : (useAiAudio ? 'Retrying AI subtitle generation...' : 'Retrying .SRT subtitle download...');
      notifyListeners();
      await _saveHistory();

      final syntheticMedia = MediaInfo(
        url: task.url,
        webpageUrl: task.referer ?? task.url,
        id: task.id,
        title: task.title,
        thumbnail: task.thumbnail,
        duration: 0,
        durationString: task.durationString,
        uploader: '',
        channelUrl: '',
        viewCount: null,
        likeCount: null,
        commentCount: null,
        uploadDate: null,
        description: null,
        maxResolution: null,
        platform: task.platform,
        videoFormats: const [],
        audioFormats: const [],
        language: task.sourceLanguage,
        referer: task.referer,
        userAgent: task.userAgent,
      );

      unawaited(_executeSubtitleOnlyTask(
        task,
        syntheticMedia,
        langCode: origLang,
        useAi: useAiAudio,
        sourceTrackUrl: task.subtitleUrl,
        translateToLang: hasTranslateTarget ? task.aiSubtitleLang : null,
      ));
      return;
    }

    task.status = DownloadStatus.queued;
    task.progress = 0;
    task.speed = '';
    task.eta = '';
    task.downloadedText = '';
    task.error = null;
    task.statusLine = 'Queued...';
    notifyListeners();
    await _saveHistory();
    _pumpQueue();
  }

  Future<void> cancelDownload(String processId) async {
    final idx = downloads.indexWhere((d) => d.id == processId);
    String dir = '';
    String fName = '';
    if (idx != -1) {
      final task = downloads[idx];
      dir = task.outputDir.isNotEmpty ? task.outputDir : effectiveDownloadDir;
      fName = task.fileName;
      task.status = DownloadStatus.cancelled;
      task.speed = '';
      task.eta = '';
      task.statusLine = 'Cancelled';
      notifyListeners();
    }
    final beamClient = _activeBeamClients.remove(processId);
    final pushClient = _activePushClients.remove(processId);
    if (beamClient != null) {
      try {
        beamClient.close();
      } catch (_) {}
    } else if (pushClient != null) {
      try {
        pushClient.close(force: true);
      } catch (_) {}
    } else {
      await _engine.cancelDownload(processId);
      if (fName.isNotEmpty) {
        await _engine.cleanupPartialFiles(dir, fName);
      }
    }
    await _saveHistory();
    _pumpQueue();
  }

  Future<void> removeDownloadRecord(String id, {bool deleteFile = false}) async {
    final idx = downloads.indexWhere((d) => d.id == id);
    if (idx == -1) return;
    final task = downloads[idx];
    if (task.isActive) {
      final beamClient = _activeBeamClients.remove(id);
      if (beamClient != null) {
        try {
          beamClient.close();
        } catch (_) {}
      } else {
        await _engine.cancelDownload(id);
      }
    }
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

  Future<void> clearCompletedHistory({bool privateOnly = false}) async {
    downloads.removeWhere((d) =>
        d.isPrivate == privateOnly &&
        (d.status == DownloadStatus.completed ||
            d.status == DownloadStatus.cancelled ||
            d.status == DownloadStatus.failed));
    notifyListeners();
    await _saveHistory();
  }

  Future<void> openFile(String path, {bool revealInFolder = false}) async {
    await _engine.openFileOrFolder(path, revealInFolder: revealInFolder);
  }

  /// Streams a file directly from VeloGrab Desktop over local Wi-Fi (zero internet data)
  /// when a `velograb_beam=1` QR code is scanned on mobile.
  Future<void> receiveLanBeamFile(String beamUrl) async {
    final uri = Uri.tryParse(beamUrl.trim());
    if (uri == null) return;

    final rawName = uri.queryParameters['name']?.trim();
    final expectedSize = int.tryParse(uri.queryParameters['size'] ?? '') ?? 0;
    final rawFileName = (rawName != null && rawName.isNotEmpty)
        ? rawName
        : 'VeloGrab_Beam_${DateTime.now().millisecondsSinceEpoch}.mp4';

    final extRaw = p.extension(rawFileName).replaceFirst('.', '').toLowerCase();
    final ext = extRaw.isNotEmpty ? extRaw : 'mp4';
    final baseRaw = p.basenameWithoutExtension(rawFileName);
    final safeBase = sanitizeFileName(baseRaw.isNotEmpty ? baseRaw : 'VeloGrab_Beam');
    final finalFileName = '$safeBase.$ext';
    final isAudio = _audioExtensions.contains(ext);

    final dirPath = resolveCategorizedOutputDir(isAudio: isAudio);
    final taskId = 'beam_${DateTime.now().millisecondsSinceEpoch}';
    final task = DownloadTask(
      id: taskId,
      url: beamUrl.trim(),
      title: baseRaw.isNotEmpty ? baseRaw : finalFileName,
      thumbnail: null,
      platform: 'Wi-Fi Beam',
      formatLabel: 'Local Wi-Fi Beam',
      ext: ext,
      resolution: 'Original',
      outputDir: dirPath,
      fileName: safeBase,
      isMp3: isAudio,
      status: DownloadStatus.downloading,
      progress: 0,
      totalSizeText: expectedSize > 0 ? formatFileSize(expectedSize) : '',
      statusLine: 'Connecting to PC over local Wi-Fi...',
    );

    downloads.insert(0, task);
    navigateToDownloadsVersion++;
    notifyListeners();
    unawaited(_saveHistory());

    if (dirPath.isEmpty) {
      task.status = DownloadStatus.failed;
      task.error = 'Download folder is not ready yet.';
      task.statusLine = 'Transfer failed';
      notifyListeners();
      await _saveHistory();
      return;
    }

    final client = http.Client();
    _activeBeamClients[taskId] = client;
    IOSink? sink;
    File? outFile;

    try {
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      outFile = File(p.join(dirPath, finalFileName));
      sink = outFile.openWrite();

      final request = http.Request('GET', uri);
      final response = await client.send(request).timeout(const Duration(seconds: 15));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('PC Beam server returned HTTP ${response.statusCode}. Make sure the QR dialog is still open on PC.');
      }

      final totalBytes = (response.contentLength != null && response.contentLength! > 0)
          ? response.contentLength!
          : expectedSize;
      if (totalBytes > 0) {
        task.totalSizeText = formatFileSize(totalBytes);
      }
      task.statusLine = 'Beaming over local Wi-Fi...';
      notifyListeners();

      int received = 0;
      final startedAt = DateTime.now();
      int lastEmitMs = 0;

      await for (final chunk in response.stream) {
        if (task.status == DownloadStatus.cancelled) {
          throw Exception('Cancelled');
        }
        sink.add(chunk);
        received += chunk.length;

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastEmitMs >= 150) {
          lastEmitMs = nowMs;
          final elapsedSec = DateTime.now().difference(startedAt).inMilliseconds / 1000.0;
          final bytesPerSec = elapsedSec > 0.05 ? (received / elapsedSec) : 0.0;

          if (totalBytes > 0) {
            task.progress = ((received / totalBytes) * 100.0).clamp(0.0, 99.9);
            if (bytesPerSec > 0) {
              final remSec = ((totalBytes - received) / bytesPerSec).round();
              task.eta = formatDuration(remSec < 0 ? 0 : remSec);
            }
          }
          task.downloadedText = formatFileSize(received);
          if (bytesPerSec >= 1024 * 1024) {
            task.speed = '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
          } else if (bytesPerSec >= 1024) {
            task.speed = '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
          }
          task.statusLine = 'Receiving via local Wi-Fi...';
          notifyListeners();
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (task.status == DownloadStatus.cancelled) {
        try {
          if (await outFile.exists()) await outFile.delete();
        } catch (_) {}
        return;
      }

      final savedSize = await outFile.length();
      task.status = DownloadStatus.completed;
      task.progress = 100.0;
      task.speed = '';
      task.eta = '';
      task.filePath = outFile.path;
      task.fileSize = savedSize;
      task.downloadedText = formatFileSize(savedSize);
      task.totalSizeText = formatFileSize(savedSize);
      task.statusLine = 'Completed';
      await _recordDataUsage(savedSize, isLocalBeam: true, countAsFile: true);
      notifyListeners();
      await _saveHistory();
      unawaited(_computeAndAttachSha256(task));

      await _engine.notifyMediaSaved(outFile.path);
      if (!_completedController.isClosed) {
        _completedController.add(task);
      }
      final sizeLabel = savedSize > 0 ? ' • ${formatFileSize(savedSize)}' : '';
      unawaited(_engine.showCompletionNotification(
        title: 'Wi-Fi Beam Received — VeloGrab',
        body: '${task.title} (${task.ext.toUpperCase()}$sizeLabel)',
      ));
    } catch (e) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (outFile != null && await outFile.exists()) {
          await outFile.delete();
        }
      } catch (_) {}
      if (task.status != DownloadStatus.cancelled) {
        task.status = DownloadStatus.failed;
        task.speed = '';
        task.eta = '';
        final raw = e.toString().replaceFirst('Exception: ', '');
        task.error = raw.contains('SocketException') || raw.contains('TimeoutException')
            ? 'Could not reach PC. Ensure both devices are on the same Wi-Fi and the Beam QR dialog is open.'
            : raw;
        task.statusLine = 'Wi-Fi Beam failed';
        notifyListeners();
        await _saveHistory();
      }
    } finally {
      _activeBeamClients.remove(taskId);
      try {
        client.close();
      } catch (_) {}
    }
  }

  /// Launches the native Android QR scanner and returns the raw scanned URL (if any).
  Future<String?> scanQrForRawUrl() async {
    final scanned = await _engine.scanQrCode();
    if (scanned == null || scanned.trim().isEmpty) return null;
    final urlMatch = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(scanned);
    return urlMatch?.group(0)?.trim();
  }

  /// Records a file received over Local Wi-Fi Beam (Phone -> PC) into Download Center & stats.
  Future<void> recordReceivedBeamFile(LanBeamReceivedFile received) async {
    final extRaw = p.extension(received.fileName).replaceFirst('.', '').toLowerCase();
    final ext = extRaw.isNotEmpty ? extRaw : 'mp4';
    final base = p.basenameWithoutExtension(received.fileName);
    final isAudio = ext == 'mp3' || ext == 'm4a' || ext == 'wav' || ext == 'flac' || ext == 'aac';

    final task = DownloadTask(
      id: 'beam_rx_${DateTime.now().millisecondsSinceEpoch}',
      url: received.filePath,
      title: base.isNotEmpty ? base : received.fileName,
      thumbnail: null,
      platform: 'Wi-Fi Beam',
      formatLabel: 'Received from Phone',
      ext: ext,
      resolution: 'Original',
      outputDir: p.dirname(received.filePath),
      fileName: base,
      isMp3: isAudio,
      status: DownloadStatus.completed,
      progress: 100.0,
      filePath: received.filePath,
      fileSize: received.fileSize,
      downloadedText: formatFileSize(received.fileSize),
      totalSizeText: formatFileSize(received.fileSize),
      statusLine: 'Completed',
    );

    downloads.insert(0, task);
    await _recordDataUsage(received.fileSize, isLocalBeam: true, countAsFile: true);
    await _saveHistory();
    unawaited(_computeAndAttachSha256(task));
    await _engine.notifyMediaSaved(received.filePath);

    if (!_completedController.isClosed) {
      _completedController.add(task);
    }
    final sizeLabel = received.fileSize > 0 ? ' • ${formatFileSize(received.fileSize)}' : '';
    unawaited(_engine.showCompletionNotification(
      title: 'Wi-Fi Beam Received — VeloGrab',
      body: '${task.title} (${task.ext.toUpperCase()}$sizeLabel)',
    ));
  }

  /// Streams a local file from Phone -> PC over local Wi-Fi when scanning a Desktop Receive QR
  /// (`velograb_push=1`), showing live transfer speed/progress in Download Center.
  Future<void> pushFileToLanBeamReceiver({
    required String pushUrl,
    required String filePath,
    required String title,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('File not found on device: $filePath');
    }
    final baseUri = Uri.tryParse(pushUrl.trim());
    if (baseUri == null) {
      throw Exception('Invalid PC Receive QR link.');
    }

    final fileName = p.basename(filePath);
    final fileSize = await file.length();
    final extRaw = p.extension(fileName).replaceFirst('.', '').toLowerCase();
    final ext = extRaw.isNotEmpty ? extRaw : 'mp4';
    final isAudio = ext == 'mp3' || ext == 'm4a' || ext == 'wav' || ext == 'flac' || ext == 'aac';

    final targetUri = baseUri.replace(queryParameters: {
      ...baseUri.queryParameters,
      'name': fileName,
      'size': '$fileSize',
    });

    final taskId = 'beam_tx_${DateTime.now().millisecondsSinceEpoch}';
    final task = DownloadTask(
      id: taskId,
      url: pushUrl.trim(),
      title: title.trim().isNotEmpty ? title.trim() : p.basenameWithoutExtension(fileName),
      thumbnail: null,
      platform: 'Wi-Fi Beam',
      formatLabel: 'Beaming to PC',
      ext: ext,
      resolution: 'Original',
      outputDir: p.dirname(filePath),
      fileName: p.basenameWithoutExtension(fileName),
      isMp3: isAudio,
      status: DownloadStatus.downloading,
      progress: 0,
      totalSizeText: formatFileSize(fileSize),
      statusLine: 'Connecting to PC over local Wi-Fi...',
    );

    downloads.insert(0, task);
    navigateToDownloadsVersion++;
    notifyListeners();
    unawaited(_saveHistory());

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    _activePushClients[taskId] = client;

    try {
      final req = await client.postUrl(targetUri);
      req.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream')
        ..set('X-File-Name', Uri.encodeComponent(fileName));
      req.contentLength = fileSize;

      int sent = 0;
      final startedAt = DateTime.now();
      int lastEmitMs = 0;

      await for (final chunk in file.openRead()) {
        if (task.status == DownloadStatus.cancelled) {
          throw Exception('Cancelled');
        }
        req.add(chunk);
        sent += chunk.length;
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastEmitMs >= 150) {
          lastEmitMs = nowMs;
          final elapsedSec = DateTime.now().difference(startedAt).inMilliseconds / 1000.0;
          final bytesPerSec = elapsedSec > 0.05 ? (sent / elapsedSec) : 0.0;
          if (fileSize > 0) {
            task.progress = ((sent / fileSize) * 100.0).clamp(0.0, 99.9);
            if (bytesPerSec > 0) {
              final remSec = ((fileSize - sent) / bytesPerSec).round();
              task.eta = formatDuration(remSec < 0 ? 0 : remSec);
            }
          }
          task.downloadedText = formatFileSize(sent);
          if (bytesPerSec >= 1024 * 1024) {
            task.speed = '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
          } else if (bytesPerSec >= 1024) {
            task.speed = '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
          }
          task.statusLine = 'Beaming to PC over local Wi-Fi...';
          notifyListeners();
        }
      }

      final resp = await req.close().timeout(const Duration(seconds: 30));
      await resp.drain<void>();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('PC rejected transfer (HTTP ${resp.statusCode}). Keep the Receive QR dialog open on PC.');
      }

      if (task.status == DownloadStatus.cancelled) return;

      task.status = DownloadStatus.completed;
      task.progress = 100.0;
      task.speed = '';
      task.eta = '';
      task.filePath = filePath;
      task.fileSize = fileSize;
      task.downloadedText = formatFileSize(fileSize);
      task.totalSizeText = formatFileSize(fileSize);
      task.statusLine = 'Beamed to PC';
      await _recordDataUsage(fileSize, isLocalBeam: true, countAsFile: false);
      notifyListeners();
      await _saveHistory();

      if (!_completedController.isClosed) {
        _completedController.add(task);
      }
      unawaited(_engine.showCompletionNotification(
        title: 'Beamed to PC — VeloGrab',
        body: '${task.title} (${formatFileSize(fileSize)})',
      ));
    } catch (e) {
      if (task.status != DownloadStatus.cancelled) {
        task.status = DownloadStatus.failed;
        task.speed = '';
        task.eta = '';
        final raw = e.toString().replaceFirst('Exception: ', '');
        task.error = raw.contains('SocketException') || raw.contains('TimeoutException')
            ? 'Could not reach PC. Ensure both devices are on the same Wi-Fi and "Receive from Phone" is open on PC.'
            : raw;
        task.statusLine = 'Wi-Fi Beam failed';
        notifyListeners();
        await _saveHistory();
      }
    } finally {
      _activePushClients.remove(taskId);
      try {
        client.close();
      } catch (_) {}
    }
  }

  // ===========================================================================
  // Creator / Playlist Watchlist (Auto-Check New Uploads)
  // ===========================================================================

  Future<void> _saveWatchlist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _watchlistKey,
        jsonEncode(watchlist.map((w) => w.toJson()).toList()),
      );
    } catch (_) {}
  }

  bool isInWatchlist(String rawUrl) {
    final norm = WatchlistItem.normalizeSourceUrl(rawUrl).normalizedUrl.toLowerCase();
    return watchlist.any((w) => w.url.toLowerCase() == norm);
  }

  Future<WatchlistItem> addToWatchlist(
    String rawUrl, {
    String? fallbackTitle,
    String? fallbackThumbnail,
  }) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || !RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed)) {
      throw Exception('Please enter a valid YouTube Channel or Playlist URL.');
    }

    final norm = WatchlistItem.normalizeSourceUrl(trimmed);
    refreshingWatchlist = true;
    watchlistError = null;
    notifyListeners();

    try {
      final pl = await _engine.extractPlaylist(
        norm.normalizedUrl,
        forceRefresh: true,
        maxItems: 15,
      );
      final videos = pl.entries
          .map((e) => WatchlistVideo(
                id: e.id,
                title: e.title,
                url: e.url,
                thumbnail: e.thumbnail,
                durationString: e.durationString,
                uploader: e.uploader.isNotEmpty ? e.uploader : pl.uploader,
              ))
          .toList();

      final existingIdx = watchlist.indexWhere(
        (w) => w.url.toLowerCase() == norm.normalizedUrl.toLowerCase(),
      );

      if (existingIdx != -1) {
        final item = watchlist[existingIdx];
        item.title = pl.title.isNotEmpty ? pl.title : (fallbackTitle ?? item.title);
        if (pl.uploader.isNotEmpty) item.uploader = pl.uploader;
        if (pl.thumbnail != null) item.thumbnail = pl.thumbnail;
        item.latestVideos = videos;
        item.lastCheckedAt = DateTime.now();
        await _saveWatchlist();
        return item;
      }

      final created = WatchlistItem(
        id: 'wl_${DateTime.now().millisecondsSinceEpoch}',
        url: norm.normalizedUrl,
        title: (fallbackTitle != null && fallbackTitle.trim().isNotEmpty && pl.title == 'YouTube Playlist')
            ? fallbackTitle.trim()
            : (pl.title.isNotEmpty ? pl.title : (fallbackTitle ?? 'Followed Creator')),
        uploader: pl.uploader.isNotEmpty ? pl.uploader : (fallbackTitle ?? ''),
        thumbnail: pl.thumbnail ?? fallbackThumbnail ?? (videos.isNotEmpty ? videos.first.thumbnail : null),
        kind: norm.kind,
        lastCheckedAt: DateTime.now(),
        // Mark current uploads as seen on first follow so only future uploads trigger NEW badges
        seenVideoIds: videos.map((v) => v.id).where((id) => id.isNotEmpty).toList(),
        latestVideos: videos,
      );
      watchlist.insert(0, created);
      await _saveWatchlist();
      return created;
    } catch (e) {
      watchlistError = e.toString().replaceFirst('Exception: ', '');
      rethrow;
    } finally {
      refreshingWatchlist = false;
      notifyListeners();
    }
  }

  Future<int> checkSingleWatchlistItem(String id) async {
    final idx = watchlist.indexWhere((w) => w.id == id);
    if (idx == -1) return 0;
    final item = watchlist[idx];

    refreshingWatchlist = true;
    watchlistError = null;
    notifyListeners();

    try {
      final pl = await _engine.extractPlaylist(
        item.url,
        forceRefresh: true,
        maxItems: 15,
      );
      final videos = pl.entries
          .map((e) => WatchlistVideo(
                id: e.id,
                title: e.title,
                url: e.url,
                thumbnail: e.thumbnail,
                durationString: e.durationString,
                uploader: e.uploader.isNotEmpty ? e.uploader : pl.uploader,
              ))
          .toList();

      if (pl.title.isNotEmpty) item.title = pl.title;
      if (pl.uploader.isNotEmpty) item.uploader = pl.uploader;
      if (pl.thumbnail != null) item.thumbnail = pl.thumbnail;
      item.latestVideos = videos;
      item.lastCheckedAt = DateTime.now();
      await _saveWatchlist();
      return item.newCount;
    } catch (e) {
      watchlistError = e.toString().replaceFirst('Exception: ', '');
      return 0;
    } finally {
      refreshingWatchlist = false;
      notifyListeners();
    }
  }

  Future<int> checkAllWatchlistUpdates({bool silent = false}) async {
    if (refreshingWatchlist || watchlist.isEmpty) return 0;
    refreshingWatchlist = true;
    if (!silent) watchlistError = null;
    notifyListeners();

    int totalFound = 0;
    try {
      for (final item in List<WatchlistItem>.from(watchlist)) {
        try {
          final pl = await _engine.extractPlaylist(
            item.url,
            forceRefresh: true,
            maxItems: 15,
          );
          final videos = pl.entries
              .map((e) => WatchlistVideo(
                    id: e.id,
                    title: e.title,
                    url: e.url,
                    thumbnail: e.thumbnail,
                    durationString: e.durationString,
                    uploader: e.uploader.isNotEmpty ? e.uploader : pl.uploader,
                  ))
              .toList();
          if (pl.title.isNotEmpty) item.title = pl.title;
          if (pl.uploader.isNotEmpty) item.uploader = pl.uploader;
          if (pl.thumbnail != null) item.thumbnail = pl.thumbnail;
          item.latestVideos = videos;
          item.lastCheckedAt = DateTime.now();
          totalFound += item.newCount;
        } catch (e) {
          if (!silent) {
            watchlistError = e.toString().replaceFirst('Exception: ', '');
          }
        }
      }
      await _saveWatchlist();
      if (totalFound > 0) {
        unawaited(_engine.showCompletionNotification(
          title: 'New Uploads Found — VeloGrab',
          body: '$totalFound new video${totalFound > 1 ? 's' : ''} ready in your Watchlist!',
        ));
      }
      return totalFound;
    } finally {
      refreshingWatchlist = false;
      notifyListeners();
    }
  }

  Future<void> markWatchlistItemSeen(String id) async {
    final idx = watchlist.indexWhere((w) => w.id == id);
    if (idx == -1) return;
    final item = watchlist[idx];
    for (final v in item.latestVideos) {
      if (v.id.isNotEmpty && !item.seenVideoIds.contains(v.id)) {
        item.seenVideoIds.add(v.id);
      }
    }
    notifyListeners();
    await _saveWatchlist();
  }

  Future<void> removeWatchlistItem(String id) async {
    watchlist.removeWhere((w) => w.id == id);
    notifyListeners();
    await _saveWatchlist();
  }

  Future<int> downloadWatchlistVideos(
    List<WatchlistVideo> videos,
    MediaFormat preset, {
    String? watchlistItemId,
  }) async {
    if (videos.isEmpty) return 0;
    final dir = resolveCategorizedOutputDir(isAudio: isAudioFormat(preset));
    final baseTs = DateTime.now().millisecondsSinceEpoch;

    for (int i = videos.length - 1; i >= 0; i--) {
      final v = videos[i];
      final task = DownloadTask(
        id: 'wl_dl_${baseTs}_${i}_${v.id}',
        url: v.url,
        title: v.title,
        thumbnail: v.thumbnail,
        platform: 'YouTube',
        formatLabel: preset.label,
        ext: preset.ext,
        durationString: v.durationString,
        resolution: preset.resolution.isNotEmpty ? preset.resolution : preset.quality,
        outputDir: dir,
        fileName: sanitizeFileName(v.title),
        formatSelector: preset.formatSelector,
        isMp3: preset.isMp3,
        mp3Bitrate: preset.mp3Bitrate,
        needsMerge: preset.needsMerge,
        isHls: preset.isHls,
        status: DownloadStatus.queued,
        progress: 0,
        statusLine: 'Queued...',
      );
      downloads.insert(0, task);
    }

    if (watchlistItemId != null) {
      final idx = watchlist.indexWhere((w) => w.id == watchlistItemId);
      if (idx != -1) {
        final item = watchlist[idx];
        for (final v in videos) {
          if (v.id.isNotEmpty && !item.seenVideoIds.contains(v.id)) {
            item.seenVideoIds.add(v.id);
          }
        }
        unawaited(_saveWatchlist());
      }
    }

    notifyListeners();
    unawaited(_saveHistory());
    _pumpQueue();
    return videos.length;
  }

  /// Launches the native Android QR scanner and auto-extracts any scanned URL
  /// (or starts a local Wi-Fi File Beam transfer if a Beam QR is scanned).
  Future<String?> scanQrAndExtract() async {
    final scanned = await _engine.scanQrCode();
    if (scanned == null || scanned.trim().isEmpty) return null;
    final urlMatch = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(scanned);
    if (urlMatch == null) return null;
    final url = urlMatch.group(0)!.trim();
    if (VeloShareClient.getVeloShareMode(url) != null) {
      pendingVeloShareQrUrl = url;
      navigateToShareVersion++;
      notifyListeners();
      return url;
    }
    if (isLanBeamPushUrl(url)) {
      return url;
    }
    _handleIncomingSharedText(url);
    return url;
  }

  /// Downloads the highest-resolution thumbnail image (trying YouTube maxresdefault first)
  /// to the target folder and indexes it in Android Gallery if on mobile.
  Future<String> saveThumbnail(MediaInfo media, {String? overrideOutputDir}) async {
    final thumbUrl = media.thumbnail?.trim() ?? '';
    if (thumbUrl.isEmpty) {
      throw Exception('No thumbnail image available for this video.');
    }

    final dirPath = (overrideOutputDir != null && overrideOutputDir.trim().isNotEmpty)
        ? overrideOutputDir.trim()
        : effectiveDownloadDir;
    if (dirPath.isEmpty) {
      throw Exception('Download folder is not ready yet.');
    }
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final headers = <String, String>{
      'User-Agent': media.userAgent ??
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
              '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      if (media.referer != null && media.referer!.isNotEmpty) 'Referer': media.referer!,
    };

    http.Response? resp;
    // Try uncompressed 1280x720 YouTube maxresdefault first
    if (media.platform == 'YouTube' && media.id != null && media.id!.isNotEmpty) {
      try {
        final maxRes = await http
            .get(Uri.parse('https://i.ytimg.com/vi/${media.id}/maxresdefault.jpg'), headers: headers)
            .timeout(const Duration(seconds: 10));
        if (maxRes.statusCode == 200 && maxRes.bodyBytes.length > 10000) {
          resp = maxRes;
        }
      } catch (_) {}
    }

    resp ??= await http.get(Uri.parse(thumbUrl), headers: headers).timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300 || resp.bodyBytes.isEmpty) {
      throw Exception('Failed to download thumbnail (HTTP ${resp.statusCode}).');
    }

    final contentType = (resp.headers['content-type'] ?? '').toLowerCase();
    String ext = 'jpg';
    if (contentType.contains('png') || thumbUrl.toLowerCase().contains('.png')) {
      ext = 'png';
    } else if (contentType.contains('webp') || thumbUrl.toLowerCase().contains('.webp')) {
      ext = 'webp';
    }

    final baseName = sanitizeFileName(media.title);
    final filePath = p.join(dirPath, '$baseName - thumbnail.$ext');
    await File(filePath).writeAsBytes(resp.bodyBytes);
    await _recordDataUsage(resp.bodyBytes.length, isLocalBeam: false, countAsFile: false);
    await _engine.notifyMediaSaved(filePath);
    return filePath;
  }

  @override
  void dispose() {
    _scheduleTimer?.cancel();
    _vaultAutoLockTimer?.cancel();
    for (final client in _activeBeamClients.values) {
      try {
        client.close();
      } catch (_) {}
    }
    _activeBeamClients.clear();
    for (final client in _activePushClients.values) {
      try {
        client.close(force: true);
      } catch (_) {}
    }
    _activePushClients.clear();
    _progressSub?.cancel();
    _sharedSub?.cancel();
    _incomingShareFilesSub?.cancel();
    _radarDevicesSub?.cancel();
    _radarProgressSub?.cancel();
    unawaited(radarService.dispose());
    unawaited(BluetoothQuickShareChannel.stopServer());
    _completedController.close();
    _engine.dispose();
    super.dispose();
  }
}
