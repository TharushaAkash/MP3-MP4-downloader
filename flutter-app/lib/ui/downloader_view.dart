import 'dart:io';
import 'dart:ui';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_strings.dart';
import '../models/media_info.dart';
import '../services/format_parser.dart';
import '../services/license_service.dart';
import '../services/subtitle_ai_service.dart';
import '../services/velo_share_server.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';
import 'error_prompt.dart';
import 'pro_upgrade_dialog.dart';
import 'qr_link_dialog.dart';
import 'sniffer_dialog.dart';
import 'vault_pin_dialog.dart';

class DownloaderView extends StatefulWidget {
  final AppController controller;
  final VoidCallback onNavigateToDownloads;
  final GlobalKey? extractDockKey;

  const DownloaderView({
    super.key,
    required this.controller,
    required this.onNavigateToDownloads,
    this.extractDockKey,
  });

  @override
  State<DownloaderView> createState() => _DownloaderViewState();
}

class _DownloaderViewState extends State<DownloaderView> with WidgetsBindingObserver {
  final _urlController = TextEditingController();
  String _activeTab = 'Video';
  bool _showDescription = false;
  int _lastSyncedSharedVersion = -1;
  int _selectedPlaylistPresetIndex = 0;
  String? _customVideoSaveDir;
  String? _detectedClipboardUrl;
  bool _saveToPrivateVault = false;
  DateTime? _scheduledAt;
  String? _dismissedClipboardUrl;
  bool _savingThumbnail = false;
  bool _downloadSubtitles = false;
  String _selectedSubtitleLang = 'en';
  bool _embedSubtitles = false;
  bool _requestAiSubtitles = false;
  bool _translateOriginalSub = false;
  String _selectedAiSubtitleLang = 'si';
  String _srtTabSelectedTrackCode = '';
  String _srtTabTargetLang = 'si';
  bool _enableTrim = false;
  int _trimStartSec = 0;
  int _trimEndSec = 0;
  bool _revealSensitivePreview = false;
  bool _manualShieldPreview = false;
  bool _useDiscreetFileName = false;
  bool _revealInputUrl = false;
  int _batchPresetIndex = 0;
  bool _batchExtractingAll = false;
  bool _batchCancelRequested = false;
  int _batchProgressDone = 0;
  int _batchProgressTotal = 0;

  static const List<MediaFormat> _playlistPresets = [
    MediaFormat(
      formatId: 'pl_best_mp4',
      formatSelector: 'bestvideo[vcodec^=avc1]+bestaudio[ext=m4a]/bestvideo[ext=mp4]+bestaudio[ext=m4a]/bestvideo+bestaudio/best',
      quality: 'Best MP4',
      label: 'Best Quality MP4',
      badge: 'Best',
      resolution: 'Best HD',
      height: 1080,
      fps: null,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: 'H.264',
      acodec: 'AAC',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: true,
      isHls: false,
      isMp3: false,
    ),
    MediaFormat(
      formatId: 'pl_1080_mp4',
      formatSelector: 'bestvideo[height<=1080][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<=1080]+bestaudio/best[height<=1080]/best',
      quality: '1080p',
      label: 'Full HD (1080p)',
      badge: '1080p',
      resolution: '1080p',
      height: 1080,
      fps: null,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: 'H.264',
      acodec: 'AAC',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: true,
      isHls: false,
      isMp3: false,
    ),
    MediaFormat(
      formatId: 'pl_720_mp4',
      formatSelector: 'bestvideo[height<=720][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<=720]+bestaudio/best[height<=720]/best',
      quality: '720p',
      label: 'HD (720p)',
      badge: '720p',
      resolution: '720p',
      height: 720,
      fps: null,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: 'H.264',
      acodec: 'AAC',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: true,
      isHls: false,
      isMp3: false,
    ),
    MediaFormat(
      formatId: 'pl_480_mp4',
      formatSelector: 'bestvideo[height<=480][ext=mp4]+bestaudio[ext=m4a]/bestvideo[height<=480]+bestaudio/best[height<=480]/best',
      quality: '480p',
      label: 'Standard (480p)',
      badge: '480p',
      resolution: '480p',
      height: 480,
      fps: null,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: 'H.264',
      acodec: 'AAC',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: true,
      isHls: false,
      isMp3: false,
    ),
    MediaFormat(
      formatId: 'pl_mp3_320',
      formatSelector: 'bestaudio/best',
      quality: '320 kbps',
      label: 'MP3 320 kbps',
      badge: 'MP3',
      resolution: '320 kbps',
      height: 0,
      fps: null,
      bitrate: 320,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 320,
    ),
    MediaFormat(
      formatId: 'pl_mp3_192',
      formatSelector: 'bestaudio/best',
      quality: '192 kbps',
      label: 'MP3 192 kbps',
      badge: 'MP3',
      resolution: '192 kbps',
      height: 0,
      fps: null,
      bitrate: 192,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 192,
    ),
    MediaFormat(
      formatId: 'pl_mp3_128',
      formatSelector: 'bestaudio/best',
      quality: '128 kbps',
      label: 'MP3 128 kbps',
      badge: 'MP3',
      resolution: '128 kbps',
      height: 0,
      fps: null,
      bitrate: 128,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 128,
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncSharedUrlIfNeeded();
    widget.controller.addListener(_syncSharedUrlIfNeeded);
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkClipboardForUrl());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkClipboardForUrl();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // Automatically re-blur sensitive preview before app switcher snapshot!
      if (_revealSensitivePreview && mounted) {
        setState(() => _revealSensitivePreview = false);
      }
    }
  }

  Future<void> _checkClipboardForUrl() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final raw = data?.text?.trim() ?? '';
      if (raw.isEmpty) return;
      final match = RegExp(r'https?://[^\s]+', caseSensitive: false).firstMatch(raw);
      if (match == null) return;
      final url = match.group(0)!.trim();
      final uri = Uri.tryParse(url);
      if (uri == null || uri.host.isEmpty) return;

      final currentTyped = _urlController.text.trim();
      if (url == currentTyped || url == _dismissedClipboardUrl) return;
      if (mounted) {
        setState(() => _detectedClipboardUrl = url);
      }
    } catch (_) {}
  }

  String _clipboardSourceLabel(String url) {
    final host = (Uri.tryParse(url)?.host ?? '').toLowerCase();
    if (host.contains('youtube.com') || host == 'youtu.be') {
      return isYouTubePlaylistUrl(url) ? 'YouTube Playlist' : 'YouTube';
    }
    if (host.contains('facebook.com') || host.contains('fb.watch')) return 'Facebook';
    if (host.contains('instagram.com')) return 'Instagram';
    if (host.contains('tiktok.com')) return 'TikTok';
    if (host.contains('twitter.com') || host == 'x.com') return 'X / Twitter';
    if (host.contains('vimeo.com')) return 'Vimeo';
    if (host.contains('soundcloud.com')) return 'SoundCloud';
    return host.replaceFirst(RegExp(r'^www\.'), '');
  }

  void _syncSharedUrlIfNeeded() {
    final c = widget.controller;
    if (c.sharedUrlVersion != _lastSyncedSharedVersion && c.currentInputUrl.isNotEmpty) {
      _lastSyncedSharedVersion = c.sharedUrlVersion;
      if (_urlController.text != c.currentInputUrl) {
        _urlController.text = c.currentInputUrl;
        _customVideoSaveDir = null;
        _detectedClipboardUrl = null;
        _scheduledAt = null;
        _saveToPrivateVault = c.autoVaultAdultSites &&
            c.hasVaultPin &&
            AppController.isLikelyPrivateSite(c.currentInputUrl);
      }
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_syncSharedUrlIfNeeded);
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pickLinksTxtFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['txt'],
        dialogTitle: 'Select a .txt file containing video/audio links',
      );
      if (result == null || result.files.isEmpty) return;
      final filePath = result.files.first.path;
      if (filePath == null || filePath.isEmpty) return;
      final count = await widget.controller.importLinksFromTxtFile(filePath);
      if (!mounted) return;
      if (count == 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No valid HTTP/HTTPS links found in that .txt file.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else if (count == 1) {
        final single = widget.controller.importedBatchLinks.first;
        widget.controller.clearImportedBatchLinks();
        _triggerExtract(single);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Imported $count links from ${p.basename(filePath)}'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not read .txt file: $e'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _extractAndQueueAllBatchLinks() async {
    final c = widget.controller;
    final links = List<String>.from(c.importedBatchLinks);
    if (links.isEmpty || _batchExtractingAll) return;
    final preset = _playlistPresets[_batchPresetIndex.clamp(0, _playlistPresets.length - 1)];
    if (LicenseService.isFormatPro(preset) && !await _ensurePro('Full HD / 4K / 320 kbps Batch Download')) {
      return;
    }

    setState(() {
      _batchExtractingAll = true;
      _batchCancelRequested = false;
      _batchProgressDone = 0;
      _batchProgressTotal = links.length;
    });

    int queued = 0;
    int failed = 0;
    for (int i = 0; i < links.length; i++) {
      if (!mounted || _batchCancelRequested) break;
      final url = links[i];
      try {
        await c.extract(url);
        if (!mounted || _batchCancelRequested) break;
        final media = c.currentMedia;
        if (media != null) {
          final isSensitive = AppController.isSensitiveMedia(media);
          await c.startDownload(
            media,
            preset,
            overrideOutputDir: _customVideoSaveDir,
            isPrivate: _saveToPrivateVault || isSensitive,
          );
          queued++;
        } else {
          failed++;
        }
      } catch (_) {
        if (_batchCancelRequested) break;
        failed++;
      }
      if (mounted) {
        setState(() => _batchProgressDone = i + 1);
      }
    }

    final wasCancelled = _batchCancelRequested;
    if (mounted) {
      setState(() {
        _batchExtractingAll = false;
        _batchCancelRequested = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            wasCancelled
                ? 'Stopped batch import ($queued of ${links.length} queued)'
                : (failed == 0
                    ? 'Queued $queued downloads from ${c.importedBatchSourceName ?? '.txt file'}'
                    : 'Queued $queued downloads ($failed failed to extract)'),
          ),
          behavior: SnackBarBehavior.floating,
          action: SnackBarAction(
            label: 'Downloads',
            onPressed: widget.onNavigateToDownloads,
          ),
        ),
      );
    }
  }

  void _stopBatchExtraction() {
    if (!_batchExtractingAll) return;
    setState(() => _batchCancelRequested = true);
    widget.controller.cancelExtract();
  }

  Widget _buildImportedBatchCard(AppController c) {
    final links = c.importedBatchLinks;
    final sourceName = c.importedBatchSourceName ?? 'links.txt';
    final selectedPreset = _playlistPresets[_batchPresetIndex.clamp(0, _playlistPresets.length - 1)];

    return GlassCard(
      padding: const EdgeInsets.all(14),
      radius: 20,
      tintColor: AppTheme.primary.withValues(alpha: 0.08),
      borderColor: AppTheme.primary.withValues(alpha: 0.34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  gradient: AppTheme.primaryGradient,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.description_rounded, size: 18, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$sourceName • ${links.length} links',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      _batchExtractingAll
                          ? 'Extracting & queueing $_batchProgressDone / $_batchProgressTotal...'
                          : 'Tap any link to extract individually, or queue all at once',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              if (!_batchExtractingAll)
                IconButton(
                  tooltip: 'Clear batch list',
                  onPressed: c.clearImportedBatchLinks,
                  icon: Icon(Icons.close_rounded, size: 18, color: AppTheme.textSecondary),
                ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: List.generate(_playlistPresets.length, (idx) {
                final pItem = _playlistPresets[idx];
                final active = idx == _batchPresetIndex;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      pItem.quality,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                    selected: active,
                    onSelected: _batchExtractingAll ? null : (_) => setState(() => _batchPresetIndex = idx),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: links.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: AppTheme.subtleBorder),
              itemBuilder: (context, idx) {
                final url = links[idx];
                final isSens = AppController.isSensitiveUrl(url);
                final displayUrl = isSens ? AppController.maskSensitiveUrl(url) : url;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Text(
                        '${idx + 1}.',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (isSens) ...[
                        const Icon(Icons.shield_rounded, size: 13.5, color: Color(0xFF9B8AFB)),
                        const SizedBox(width: 5),
                      ],
                      Expanded(
                        child: Text(
                          displayUrl,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: isSens ? const Color(0xFF9B8AFB) : AppTheme.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      TextButton(
                        onPressed: (_batchExtractingAll || c.extracting)
                            ? null
                            : () => _triggerExtract(url),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          minimumSize: const Size(0, 28),
                        ),
                        child: const Text('Extract', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                      ),
                      IconButton(
                        tooltip: 'Remove',
                        constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                        padding: EdgeInsets.zero,
                        onPressed: _batchExtractingAll ? null : () => c.removeImportedBatchLink(url),
                        icon: Icon(Icons.close_rounded, size: 15, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: (_batchExtractingAll || c.extracting) ? null : _extractAndQueueAllBatchLinks,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                  ),
                  icon: _batchExtractingAll
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.playlist_add_check_rounded, size: 18),
                  label: Text(
                    _batchExtractingAll
                        ? (_batchCancelRequested
                            ? 'Stopping...'
                            : 'Queueing $_batchProgressDone / $_batchProgressTotal...')
                        : 'Extract & Queue All (${links.length}) • ${selectedPreset.quality}',
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              if (_batchExtractingAll) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _batchCancelRequested ? null : _stopBatchExtraction,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.rose,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  ),
                  icon: const Icon(Icons.stop_rounded, size: 18),
                  label: const Text('Stop', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _pasteAndExtract() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _urlController.text = text;
    setState(() {});
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(text)) {
      await _triggerExtract(text);
    }
  }

  Future<void> _triggerExtract([
    String? overrideUrl,
    bool forceRefresh = false,
    String? referer,
    String? userAgent,
    bool forceSingleVideo = false,
  ]) async {
    final url = (overrideUrl ?? _urlController.text).trim();
    if (url.isEmpty) return;
    if (overrideUrl != null && referer == null) {
      _urlController.text = url;
    }
    final autoPrivate = widget.controller.autoVaultAdultSites &&
        widget.controller.hasVaultPin &&
        AppController.isLikelyPrivateSite(referer ?? url);
    setState(() {
      _showDescription = false;
      _customVideoSaveDir = null;
      _scheduledAt = null;
      _downloadSubtitles = false;
      _requestAiSubtitles = false;
      _enableTrim = false;
      _trimStartSec = 0;
      _trimEndSec = 0;
      _revealSensitivePreview = false;
      _manualShieldPreview = false;
      _useDiscreetFileName = false;
      _saveToPrivateVault = autoPrivate;
    });
    await widget.controller.extract(
      url,
      forceRefresh: forceRefresh,
      forceSingleVideo: forceSingleVideo,
      referer: referer,
      userAgent: userAgent,
    );
    final media = widget.controller.currentMedia;
    if (media != null && mounted) {
      final isSensitive = AppController.isSensitiveMedia(media);
      setState(() {
        _activeTab = media.videoFormats.isNotEmpty ? 'Video' : 'Audio';
        _selectedSubtitleLang = media.subtitles.isNotEmpty ? media.subtitles.first.code : 'en';
        _selectedAiSubtitleLang = widget.controller.defaultAiSubtitleLang;
        _trimStartSec = 0;
        _trimEndSec = media.duration > 0 ? media.duration : 60;
        _revealSensitivePreview = false;
        _manualShieldPreview = false;
        _useDiscreetFileName = isSensitive;
      });
    }
  }

  Future<void> _handleRefreshHome() async {
    final url = _urlController.text.trim();
    await widget.controller.refreshHome(url);
    if (!mounted) return;
    if (url.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Home & engine status refreshed'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _pickCustomSaveFolder() async {
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Choose Download Folder (This Video Only)',
    );
    if (selected != null && selected.trim().isNotEmpty && mounted) {
      setState(() => _customVideoSaveDir = selected.trim());
    }
  }

  Future<bool> _ensurePro(String featureName) async {
    if (widget.controller.isProActive) return true;
    return showProUpgradeDialog(
      context,
      controller: widget.controller,
      lockedFeatureName: featureName,
    );
  }

  Future<void> _togglePrivateVault(bool enable) async {
    if (enable && !await _ensurePro('Private Vault')) return;
    if (!mounted) return;
    if (enable && !widget.controller.hasVaultPin) {
      final created = await showVaultPinDialog(
        context,
        mode: VaultPinMode.setup,
        controller: widget.controller,
      );
      if (!mounted) return;
      if (!created) return;
    }
    setState(() => _saveToPrivateVault = enable);
  }

  String _formatScheduleLabel(DateTime dt) {
    final now = DateTime.now();
    final isToday = dt.year == now.year && dt.month == now.month && dt.day == now.day;
    final tomorrow = now.add(const Duration(days: 1));
    final isTomorrow = dt.year == tomorrow.year && dt.month == tomorrow.month && dt.day == tomorrow.day;
    final dayLabel = isToday ? 'Today' : (isTomorrow ? 'Tomorrow' : '${dt.month}/${dt.day}');
    final hour12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
    final minStr = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$dayLabel $hour12:$minStr $ampm';
  }

  Future<void> _openSchedulePicker() async {
    if (!await _ensurePro('Download Scheduler')) return;
    if (!mounted) return;
    final now = DateTime.now();
    // Next off-peak 12:05 AM (tonight / tomorrow early morning)
    var offPeak = DateTime(now.year, now.month, now.day, 0, 5);
    if (!offPeak.isAfter(now)) {
      offPeak = offPeak.add(const Duration(days: 1));
    }

    final choice = await showModalBottomSheet<DateTime?>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: GlassCard(
            padding: const EdgeInsets.all(18),
            radius: 24,
            borderColor: AppTheme.amber.withValues(alpha: 0.40),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.schedule_rounded, size: 20, color: AppTheme.amber),
                    const SizedBox(width: 9),
                    const Expanded(
                      child: Text(
                        'Schedule Download Time',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'Choose when VeloGrab should automatically start downloading this item:',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ActionChip(
                      avatar: Icon(Icons.nights_stay_rounded, size: 16, color: AppTheme.amber),
                      label: Text('Night Off-Peak (${_formatScheduleLabel(offPeak)})'),
                      onPressed: () => Navigator.of(ctx).pop(offPeak),
                    ),
                    ActionChip(
                      avatar: Icon(Icons.timer_outlined, size: 16, color: AppTheme.cyan),
                      label: const Text('In 30 min'),
                      onPressed: () => Navigator.of(ctx).pop(DateTime.now().add(const Duration(minutes: 30))),
                    ),
                    ActionChip(
                      avatar: Icon(Icons.timer_outlined, size: 16, color: AppTheme.cyan),
                      label: const Text('In 1 hour'),
                      onPressed: () => Navigator.of(ctx).pop(DateTime.now().add(const Duration(hours: 1))),
                    ),
                    ActionChip(
                      avatar: Icon(Icons.timer_outlined, size: 16, color: AppTheme.cyan),
                      label: const Text('In 3 hours'),
                      onPressed: () => Navigator.of(ctx).pop(DateTime.now().add(const Duration(hours: 3))),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    if (_scheduledAt != null) ...[
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            setState(() => _scheduledAt = null);
                            Navigator.of(ctx).pop();
                          },
                          child: const Text('Start Immediately'),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: () async {
                          final picked = await showTimePicker(
                            context: ctx,
                            initialTime: TimeOfDay.fromDateTime(
                              _scheduledAt ?? DateTime.now().add(const Duration(hours: 1)),
                            ),
                          );
                          if (picked == null || !ctx.mounted) return;
                          final n = DateTime.now();
                          var dt = DateTime(n.year, n.month, n.day, picked.hour, picked.minute);
                          if (!dt.isAfter(n)) {
                            dt = dt.add(const Duration(days: 1));
                          }
                          Navigator.of(ctx).pop(dt);
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.amber,
                          foregroundColor: const Color(0xFF050814),
                        ),
                        icon: const Icon(Icons.access_time_rounded, size: 17),
                        label: const Text('Pick Custom Time', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (choice != null && mounted) {
      setState(() => _scheduledAt = choice);
    }
  }

  Future<void> _startPlaylistBatchDownload() async {
    final preset = _playlistPresets[_selectedPlaylistPresetIndex];
    final selectedCount = widget.controller.selectedPlaylistIds.length;
    if ((selectedCount > 1 || LicenseService.isFormatPro(preset)) &&
        !await _ensurePro('Batch Playlist & Full HD Downloads')) {
      return;
    }
    final count = await widget.controller.startPlaylistDownloads(
      preset,
      overrideOutputDir: _customVideoSaveDir,
      isPrivate: _saveToPrivateVault,
      scheduledAt: _scheduledAt,
    );
    if (!mounted || count == 0) return;
    final schedNote = _scheduledAt != null ? ' • Scheduled for ${_formatScheduleLabel(_scheduledAt!)}' : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _saveToPrivateVault
              ? 'Queued $count item${count > 1 ? 's' : ''} in Private Vault$schedNote'
              : 'Queued $count video${count > 1 ? 's' : ''} (${preset.label})$schedNote',
        ),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Downloads',
          onPressed: widget.onNavigateToDownloads,
        ),
      ),
    );
  }

  Future<void> _launchBrowserSniffer() async {
    final url = _urlController.text.trim();
    if (url.isEmpty || !RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Paste a valid https:// video page URL first.')),
      );
      return;
    }
    final sniffed = await openHdStreamSniffer(context, widget.controller, url);
    if (sniffed == null || !mounted) return;
    await _triggerExtract(
      sniffed.url,
      true,
      sniffed.referer.isNotEmpty ? sniffed.referer : url,
      sniffed.userAgent.isNotEmpty ? sniffed.userAgent : null,
    );
  }

  Future<void> _handleScanQr() async {
    final scanned = await widget.controller.scanQrAndExtract();
    if (!mounted) return;
    if (scanned == null) return;

    if (VeloShareClient.getVeloShareMode(scanned) != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('VeloShare QR detected — opening VeloShare...'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    // 2-Way Wi-Fi Beam: scanned a Desktop "Receive from Phone" QR -> pick a file and push!
    if (AppController.isLanBeamPushUrl(scanned)) {
      final picked = await FilePicker.platform.pickFiles(
        dialogTitle: 'Select a file to beam to PC',
      );
      final path = picked?.files.single.path;
      if (path == null || path.trim().isEmpty || !mounted) return;
      widget.controller.pushFileToLanBeamReceiver(
        pushUrl: scanned,
        filePath: path,
        title: p.basename(path),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Beaming file directly to PC over local Wi-Fi...'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    final isBeam = AppController.isLanBeamUrl(scanned);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isBeam
              ? 'Wi-Fi Beam connected — receiving file directly from PC...'
              : 'Scanned QR link — extracting...',
        ),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _handleFollowInWatchlist(String url, {String? title, String? thumbnail}) async {
    try {
      final item = await widget.controller.addToWatchlist(
        url,
        fallbackTitle: title,
        fallbackThumbnail: thumbnail,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Added "${item.title}" to Watchlist — auto-checks for new uploads!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Could not follow: ${e.toString().replaceFirst('Exception: ', '')}'),
        ),
      );
    }
  }

  Future<void> _handleSaveThumbnail(MediaInfo media) async {
    if (_savingThumbnail) return;
    setState(() => _savingThumbnail = true);
    try {
      final savedPath = await widget.controller.saveThumbnail(
        media,
        overrideOutputDir: _customVideoSaveDir,
      );
      if (!mounted) return;
      final isDesktop = !Platform.isAndroid && !Platform.isIOS;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: const Text('HD Thumbnail saved!'),
          action: isDesktop
              ? SnackBarAction(
                  label: 'Open',
                  onPressed: () => widget.controller.openFile(savedPath),
                )
              : null,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Could not save thumbnail: ${e.toString().replaceFirst('Exception: ', '')}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _savingThumbnail = false);
    }
  }

  Future<void> _startDownload(MediaInfo media, MediaFormat format) async {
    if (LicenseService.isFormatPro(format) &&
        !await _ensurePro(format.type == 'Video'
            ? '${format.quality} Full HD / 4K Video Download'
            : '320 kbps Studio MP3 Audio')) {
      return;
    }
    final isVideo = format.type == 'Video';
    final hasOriginalSubs = media.subtitles.isNotEmpty;
    SubtitleTrack? selectedOrigTrack;
    if (hasOriginalSubs) {
      selectedOrigTrack = media.subtitles.firstWhere(
        (t) => t.code == _selectedSubtitleLang,
        orElse: () => media.subtitles.first,
      );
    }
    final useOriginalSubs = isVideo && _downloadSubtitles && hasOriginalSubs;
    final useTranslateOriginal = useOriginalSubs && _translateOriginalSub;
    final useAiFromAudio = isVideo && !hasOriginalSubs && (_requestAiSubtitles || _downloadSubtitles);
    if ((useTranslateOriginal || useAiFromAudio) &&
        !await _ensurePro('AI Subtitles & Auto-Translation')) {
      return;
    }
    final validTrim = _enableTrim && _trimEndSec > _trimStartSec;
    widget.controller.startDownload(
      media,
      format,
      overrideOutputDir: _customVideoSaveDir,
      isPrivate: _saveToPrivateVault,
      scheduledAt: _scheduledAt,
      subtitleLang: useOriginalSubs ? selectedOrigTrack?.code : null,
      subtitleUrl: useOriginalSubs ? selectedOrigTrack?.url : null,
      embedSubtitles: useOriginalSubs && _embedSubtitles,
      generateAiSubtitles: useTranslateOriginal || useAiFromAudio,
      aiSubtitleLang: (useTranslateOriginal || useAiFromAudio) ? _selectedAiSubtitleLang : null,
      trimStartSec: validTrim ? _trimStartSec : null,
      trimEndSec: validTrim ? _trimEndSec : null,
      discreetFileName: _useDiscreetFileName,
    );
    if (!mounted) return;
    final schedNote = _scheduledAt != null ? ' for ${_formatScheduleLabel(_scheduledAt!)}' : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _saveToPrivateVault
              ? (_scheduledAt != null
                  ? 'Scheduled in Private Vault$schedNote'
                  : 'Started download in Private Vault (hidden from normal list)')
              : (_scheduledAt != null
                  ? 'Scheduled ${format.label}$schedNote'
                  : 'Started downloading ${format.label}'),
        ),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Downloads',
          onPressed: widget.onNavigateToDownloads,
        ),
      ),
    );
  }

  Color _badgeColor(String badge) {
    switch (badge) {
      case '8K':
      case '4K':
      case '2K':
        return AppTheme.amber;
      case 'Full HD':
      case 'Best MP3':
        return AppTheme.primary;
      case 'Recommended':
      case 'Fastest':
        return AppTheme.emerald;
      case 'HD':
      case 'High':
        return AppTheme.cyan;
      default:
        return AppTheme.textSecondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final status = c.engineStatus;
    final media = c.currentMedia;
    final playlist = c.currentPlaylist;
    final activeDownloads = c.activePublicDownloads;
    final isWide = MediaQuery.of(context).size.width >= 760;
    final typedIsPlaylist = isYouTubePlaylistUrl(_urlController.text);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 108),
          children: [
            // Modern Hero Header with Refresh Button
            Row(
              children: [
                if (!isWide) ...[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(color: AppTheme.primary.withValues(alpha: 0.4), blurRadius: 16),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.asset('assets/logo.png', fit: BoxFit.cover),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ShaderMask(
                        shaderCallback: (b) => AppTheme.brandTextGradient.createShader(b),
                        child: Text(
                          isWide ? 'Extract & Download' : 'VeloGrab',
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            letterSpacing: -0.6,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '4K Video, Playlists & 320 kbps MP3 • On-device engine',
                        style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (Platform.isAndroid) ...[
                  Tooltip(
                    message: 'Scan QR code from VeloGrab Desktop',
                    child: InkWell(
                      onTap: c.extracting ? null : _handleScanQr,
                      borderRadius: BorderRadius.circular(99),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          gradient: AppTheme.primaryGradient,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.accentPrimary.withValues(alpha: 0.35),
                              blurRadius: 12,
                            ),
                          ],
                        ),
                        child: const Icon(Icons.qr_code_scanner_rounded, size: 19, color: Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else if (RegExp(r'^https?://', caseSensitive: false).hasMatch(_urlController.text.trim())) ...[
                  Tooltip(
                    message: 'Send link to phone via QR',
                    child: InkWell(
                      onTap: () => showQrLinkDialog(
                        context,
                        url: _urlController.text.trim(),
                        title: media?.title ?? playlist?.title,
                      ),
                      borderRadius: BorderRadius.circular(99),
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: AppTheme.surface.withValues(alpha: 0.85),
                          shape: BoxShape.circle,
                          border: Border.all(color: AppTheme.accentPrimary.withValues(alpha: 0.4)),
                        ),
                        child: Icon(Icons.qr_code_2_rounded, size: 19, color: AppTheme.accentHighlight),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Tooltip(
                  message: _urlController.text.trim().isNotEmpty ? 'Re-extract link' : 'Refresh Home & Engine',
                  child: InkWell(
                    onTap: (c.extracting || c.refreshingHome) ? null : _handleRefreshHome,
                    borderRadius: BorderRadius.circular(99),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: AppTheme.surface.withValues(alpha: 0.85),
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                      ),
                      child: (c.refreshingHome || c.extracting)
                          ? Padding(
                              padding: EdgeInsets.all(10),
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyan),
                            )
                          : Icon(Icons.refresh_rounded, size: 19, color: AppTheme.textPrimary),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _EngineStatusPill(initializing: c.initializing, status: status),
              ],
            ),
            const SizedBox(height: 18),

            // Auto-installer banner if desktop tools are missing
            if (!c.initializing && status != null && !status.ready) ...[
              GlassCard(
                padding: const EdgeInsets.all(14),
                tintColor: AppTheme.amber.withValues(alpha: 0.12),
                borderColor: AppTheme.amber.withValues(alpha: 0.35),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.build_circle_outlined, color: AppTheme.amber),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            (status.errorMessage != null && status.errorMessage!.isNotEmpty)
                                ? status.errorMessage!
                                : (status.missingTools.isNotEmpty
                                    ? 'Missing required tools: ${status.missingTools.join(', ')}'
                                    : 'Engine needs initialization'),
                            style: const TextStyle(color: Color(0xFFFDE68A), fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FilledButton.icon(
                          onPressed: c.installingTools ? null : c.installMissingTools,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.amber,
                            foregroundColor: Colors.black,
                          ),
                          icon: c.installingTools
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                                )
                              : const Icon(Icons.download_rounded, size: 18),
                          label: Text(
                            c.installingTools
                                ? 'Working...'
                                : (status.errorMessage != null && status.errorMessage!.isNotEmpty
                                    ? 'Retry'
                                    : 'Auto-Install'),
                          ),
                        ),
                      ],
                    ),
                    if (c.installingTools && c.installStatusText.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(c.installStatusText, style: const TextStyle(fontSize: 12, color: Color(0xFFFDE68A))),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(value: c.installProgress, color: AppTheme.amber),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Smart Clipboard Detection Banner (1-tap Extract when a link is copied)
            if (_detectedClipboardUrl != null &&
                _detectedClipboardUrl != _urlController.text.trim() &&
                !c.extracting) ...[
              Builder(
                builder: (context) {
                  final clipUrl = _detectedClipboardUrl!;
                  final clipSensitive = AppController.isSensitiveUrl(clipUrl);
                  const shieldTint = Color(0xFF9B8AFB);
                  return GlassCard(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    radius: 18,
                    tintColor: clipSensitive
                        ? shieldTint.withValues(alpha: 0.14)
                        : AppTheme.accentPrimary.withValues(alpha: 0.14),
                    borderColor: clipSensitive
                        ? shieldTint.withValues(alpha: 0.38)
                        : AppTheme.accentPrimary.withValues(alpha: 0.42),
                    child: Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            gradient: clipSensitive ? null : AppTheme.primaryGradient,
                            color: clipSensitive ? shieldTint.withValues(alpha: 0.22) : null,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            clipSensitive ? Icons.visibility_off_rounded : Icons.content_paste_go_rounded,
                            size: 18,
                            color: clipSensitive ? shieldTint : Colors.white,
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                clipSensitive
                                    ? 'Private link copied in clipboard'
                                    : '${_clipboardSourceLabel(clipUrl)} link copied in clipboard',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                clipSensitive ? AppController.maskSensitiveUrl(clipUrl) : clipUrl,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          onPressed: () {
                            final target = _detectedClipboardUrl!;
                            setState(() {
                              _dismissedClipboardUrl = target;
                              _detectedClipboardUrl = null;
                              _revealInputUrl = false;
                            });
                            _triggerExtract(target);
                          },
                          style: FilledButton.styleFrom(
                            backgroundColor: clipSensitive ? shieldTint : AppTheme.accentPrimary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          ),
                          child: const Text('Extract', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Dismiss',
                          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                          padding: const EdgeInsets.all(4),
                          onPressed: () {
                            setState(() {
                              _dismissedClipboardUrl = _detectedClipboardUrl;
                              _detectedClipboardUrl = null;
                            });
                          },
                          icon: Icon(Icons.close_rounded, size: 17, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
            ],

            // Modern Frosted Glass Search Dock
            GlassCard(
              key: widget.extractDockKey,
              padding: const EdgeInsets.all(16),
              borderColor: AppTheme.primary.withValues(alpha: 0.25),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 540;
                      final inputSensitive = AppController.isSensitiveUrl(_urlController.text);
                      final obscureInput = inputSensitive && !_revealInputUrl;
                      final inputField = TextField(
                        controller: _urlController,
                        obscureText: obscureInput,
                        obscuringCharacter: '•',
                        onChanged: (_) => setState(() {
                          if (!AppController.isSensitiveUrl(_urlController.text)) {
                            _revealInputUrl = false;
                          }
                        }),
                        onSubmitted: (_) => _triggerExtract(),
                        keyboardType: TextInputType.url,
                        style: const TextStyle(fontSize: 14.5),
                        decoration: InputDecoration(
                          hintText: AppStrings.t('paste_url_hint'),
                          prefixIcon: Icon(
                            inputSensitive ? Icons.shield_rounded : Icons.link_rounded,
                            color: inputSensitive ? const Color(0xFF9B8AFB) : const Color(0xFFA5B4FC),
                          ),
                          suffixIcon: Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _urlController.text.isNotEmpty
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (inputSensitive)
                                        IconButton(
                                          tooltip: _revealInputUrl ? 'Hide link' : 'Show link',
                                          onPressed: () => setState(() => _revealInputUrl = !_revealInputUrl),
                                          icon: Icon(
                                            _revealInputUrl
                                                ? Icons.visibility_off_rounded
                                                : Icons.visibility_rounded,
                                            size: 18,
                                            color: AppTheme.amber,
                                          ),
                                        ),
                                      IconButton(
                                        tooltip: AppStrings.t('btn_clear'),
                                        onPressed: () {
                                          _urlController.clear();
                                          _customVideoSaveDir = null;
                                          _revealInputUrl = false;
                                          c.clearExtractResult();
                                          setState(() {});
                                        },
                                        icon: Icon(Icons.close_rounded, size: 18, color: AppTheme.textSecondary),
                                      ),
                                    ],
                                  )
                                : TextButton.icon(
                                    onPressed: _pasteAndExtract,
                                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                                    label: Text(AppStrings.t('btn_paste')),
                                  ),
                          ),
                        ),
                      );

                      final canExtract = !c.extracting && _urlController.text.trim().isNotEmpty;
                      final extractBtn = SizedBox(
                        height: 52,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: canExtract ? AppTheme.primaryGradient : null,
                            color: canExtract ? null : AppTheme.surfaceLight,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: canExtract
                                ? [
                                    BoxShadow(
                                      color: AppTheme.primary.withValues(alpha: 0.35),
                                      blurRadius: 16,
                                      offset: const Offset(0, 4),
                                    ),
                                  ]
                                : null,
                          ),
                          child: ElevatedButton.icon(
                            onPressed: canExtract ? () => _triggerExtract() : null,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              padding: const EdgeInsets.symmetric(horizontal: 22),
                            ),
                            icon: c.extracting
                                ? const SizedBox(
                                    width: 17,
                                    height: 17,
                                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                                  )
                                : Icon(
                                    typedIsPlaylist ? Icons.playlist_play_rounded : Icons.auto_awesome_rounded,
                                    size: 19,
                                  ),
                            label: Text(
                              c.extracting
                                  ? '${AppStrings.t('btn_extract')}...'
                                  : (typedIsPlaylist ? 'Load Playlist' : AppStrings.t('btn_extract')),
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                            ),
                          ),
                        ),
                      );

                      if (compact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            inputField,
                            const SizedBox(height: 10),
                            extractBtn,
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: inputField),
                          const SizedBox(width: 10),
                          extractBtn,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _pickLinksTxtFile,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.cyan,
                          side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.45)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        icon: const Icon(Icons.upload_file_rounded, size: 16),
                        label: Text(
                          Platform.isWindows || Platform.isMacOS || Platform.isLinux
                              ? 'Import .txt (or Drag & Drop)'
                              : 'Import .txt Links',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _urlController.text.trim().isEmpty ? null : _launchBrowserSniffer,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.emerald,
                          side: BorderSide(color: AppTheme.emerald.withValues(alpha: 0.45)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        icon: const Icon(Icons.radar_rounded, size: 16),
                        label: const Text('Browser Sniff (HD)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // BATCH LINKS IMPORTED FROM .TXT FILE
            if (c.importedBatchLinks.isNotEmpty) ...[
              const SizedBox(height: 14),
              _buildImportedBatchCard(c),
            ],

            // LIVE ACTIVE DOWNLOAD TELEMETRY BANNER
            if (activeDownloads.isNotEmpty) ...[
              const SizedBox(height: 14),
              _LiveActiveDownloadBanner(
                task: activeDownloads.first,
                extraCount: activeDownloads.length - 1,
                onCancel: () => c.cancelDownload(activeDownloads.first.id),
                onOpenDownloads: widget.onNavigateToDownloads,
              ),
            ],

            // Dual-Mode User-Friendly + Technical Error Card with Browser Sniff fallback
            if (c.extractError != null) ...[
              const SizedBox(height: 14),
              DualErrorCard(
                error: c.extractError!,
                contextHint: 'Extraction',
                technicalDetails: (c.extractErrorDetails != null && c.extractErrorDetails!.isNotEmpty)
                    ? '${c.extractError!}\n\n${c.extractErrorDetails!}'
                    : c.extractError!,
                extraAction: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _launchBrowserSniffer,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.emerald,
                        foregroundColor: Colors.black,
                      ),
                      icon: const Icon(Icons.radar_rounded, size: 17),
                      label: const Text('Try Browser Sniff (HD)', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _triggerExtract(null, true),
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ],

            // Extracting Loading Card with Cancel + Browser Sniff
            if (c.extracting) ...[
              const SizedBox(height: 18),
              GlassCard(
                padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 20),
                child: Column(
                  children: [
                    const SizedBox(
                      width: 42,
                      height: 42,
                      child: CircularProgressIndicator(strokeWidth: 3.2, color: AppTheme.primary),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Analyzing media & fetching all HD / Audio streams...',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textPrimary, fontWeight: FontWeight.w700, fontSize: 15),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Takes ~6–10 seconds on YouTube HD • Instant when cached',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      alignment: WrapAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: c.cancelExtract,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.rose,
                            side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.45)),
                          ),
                          icon: const Icon(Icons.close_rounded, size: 16),
                          label: const Text('Cancel'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            await c.cancelExtract();
                            await _launchBrowserSniffer();
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.emerald,
                            side: BorderSide(color: AppTheme.emerald.withValues(alpha: 0.45)),
                          ),
                          icon: const Icon(Icons.radar_rounded, size: 16),
                          label: const Text('Browser Sniff (HD)'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            // Modern Bento Welcome Showcase when idle
            if (!c.extracting && media == null && playlist == null && c.extractError == null) ...[
              const SizedBox(height: 18),
              _buildWelcomeShowcase(),
            ],

            // Extracted YouTube Playlist Panel with Tick/Untick Selection
            if (!c.extracting && playlist != null) ...[
              const SizedBox(height: 18),
              _buildPlaylistPanel(playlist),
            ],

            // Extracted Media Preview + Qualities
            if (!c.extracting && media != null) ...[
              const SizedBox(height: 18),
              _buildMediaPreviewCard(media),
              const SizedBox(height: 16),
              _buildFormatsCard(media),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPlaylistPanel(PlaylistInfo playlist) {
    final c = widget.controller;
    final selectedCount = c.selectedPlaylistCount;
    final totalCount = playlist.entries.length;
    final allSelected = c.allPlaylistSelected;
    final singleVideoUrl = extractSingleVideoUrlFromPlaylistLink(playlist.url);
    final selectedPreset = _playlistPresets[_selectedPlaylistPresetIndex];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Playlist Header & Batch Controls
        GlassCard(
          padding: const EdgeInsets.all(18),
          borderColor: AppTheme.primary.withValues(alpha: 0.35),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (playlist.thumbnail != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        width: 112,
                        height: 68,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.network(
                              playlist.thumbnail!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Container(
                                color: AppTheme.surfaceLight,
                                child: Icon(Icons.playlist_play_rounded, color: AppTheme.cyan, size: 32),
                              ),
                            ),
                            Positioned(
                              right: 5,
                              bottom: 5,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.78),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.playlist_play_rounded, size: 13, color: AppTheme.cyan),
                                    const SizedBox(width: 2),
                                    Text(
                                      '$totalCount',
                                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (playlist.thumbnail != null) const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(
                                gradient: AppTheme.primaryGradient,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.playlist_add_check_rounded, size: 14, color: Colors.white),
                                  const SizedBox(width: 5),
                                  Text(
                                    'PLAYLIST • $totalCount videos',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: c.refreshingWatchlist
                                  ? null
                                  : () => _handleFollowInWatchlist(
                                        playlist.url,
                                        title: playlist.title,
                                        thumbnail: playlist.thumbnail,
                                      ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: c.isInWatchlist(playlist.url) ? AppTheme.emerald : AppTheme.cyan,
                                side: BorderSide(
                                  color: (c.isInWatchlist(playlist.url) ? AppTheme.emerald : AppTheme.cyan)
                                      .withValues(alpha: 0.45),
                                ),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                visualDensity: VisualDensity.compact,
                              ),
                              icon: Icon(
                                c.isInWatchlist(playlist.url)
                                    ? Icons.bookmark_added_rounded
                                    : Icons.bookmark_add_outlined,
                                size: 14,
                              ),
                              label: Text(
                                c.isInWatchlist(playlist.url) ? 'Following' : 'Follow Playlist',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
                              ),
                            ),
                            if (singleVideoUrl != null)
                              InkWell(
                                onTap: () => _triggerExtract(singleVideoUrl, false, null, null, true),
                                borderRadius: BorderRadius.circular(99),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(99),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                  ),
                                  child: Text(
                                    'Extract Single Video Instead',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.cyan),
                                  ),
                                ),
                              ),
                            InkWell(
                              onTap: () => showQrLinkDialog(
                                context,
                                url: playlist.url,
                                title: playlist.title,
                              ),
                              borderRadius: BorderRadius.circular(99),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(99),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.qr_code_2_rounded, size: 13, color: AppTheme.accentHighlight),
                                    const SizedBox(width: 4),
                                    Text(
                                      'QR to Phone',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.accentHighlight,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          playlist.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, height: 1.25),
                        ),
                        if (playlist.uploader.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            playlist.uploader,
                            style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Quality Preset Picker
              Text(
                'Download Quality for Selected Videos',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: List.generate(_playlistPresets.length, (idx) {
                  final preset = _playlistPresets[idx];
                  final selected = idx == _selectedPlaylistPresetIndex;
                  final accent = preset.isMp3 ? AppTheme.secondary : AppTheme.primary;
                  return InkWell(
                    onTap: () => setState(() => _selectedPlaylistPresetIndex = idx),
                    borderRadius: BorderRadius.circular(11),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                      decoration: BoxDecoration(
                        color: selected ? accent.withValues(alpha: 0.24) : Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: selected ? accent : Colors.white.withValues(alpha: 0.1),
                          width: selected ? 1.4 : 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            preset.isMp3 ? Icons.headphones_rounded : Icons.videocam_rounded,
                            size: 14,
                            color: selected ? Colors.white : AppTheme.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            preset.label,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: selected ? Colors.white : AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 14),
              _buildSaveLocationStrip(isPlaylist: true),
              const SizedBox(height: 8),
              _buildPrivateVaultStrip(isPlaylist: true),
              const SizedBox(height: 8),
              _buildScheduleStrip(isPlaylist: true),
              const SizedBox(height: 14),

              // Select All / Untick All + Download Selected Action Bar
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton.icon(
                        onPressed: allSelected ? c.deselectAllPlaylistItems : c.selectAllPlaylistItems,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        ),
                        icon: Icon(
                          allSelected ? Icons.deselect_rounded : Icons.done_all_rounded,
                          size: 17,
                          color: AppTheme.cyan,
                        ),
                        label: Text(
                          allSelected ? 'Untick All' : 'Select All',
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '$selectedCount / $totalCount ticked',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: selectedCount > 0 ? AppTheme.primaryGradient : null,
                      color: selectedCount > 0 ? null : AppTheme.surfaceLight,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: selectedCount > 0
                          ? [
                              BoxShadow(
                                color: AppTheme.primary.withValues(alpha: 0.35),
                                blurRadius: 16,
                                offset: const Offset(0, 4),
                              ),
                            ]
                          : null,
                    ),
                    child: ElevatedButton.icon(
                      onPressed: selectedCount > 0 ? _startPlaylistBatchDownload : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.transparent,
                        shadowColor: Colors.transparent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                      ),
                      icon: const Icon(Icons.download_rounded, size: 18),
                      label: Text(
                        selectedCount > 0
                            ? 'Download Selected ($selectedCount) • ${selectedPreset.quality}'
                            : 'Select videos to download',
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Tick / Untick Playlist Video Items
        ...playlist.entries.map((entry) {
          final isChecked = c.selectedPlaylistIds.contains(entry.id);
          return Padding(
            padding: const EdgeInsets.only(bottom: 9),
            child: InkWell(
              onTap: () => c.togglePlaylistItem(entry.id),
              borderRadius: BorderRadius.circular(18),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: isChecked
                      ? AppTheme.surface.withValues(alpha: 0.88)
                      : AppTheme.surface.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: isChecked
                        ? AppTheme.primary.withValues(alpha: 0.42)
                        : Colors.white.withValues(alpha: 0.06),
                    width: 1,
                  ),
                ),
                child: Row(
                  children: [
                    // Tick / Untick Checkbox
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        gradient: isChecked ? AppTheme.primaryGradient : null,
                        color: isChecked ? null : Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isChecked
                              ? Colors.transparent
                              : Colors.white.withValues(alpha: 0.25),
                          width: 1.5,
                        ),
                      ),
                      child: isChecked
                          ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
                          : null,
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 24,
                      child: Text(
                        entry.index.toString().padLeft(2, '0'),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: isChecked ? AppTheme.cyan : AppTheme.textSecondary.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    // Thumbnail + Duration
                    Opacity(
                      opacity: isChecked ? 1.0 : 0.45,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 96,
                          height: 56,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (entry.thumbnail != null)
                                Image.network(
                                  entry.thumbnail!,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => Container(
                                    color: AppTheme.surfaceLight,
                                    child: Icon(Icons.movie_outlined, color: AppTheme.textSecondary, size: 20),
                                  ),
                                )
                              else
                                Container(
                                  color: AppTheme.surfaceLight,
                                  child: Icon(Icons.movie_outlined, color: AppTheme.textSecondary, size: 20),
                                ),
                              if (entry.durationString.isNotEmpty)
                                Positioned(
                                  right: 4,
                                  bottom: 4,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.78),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(
                                      entry.durationString,
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // Video Title + Uploader
                    Expanded(
                      child: Opacity(
                        opacity: isChecked ? 1.0 : 0.5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              entry.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                height: 1.25,
                              ),
                            ),
                            if (entry.uploader.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                entry.uploader,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    // Optional single-video format inspector
                    IconButton(
                      tooltip: 'Inspect all formats for this video',
                      onPressed: () => _triggerExtract(entry.url, false, null, null, true),
                      icon: Icon(Icons.tune_rounded, size: 18, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildWelcomeShowcase() {
    const platforms = [
      (Icons.play_circle_filled_rounded, 'YouTube', Color(0xFFFF3B30)),
      (Icons.facebook_rounded, 'Facebook', Color(0xFF1877F2)),
      (Icons.camera_alt_rounded, 'Instagram', Color(0xFFE1306C)),
      (Icons.music_video_rounded, 'TikTok', Color(0xFF00F2EA)),
      (Icons.alternate_email_rounded, 'X / Twitter', Color(0xFFCBD5E1)),
      (Icons.ondemand_video_rounded, 'Vimeo', Color(0xFF1AB7EA)),
      (Icons.graphic_eq_rounded, 'SoundCloud', Color(0xFFFF5500)),
      (Icons.public_rounded, '1,000+ Sites', AppTheme.primary),
    ];

    final highlights = [
      (Icons.hd_rounded, 'Up to 4K & 60fps', 'Lossless HD video + AAC audio remuxed into faststart MP4', AppTheme.primary),
      (Icons.headphones_rounded, 'Studio 320k MP3', '320 / 256 / 192 / 128 kbps MP3 & zero-reencode M4A/Opus', AppTheme.secondary),
      (Icons.radar_rounded, 'Browser Sniff HD', 'Captures decrypted .m3u8 streams on protected/mirror sites', AppTheme.emerald),
      (Icons.share_rounded, 'Instant Share-to-Extract', 'Share directly from YouTube or Facebook app to auto-extract', AppTheme.cyan),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GlassCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.language_rounded, size: 18, color: Color(0xFFA5B4FC)),
                  SizedBox(width: 8),
                  Text('Works Everywhere', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in platforms)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: p.$3.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.$3.withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(p.$1, size: 16, color: p.$3),
                          const SizedBox(width: 7),
                          Text(p.$2, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final crossAxisCount = constraints.maxWidth >= 640 ? 2 : 1;
            return GridView.count(
              crossAxisCount: crossAxisCount,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: crossAxisCount == 2 ? 3.4 : 4.0,
              children: [
                for (final h in highlights)
                  GlassCard(
                    radius: 18,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: h.$4.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(color: h.$4.withValues(alpha: 0.3)),
                          ),
                          child: Icon(h.$1, color: h.$4, size: 22),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(h.$2, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                              const SizedBox(height: 3),
                              Text(
                                h.$3,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary, height: 1.3),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  void _showLargeThumbnailPreview(MediaInfo media) {
    final thumbUrl = media.thumbnail;
    if (thumbUrl == null || thumbUrl.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.88),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960, maxHeight: 720),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      media.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _savingThumbnail
                        ? null
                        : () {
                            Navigator.of(ctx).pop();
                            _handleSaveThumbnail(media);
                          },
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Save', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, color: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    color: Colors.black,
                    child: InteractiveViewer(
                      minScale: 1.0,
                      maxScale: 4.0,
                      child: Image.network(
                        thumbUrl,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Padding(
                          padding: EdgeInsets.all(40),
                          child: Icon(Icons.broken_image_outlined, size: 48, color: Colors.white54),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Pinch or scroll to zoom',
                style: TextStyle(color: Colors.white60, fontSize: 11.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMediaPreviewCard(MediaInfo media) {
    final views = formatCompactCount(media.viewCount, 'views');
    final likes = formatCompactCount(media.likeCount, 'likes');
    final comments = formatCompactCount(media.commentCount, 'comments');
    final uploadDate = formatUploadDate(media.uploadDate);
    final isSensitive = AppController.isSensitiveMedia(media) || _manualShieldPreview;
    final shieldActive = isSensitive && !_revealSensitivePreview;
    final displayTitle = shieldActive ? AppController.maskSensitiveTitle(media.title) : media.title;
    final displayUploader = shieldActive ? '***' : media.uploader;

    return GlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 560;
              Widget rawThumbImage = media.thumbnail != null
                  ? Image.network(
                      media.thumbnail!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Center(
                        child: Icon(Icons.movie_outlined, size: 42, color: AppTheme.textSecondary),
                      ),
                    )
                  : Center(
                      child: Icon(Icons.movie_outlined, size: 42, color: AppTheme.textSecondary),
                    );

              if (shieldActive) {
                rawThumbImage = AppTheme.liteMode
                    ? Container(
                        color: const Color(0xFF0E1428),
                        child: Center(
                          child: Icon(Icons.shield_rounded, size: 42, color: AppTheme.textSecondary),
                        ),
                      )
                    : ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                        child: rawThumbImage,
                      );
              }

              final canZoomThumb = !shieldActive && media.thumbnail != null && media.thumbnail!.isNotEmpty;
              final thumb = MouseRegion(
                cursor: (isSensitive || canZoomThumb)
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.basic,
                child: GestureDetector(
                  onTap: shieldActive
                      ? () => setState(() => _revealSensitivePreview = true)
                      : (canZoomThumb ? () => _showLargeThumbnailPreview(media) : null),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Container(color: AppTheme.surfaceLight),
                          rawThumbImage,
                          // Subtle bottom vignette (or stronger privacy veil when shielded)
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: shieldActive
                                      ? [
                                          Colors.black.withValues(alpha: 0.42),
                                          Colors.black.withValues(alpha: 0.36),
                                          Colors.black.withValues(alpha: 0.62),
                                        ]
                                      : [
                                          Colors.black.withValues(alpha: 0.2),
                                          Colors.transparent,
                                          Colors.black.withValues(alpha: 0.55),
                                        ],
                                ),
                              ),
                            ),
                          ),
                          if (shieldActive)
                            Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(99),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.visibility_off_rounded, size: 15, color: Colors.white),
                                    SizedBox(width: 6),
                                    Text(
                                      'Protected Preview • Tap to Peek',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          Positioned(
                            top: 9,
                            left: 9,
                            child: _OverlayPill(text: shieldActive ? 'Protected' : media.platform),
                          ),
                          if (canZoomThumb)
                            Positioned(
                              bottom: 9,
                              left: 9,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.65),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.zoom_in_rounded, size: 13, color: Colors.white),
                                    SizedBox(width: 4),
                                    Text(
                                      'Preview',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (media.maxResolution != null)
                            Positioned(
                              top: 9,
                              right: 9,
                              child: _OverlayPill(
                                text: media.maxResolution!,
                              color: AppTheme.primary.withValues(alpha: 0.92),
                            ),
                          ),
                          if (media.durationString.isNotEmpty)
                            Positioned(bottom: 9, right: 9, child: _OverlayPill(text: media.durationString)),
                        ],
                      ),
                    ),
                  ),
                ),
              );

              final infoColumn = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.textPrimary,
                      height: 1.3,
                    ),
                  ),
                  if (displayUploader.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        const Icon(Icons.verified_user_outlined, size: 15, color: Color(0xFFA5B4FC)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            displayUploader,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFA5B4FC),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 11),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (views != null) _MetaChip(icon: Icons.visibility_outlined, label: views),
                      if (likes != null) _MetaChip(icon: Icons.thumb_up_outlined, label: likes),
                      if (comments != null) _MetaChip(icon: Icons.comment_outlined, label: comments),
                      if (media.durationString.isNotEmpty)
                        _MetaChip(icon: Icons.schedule_rounded, label: media.durationString),
                      if (uploadDate != null) _MetaChip(icon: Icons.calendar_today_outlined, label: uploadDate),
                    ],
                  ),
                  SizedBox(height: 13),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (isSensitive) ...[
                        OutlinedButton.icon(
                          onPressed: () => setState(() => _revealSensitivePreview = !_revealSensitivePreview),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: shieldActive ? AppTheme.amber : AppTheme.cyan,
                            side: BorderSide(
                              color: (shieldActive ? AppTheme.amber : AppTheme.cyan).withValues(alpha: 0.45),
                            ),
                          ),
                          icon: Icon(
                            shieldActive ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                            size: 16,
                          ),
                          label: Text(
                            shieldActive ? 'Peek' : 'Hide',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                        ),
                        FilterChip(
                          selected: _useDiscreetFileName,
                          onSelected: (v) => setState(() => _useDiscreetFileName = v),
                          avatar: Icon(
                            Icons.drive_file_rename_outline_rounded,
                            size: 15,
                            color: _useDiscreetFileName ? Colors.white : const Color(0xFFA855F7),
                          ),
                          label: Text(
                            'Discreet Filename',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _useDiscreetFileName ? Colors.white : AppTheme.textPrimary,
                            ),
                          ),
                          selectedColor: const Color(0xFFA855F7),
                        ),
                      ],
                      if (!isSensitive)
                        OutlinedButton.icon(
                          onPressed: () => setState(() {
                            _manualShieldPreview = true;
                            _revealSensitivePreview = false;
                            _useDiscreetFileName = true;
                          }),
                          icon: const Icon(Icons.shield_outlined, size: 16),
                          label: const Text('Shield', style: TextStyle(fontSize: 12)),
                        ),
                      if (media.cached)
                        _MetaChip(
                          icon: Icons.bolt_rounded,
                          label: 'Instant cache',
                          highlight: AppTheme.emerald,
                        ),
                      OutlinedButton.icon(
                        onPressed: () => _triggerExtract(media.url, true, media.referer, media.userAgent),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text('Refresh', style: TextStyle(fontSize: 12)),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final uri = Uri.tryParse(media.webpageUrl);
                          if (uri != null) {
                            await launchUrl(uri, mode: LaunchMode.externalApplication);
                          }
                        },
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: const Text('Source', style: TextStyle(fontSize: 12)),
                      ),
                      if (media.thumbnail != null && media.thumbnail!.isNotEmpty)
                        OutlinedButton.icon(
                          onPressed: _savingThumbnail ? null : () => _handleSaveThumbnail(media),
                          icon: _savingThumbnail
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : Icon(Icons.image_outlined, size: 16, color: AppTheme.accentHighlight),
                          label: Text(
                            _savingThumbnail ? 'Saving...' : 'Save Thumbnail',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      if (media.platform == 'YouTube' && media.channelUrl.trim().isNotEmpty)
                        OutlinedButton.icon(
                          onPressed: widget.controller.refreshingWatchlist
                              ? null
                              : () => _handleFollowInWatchlist(
                                    media.channelUrl,
                                    title: media.uploader,
                                    thumbnail: media.thumbnail,
                                  ),
                          icon: Icon(
                            widget.controller.isInWatchlist(media.channelUrl)
                                ? Icons.bookmark_added_rounded
                                : Icons.subscriptions_outlined,
                            size: 16,
                            color: widget.controller.isInWatchlist(media.channelUrl)
                                ? AppTheme.emerald
                                : AppTheme.cyan,
                          ),
                          label: Text(
                            widget.controller.isInWatchlist(media.channelUrl)
                                ? 'Following'
                                : 'Follow Creator',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: () => showQrLinkDialog(
                          context,
                          url: media.webpageUrl,
                          title: displayTitle,
                        ),
                        icon: Icon(Icons.qr_code_2_rounded, size: 16, color: AppTheme.accentHighlight),
                        label: const Text('QR to Phone', style: TextStyle(fontSize: 12)),
                      ),
                      if (media.description != null && !shieldActive)
                        OutlinedButton(
                          onPressed: () => setState(() => _showDescription = !_showDescription),
                          child: Text(
                            _showDescription ? 'Hide Info' : 'Description',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                ],
              );

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 270, child: thumb),
                    const SizedBox(width: 18),
                    Expanded(child: infoColumn),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  thumb,
                  const SizedBox(height: 14),
                  infoColumn,
                ],
              );
            },
          ),
          if (_showDescription && media.description != null) ...[
            Divider(height: 24, color: Colors.white.withValues(alpha: 0.08)),
            Text(
              media.description!,
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSaveLocationStrip({required bool isPlaylist}) {
    final c = widget.controller;
    final hasCustom = _customVideoSaveDir != null && _customVideoSaveDir!.isNotEmpty;
    final displayDir = hasCustom
        ? _customVideoSaveDir!
        : (c.effectiveDownloadDir.isNotEmpty ? c.effectiveDownloadDir : 'Default Downloads folder');

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: hasCustom
            ? AppTheme.cyan.withValues(alpha: 0.09)
            : Colors.white.withValues(alpha: 0.03),
        borderRadius: isPlaylist ? BorderRadius.circular(14) : BorderRadius.zero,
        border: isPlaylist
            ? Border.all(
                color: hasCustom
                    ? AppTheme.cyan.withValues(alpha: 0.35)
                    : Colors.white.withValues(alpha: 0.08),
              )
            : Border(
                bottom: BorderSide(
                  color: hasCustom
                      ? AppTheme.cyan.withValues(alpha: 0.30)
                      : Colors.white.withValues(alpha: 0.07),
                ),
              ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.folder_outlined,
            size: 17,
            color: hasCustom ? AppTheme.cyan : AppTheme.textSecondary,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Save to',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: (hasCustom ? AppTheme.cyan : Colors.white).withValues(alpha: hasCustom ? 0.16 : 0.07),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        hasCustom
                            ? (isPlaylist ? 'Custom (this playlist)' : 'Custom (this video)')
                            : 'Settings default',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: hasCustom ? AppTheme.cyan : AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  displayDir,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: AppTheme.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (hasCustom)
            IconButton(
              tooltip: 'Reset to Settings folder',
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              padding: const EdgeInsets.all(4),
              onPressed: () => setState(() => _customVideoSaveDir = null),
              icon: Icon(Icons.close_rounded, size: 17, color: AppTheme.textSecondary),
            ),
          OutlinedButton.icon(
            onPressed: _pickCustomSaveFolder,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
              side: BorderSide(
                color: hasCustom
                    ? AppTheme.cyan.withValues(alpha: 0.45)
                    : Colors.white.withValues(alpha: 0.14),
              ),
            ),
            icon: Icon(
              Icons.drive_file_move_outlined,
              size: 15,
              color: hasCustom ? AppTheme.cyan : AppTheme.textPrimary,
            ),
            label: Text(
              hasCustom ? 'Change' : 'Select Folder',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: hasCustom ? AppTheme.cyan : AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrivateVaultStrip({required bool isPlaylist}) {
    const vaultAccent = Color(0xFFA855F7);
    final enabled = _saveToPrivateVault;

    return InkWell(
      onTap: () => _togglePrivateVault(!enabled),
      borderRadius: isPlaylist ? BorderRadius.circular(13) : BorderRadius.zero,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: enabled
              ? vaultAccent.withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.025),
          borderRadius: isPlaylist ? BorderRadius.circular(13) : BorderRadius.zero,
          border: isPlaylist
              ? Border.all(
                  color: enabled
                      ? vaultAccent.withValues(alpha: 0.50)
                      : Colors.white.withValues(alpha: 0.09),
                )
              : Border(
                  bottom: BorderSide(
                    color: enabled
                        ? vaultAccent.withValues(alpha: 0.35)
                        : Colors.white.withValues(alpha: 0.07),
                  ),
                ),
        ),
        child: Row(
          children: [
            Icon(
              enabled ? Icons.shield_rounded : Icons.lock_outline_rounded,
              size: 18,
              color: enabled ? vaultAccent : AppTheme.textSecondary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Save to Private Vault',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: enabled ? Colors.white : AppTheme.textPrimary,
                        ),
                      ),
                      if (enabled) ...[
                        const SizedBox(width: 7),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: vaultAccent.withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(color: vaultAccent.withValues(alpha: 0.55)),
                          ),
                          child: const Text(
                            'PIN LOCKED',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFFE9D5FF),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 1),
                  Text(
                    enabled
                        ? 'Hidden from normal Download Center • Discreet completion notification'
                        : 'Hide from normal Download Center list behind your Vault PIN',
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Switch.adaptive(
              value: enabled,
              activeThumbColor: Colors.white,
              activeTrackColor: vaultAccent,
              onChanged: _togglePrivateVault,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScheduleStrip({required bool isPlaylist}) {
    final hasSchedule = _scheduledAt != null;
    return InkWell(
      onTap: _openSchedulePicker,
      borderRadius: isPlaylist ? BorderRadius.circular(13) : BorderRadius.zero,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: hasSchedule
              ? AppTheme.amber.withValues(alpha: 0.12)
              : Colors.white.withValues(alpha: 0.025),
          borderRadius: isPlaylist ? BorderRadius.circular(13) : BorderRadius.zero,
          border: isPlaylist
              ? Border.all(
                  color: hasSchedule
                      ? AppTheme.amber.withValues(alpha: 0.48)
                      : Colors.white.withValues(alpha: 0.09),
                )
              : Border(
                  bottom: BorderSide(
                    color: hasSchedule
                        ? AppTheme.amber.withValues(alpha: 0.35)
                        : Colors.white.withValues(alpha: 0.07),
                  ),
                ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.schedule_rounded,
              size: 18,
              color: hasSchedule ? AppTheme.amber : AppTheme.textSecondary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hasSchedule
                        ? 'Scheduled • ${_formatScheduleLabel(_scheduledAt!)}'
                        : 'Schedule Download Time',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: hasSchedule ? AppTheme.amber : AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    hasSchedule
                        ? 'Will auto-start at the scheduled time (you can also Start Now anytime)'
                        : 'Start immediately, or schedule for off-peak / later',
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            if (hasSchedule)
              IconButton(
                tooltip: 'Clear schedule',
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                padding: const EdgeInsets.all(4),
                onPressed: () => setState(() => _scheduledAt = null),
                icon: Icon(Icons.close_rounded, size: 17, color: AppTheme.textSecondary),
              ),
            OutlinedButton.icon(
              onPressed: _openSchedulePicker,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                side: BorderSide(
                  color: hasSchedule
                      ? AppTheme.amber.withValues(alpha: 0.50)
                      : Colors.white.withValues(alpha: 0.14),
                ),
              ),
              icon: Icon(
                Icons.access_time_rounded,
                size: 15,
                color: hasSchedule ? AppTheme.amber : AppTheme.textPrimary,
              ),
              label: Text(
                hasSchedule ? 'Change' : 'Set Time',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: hasSchedule ? AppTheme.amber : AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrimStrip(MediaInfo media) {
    final totalSec = media.duration > 0 ? media.duration : 0;
    final canSlide = totalSec >= 2;
    final maxSlider = canSlide ? totalSec.toDouble() : 60.0;
    final safeStart = _trimStartSec.clamp(0, canSlide ? totalSec - 1 : 59);
    final safeEnd = _trimEndSec.clamp(safeStart + 1, canSlide ? totalSec : 60);
    final clipLen = (safeEnd - safeStart).clamp(1, 86400);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _enableTrim
            ? AppTheme.secondary.withValues(alpha: 0.09)
            : AppTheme.surface.withValues(alpha: 0.45),
        border: Border(
          bottom: BorderSide(
            color: _enableTrim
                ? AppTheme.secondary.withValues(alpha: 0.35)
                : Colors.white.withValues(alpha: 0.06),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.content_cut_rounded,
                size: 18,
                color: _enableTrim ? AppTheme.secondary : AppTheme.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Trim Video / Clip Range',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      _enableTrim
                          ? 'Clip: ${formatDuration(safeStart)} → ${formatDuration(safeEnd)} (${formatDuration(clipLen)} selected)'
                          : (canSlide
                              ? 'Download only a specific part of this ${formatDuration(totalSec)} video'
                              : 'Trim unavailable (video duration unknown)'),
                      style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              Switch(
                value: _enableTrim,
                onChanged: canSlide
                    ? (val) async {
                        if (val && !await _ensurePro('Video Trim / Clip Range')) return;
                        if (!mounted) return;
                        setState(() {
                          _enableTrim = val;
                          if (val && (_trimEndSec <= _trimStartSec || _trimEndSec > totalSec)) {
                            _trimStartSec = 0;
                            _trimEndSec = totalSec;
                          }
                        });
                      }
                    : null,
              ),
            ],
          ),
          if (_enableTrim && canSlide) ...[
            const SizedBox(height: 6),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: AppTheme.secondary,
                inactiveTrackColor: AppTheme.secondary.withValues(alpha: 0.22),
                thumbColor: AppTheme.secondary,
                overlayColor: AppTheme.secondary.withValues(alpha: 0.16),
                trackHeight: 4,
              ),
              child: RangeSlider(
                values: RangeValues(safeStart.toDouble(), safeEnd.toDouble()),
                min: 0,
                max: maxSlider,
                onChanged: (vals) {
                  final s = vals.start.round().clamp(0, totalSec - 1);
                  final e = vals.end.round().clamp(s + 1, totalSec);
                  setState(() {
                    _trimStartSec = s;
                    _trimEndSec = e;
                  });
                },
              ),
            ),
            Row(
              children: [
                _TrimTimePill(
                  label: 'Start',
                  time: formatDuration(safeStart),
                  onMinus: () => setState(() => _trimStartSec = (safeStart - 5).clamp(0, safeEnd - 1)),
                  onPlus: () => setState(() => _trimStartSec = (safeStart + 5).clamp(0, safeEnd - 1)),
                ),
                const Spacer(),
                _TrimTimePill(
                  label: 'End',
                  time: formatDuration(safeEnd),
                  onMinus: () => setState(() => _trimEndSec = (safeEnd - 5).clamp(safeStart + 1, totalSec)),
                  onPlus: () => setState(() => _trimEndSec = (safeEnd + 5).clamp(safeStart + 1, totalSec)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSubtitleStrip(MediaInfo media) {
    final tracks = media.subtitles;
    final hasTracks = tracks.isNotEmpty;
    final selectedTrack = hasTracks
        ? tracks.firstWhere((t) => t.code == _selectedSubtitleLang, orElse: () => tracks.first)
        : null;
    final anySubsOn = _downloadSubtitles || _requestAiSubtitles;
    final usingAi = (!hasTracks && anySubsOn) || (hasTracks && anySubsOn && _translateOriginalSub);
    final accent = usingAi ? AppTheme.amber : AppTheme.cyan;
    final detectedVideoLangName = SubtitleAiService.friendlyLanguageName(media.language);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: anySubsOn
            ? accent.withValues(alpha: 0.08)
            : AppTheme.surface.withValues(alpha: 0.45),
        border: Border(
          bottom: BorderSide(
            color: anySubsOn
                ? accent.withValues(alpha: 0.32)
                : Colors.white.withValues(alpha: 0.06),
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                hasTracks ? Icons.subtitles_rounded : Icons.auto_awesome_rounded,
                size: 18,
                color: anySubsOn ? accent : AppTheme.textSecondary,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Include Subtitles with Video (.srt)',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      hasTracks
                          ? 'Original subtitles available (${tracks.length} language${tracks.length == 1 ? '' : 's'})'
                          : 'No original subtitles found • AI can generate from audio',
                      style: TextStyle(
                        fontSize: 11,
                        color: hasTracks ? AppTheme.emerald : AppTheme.amber,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: anySubsOn,
                onChanged: (val) => setState(() {
                  if (!val) {
                    _downloadSubtitles = false;
                    _requestAiSubtitles = false;
                    _translateOriginalSub = false;
                  } else if (hasTracks) {
                    _downloadSubtitles = true;
                    _requestAiSubtitles = false;
                    _selectedSubtitleLang = selectedTrack!.code;
                  } else {
                    _downloadSubtitles = false;
                    _requestAiSubtitles = true;
                  }
                }),
              ),
            ],
          ),
          if (anySubsOn) ...[
            if (hasTracks) ...[
              const SizedBox(height: 10),
              Text(
                '1. Original Subtitle Track',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.inputFill.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.38)),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: selectedTrack!.code,
                        isDense: true,
                        dropdownColor: AppTheme.surface,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                        items: tracks
                            .map((t) => DropdownMenuItem<String>(
                                  value: t.code,
                                  child: Text(t.displayLabel),
                                ))
                            .toList(),
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedSubtitleLang = val);
                        },
                      ),
                    ),
                  ),
                  FilterChip(
                    selected: _embedSubtitles,
                    onSelected: (v) => setState(() => _embedSubtitles = v),
                    avatar: Icon(
                      Icons.closed_caption_rounded,
                      size: 15,
                      color: _embedSubtitles ? Colors.white : AppTheme.cyan,
                    ),
                    label: Text(
                      'Embed inside MP4',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: _embedSubtitles ? Colors.white : AppTheme.textPrimary,
                      ),
                    ),
                    selectedColor: AppTheme.primary,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: _translateOriginalSub
                      ? AppTheme.amber.withValues(alpha: 0.10)
                      : Colors.white.withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: _translateOriginalSub
                        ? AppTheme.amber.withValues(alpha: 0.38)
                        : Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.translate_rounded,
                          size: 15,
                          color: _translateOriginalSub ? AppTheme.amber : AppTheme.textSecondary,
                        ),
                        const SizedBox(width: 7),
                        const Expanded(
                          child: Text(
                            'Translate original subtitle to another language (AI)',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                        Switch.adaptive(
                          value: _translateOriginalSub,
                          onChanged: (v) async {
                            if (v && !await _ensurePro('AI Subtitles & Auto-Translation')) return;
                            if (!mounted) return;
                            setState(() {
                              _translateOriginalSub = v;
                              if (v && _selectedAiSubtitleLang == 'auto') {
                                _selectedAiSubtitleLang = 'si';
                              }
                            });
                          },
                        ),
                      ],
                    ),
                    if (_translateOriginalSub) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: SubtitleAiService.supportedLanguages
                            .where((opt) => opt.$1 != 'auto')
                            .take(7)
                            .map((opt) {
                          final selected = _selectedAiSubtitleLang == opt.$1;
                          return ChoiceChip(
                            label: Text(
                              opt.$2,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                color: selected ? Colors.black : AppTheme.textPrimary,
                              ),
                            ),
                            selected: selected,
                            selectedColor: AppTheme.amber,
                            onSelected: (_) => setState(() => _selectedAiSubtitleLang = opt.$1),
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
            ] else ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.amber.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.amber.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded, size: 15, color: AppTheme.amber),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'No original subtitles exist for this video. AI will generate subtitles from the audio ($detectedVideoLangName).',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Choose Subtitle Language:',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: SubtitleAiService.supportedLanguages.take(7).map((opt) {
                  final selected = _selectedAiSubtitleLang == opt.$1;
                  return ChoiceChip(
                    label: Text(
                      opt.$2,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                        color: selected ? Colors.black : AppTheme.textPrimary,
                      ),
                    ),
                    selected: selected,
                    selectedColor: AppTheme.amber,
                    onSelected: (_) => setState(() => _selectedAiSubtitleLang = opt.$1),
                  );
                }).toList(),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _startSubtitleOnly(
    MediaInfo media, {
    required String langCode,
    required String langLabel,
    required bool useAi,
    String? sourceTrackUrl,
    String? translateToLang,
    String? translateToLabel,
  }) async {
    final needsPro = useAi || (translateToLang != null && translateToLang.isNotEmpty);
    if (needsPro && !await _ensurePro('AI Subtitles & Auto-Translation')) return;
    widget.controller.startSubtitleOnlyDownload(
      media,
      langCode: langCode,
      langLabel: langLabel,
      useAi: useAi,
      sourceTrackUrl: sourceTrackUrl,
      translateToLang: translateToLang,
      translateToLabel: translateToLabel,
      overrideOutputDir: _customVideoSaveDir,
      isPrivate: _saveToPrivateVault,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          translateToLabel != null
              ? 'Translating original $langLabel → $translateToLabel (.SRT) — check Downloads'
              : (useAi
                  ? 'Generating AI .SRT from audio ($langLabel) — check Downloads'
                  : 'Downloading original .SRT ($langLabel)'),
        ),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Downloads',
          onPressed: widget.onNavigateToDownloads,
        ),
      ),
    );
  }

  Widget _buildSubtitlesOnlyList(MediaInfo media) {
    final estBytes = (media.duration > 0 ? media.duration * 28 : 12000).clamp(2048, 256000);
    final estSize = formatFileSize(estBytes, estimated: true);
    final detectedLangName = SubtitleAiService.friendlyLanguageName(media.language);
    final tracks = media.subtitles;
    final hasOriginal = tracks.isNotEmpty;
    final selectedOrig = hasOriginal
        ? tracks.firstWhere(
            (t) => t.code == _srtTabSelectedTrackCode,
            orElse: () => tracks.first,
          )
        : null;
    final targetOptions = SubtitleAiService.supportedLanguages
        .where((opt) => hasOriginal ? opt.$1 != 'auto' : true)
        .take(8)
        .toList();
    final selectedTargetOpt = targetOptions.firstWhere(
      (opt) => opt.$1 == _srtTabTargetLang,
      orElse: () => targetOptions.first,
    );

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasOriginal) ...[
            // CARD 1: Download Original Subtitle Directly (Instant, Free, Exact Timing)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.cyan.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.34)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.subtitles_rounded, size: 18, color: AppTheme.cyan),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Original Subtitles Available (${tracks.length})',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppTheme.cyan),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppTheme.surface.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                        ),
                        child: Text(
                          estSize,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Download the original .SRT subtitle file directly without downloading the video.',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.inputFill.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.38)),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: selectedOrig!.code,
                              isExpanded: true,
                              dropdownColor: AppTheme.surface,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                              items: tracks
                                  .map((t) => DropdownMenuItem<String>(
                                        value: t.code,
                                        child: Text(
                                          '${t.displayLabel} (${t.code})',
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ))
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) setState(() => _srtTabSelectedTrackCode = val);
                              },
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        onPressed: () => _startSubtitleOnly(
                          media,
                          langCode: selectedOrig.code,
                          langLabel: selectedOrig.name,
                          useAi: false,
                          sourceTrackUrl: selectedOrig.url,
                        ),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.cyan,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 17),
                        label: const Text('Download .SRT', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // CARD 2: Translate the Selected Original Subtitle to Any Language (Fast & Exact Timing)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.amber.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.amber.withValues(alpha: 0.34)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.translate_rounded, size: 18, color: AppTheme.amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Translate Original Subtitle (AI)',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppTheme.amber),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Translates "${selectedOrig.name}" directly into your chosen language — preserves exact timestamps.',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: targetOptions.map((opt) {
                      final active = opt.$1 == selectedTargetOpt.$1;
                      return ChoiceChip(
                        label: Text(
                          opt.$2,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                            color: active ? Colors.black : AppTheme.textPrimary,
                          ),
                        ),
                        selected: active,
                        selectedColor: AppTheme.amber,
                        onSelected: (_) => setState(() => _srtTabTargetLang = opt.$1),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _startSubtitleOnly(
                        media,
                        langCode: selectedOrig.code,
                        langLabel: selectedOrig.name,
                        useAi: false,
                        sourceTrackUrl: selectedOrig.url,
                        translateToLang: selectedTargetOpt.$1,
                        translateToLabel: selectedTargetOpt.$2,
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.amber,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                      ),
                      icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                      label: Text(
                        'Translate ${selectedOrig.name} → ${selectedTargetOpt.$2} (.SRT)',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ] else ...[
            // NO ORIGINAL SUBTITLES -> Clear Explanation + AI Audio Generator
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.rose.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.rose.withValues(alpha: 0.34)),
              ),
              child: Row(
                children: [
                  Icon(Icons.subtitles_off_rounded, size: 20, color: AppTheme.rose),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'No original subtitles available for this video',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'You can generate accurate .SRT subtitles from the video\'s audio using AI below.',
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.amber.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.amber.withValues(alpha: 0.34)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.auto_awesome_rounded, size: 18, color: AppTheme.amber),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Generate AI Subtitles from Audio (.SRT)',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppTheme.amber),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: AppTheme.surface.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                        ),
                        child: Text(
                          estSize,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    'Detected audio: $detectedLangName • Select the subtitle language you want:',
                    style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    children: targetOptions.map((opt) {
                      final active = opt.$1 == selectedTargetOpt.$1;
                      return ChoiceChip(
                        label: Text(
                          opt.$2,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                            color: active ? Colors.black : AppTheme.textPrimary,
                          ),
                        ),
                        selected: active,
                        selectedColor: AppTheme.amber,
                        onSelected: (_) => setState(() => _srtTabTargetLang = opt.$1),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => _startSubtitleOnly(
                        media,
                        langCode: selectedTargetOpt.$1,
                        langLabel: selectedTargetOpt.$2,
                        useAi: true,
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.amber,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                      ),
                      icon: const Icon(Icons.auto_awesome_rounded, size: 17),
                      label: Text(
                        'Generate ${selectedTargetOpt.$2} .SRT from Audio',
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFormatsCard(MediaInfo media) {
    final formats = _activeTab == 'Video' ? media.videoFormats : media.audioFormats;
    final looksGenericLowRes = _activeTab == 'Video' &&
        media.videoFormats.isNotEmpty &&
        media.videoFormats.every((v) => v.height > 0 ? v.height <= 480 : true) &&
        media.videoFormats.length <= 2;

    return GlassCard(
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            color: const Color(0xFF070C1A).withValues(alpha: 0.7),
            child: Row(
              children: [
                Expanded(
                  child: _TabButton(
                    selected: _activeTab == 'Video',
                    icon: Icons.videocam_rounded,
                    label: 'Video',
                    count: media.videoFormats.length,
                    gradient: const LinearGradient(colors: [AppTheme.primary, Color(0xFF4F46E5)]),
                    onTap: () => setState(() => _activeTab = 'Video'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _TabButton(
                    selected: _activeTab == 'Audio',
                    icon: Icons.music_note_rounded,
                    label: 'Audio',
                    count: media.audioFormats.length,
                    gradient: const LinearGradient(colors: [AppTheme.secondary, Color(0xFF7E22CE)]),
                    onTap: () => setState(() => _activeTab = 'Audio'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _TabButton(
                    selected: _activeTab == 'Subtitles',
                    icon: Icons.subtitles_rounded,
                    label: 'SRT',
                    count: media.subtitles.length,
                    gradient: LinearGradient(colors: [AppTheme.cyan, AppTheme.emerald]),
                    onTap: () => setState(() => _activeTab = 'Subtitles'),
                  ),
                ),
              ],
            ),
          ),
          _buildSaveLocationStrip(isPlaylist: false),
          _buildPrivateVaultStrip(isPlaylist: false),
          if (_activeTab != 'Subtitles') _buildScheduleStrip(isPlaylist: false),
          if (_activeTab != 'Subtitles') _buildTrimStrip(media),
          if (_activeTab == 'Video') _buildSubtitleStrip(media),
          if (_activeTab == 'Subtitles')
            _buildSubtitlesOnlyList(media)
          else ...[
          if (looksGenericLowRes)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.emerald.withValues(alpha: 0.10),
                border: Border(bottom: BorderSide(color: AppTheme.emerald.withValues(alpha: 0.25))),
              ),
              child: Row(
                children: [
                  Icon(Icons.radar_rounded, size: 18, color: AppTheme.emerald),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'Only basic format detected. Use Browser Sniff (HD) to unlock 720p / 1080p streams.',
                      style: TextStyle(fontSize: 12, color: Color(0xFFA7F3D0)),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _launchBrowserSniffer,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.emerald,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    ),
                    child: const Text('Sniff HD', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
          if (formats.isEmpty)
            Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: [
                  Text(
                    'No ${_activeTab.toLowerCase()} formats found directly.',
                    style: TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _launchBrowserSniffer,
                    style: FilledButton.styleFrom(backgroundColor: AppTheme.emerald, foregroundColor: Colors.black),
                    icon: const Icon(Icons.radar_rounded, size: 17),
                    label: const Text('Sniff HD Streams in Browser', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: formats.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: Colors.white.withValues(alpha: 0.06)),
              itemBuilder: (context, index) {
                final f = formats[index];
                final badgeColor = _badgeColor(f.badge);
                final bitrateText = formatBitrate(f.bitrate);
                final sizeText = formatFileSize(f.filesize, estimated: f.filesizeEstimated);
                final isVideo = f.type == 'Video';

                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: (isVideo ? AppTheme.primary : AppTheme.secondary).withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(13),
                          border: Border.all(
                            color: (isVideo ? AppTheme.primary : AppTheme.secondary).withValues(alpha: 0.25),
                          ),
                        ),
                        child: Icon(
                          isVideo ? Icons.movie_creation_outlined : Icons.graphic_eq_rounded,
                          color: isVideo ? const Color(0xFFA5B4FC) : const Color(0xFFD8B4FE),
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  f.label,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                if (f.badge.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(7),
                                      border: Border.all(color: badgeColor.withValues(alpha: 0.4)),
                                    ),
                                    child: Text(
                                      f.badge,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: badgeColor,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(5),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                                  ),
                                  child: Text(
                                    f.ext.toUpperCase(),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                                if (f.resolution.isNotEmpty)
                                  Text(f.resolution, style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                                if (f.fps != null && f.fps! > 0)
                                  Text(
                                    '${f.fps} fps',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: f.fps! >= 50 ? AppTheme.amber : AppTheme.textSecondary,
                                      fontWeight: f.fps! >= 50 ? FontWeight.w600 : FontWeight.normal,
                                    ),
                                  ),
                                if (bitrateText != null)
                                  Text('• $bitrateText', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                                if (f.vcodec.isNotEmpty)
                                  Text('• ${f.vcodec}', style: TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                                if (f.acodec.isNotEmpty)
                                  Text(
                                    '• ${isVideo ? 'Audio: ${f.acodec}' : f.acodec}',
                                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF070C1A),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                            ),
                            child: Text(
                              sizeText,
                              style: TextStyle(
                                fontSize: 12,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w700,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Builder(builder: (_) {
                            final proLocked = !widget.controller.isProActive && LicenseService.isFormatPro(f);
                            return FilledButton.icon(
                              onPressed: () => _startDownload(media, f),
                              style: FilledButton.styleFrom(
                                backgroundColor: proLocked ? AppTheme.amber : Colors.white,
                                foregroundColor: const Color(0xFF050814),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                              ),
                              icon: Icon(
                                proLocked ? Icons.lock_rounded : Icons.download_rounded,
                                size: 17,
                              ),
                              label: Text(
                                proLocked ? 'PRO' : 'Download',
                                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                              ),
                            );
                          }),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _LiveActiveDownloadBanner extends StatelessWidget {
  final DownloadTask task;
  final int extraCount;
  final VoidCallback onCancel;
  final VoidCallback onOpenDownloads;

  const _LiveActiveDownloadBanner({
    required this.task,
    required this.extraCount,
    required this.onCancel,
    required this.onOpenDownloads,
  });

  @override
  Widget build(BuildContext context) {
    final isProcessing = task.status == DownloadStatus.processing;
    return GlassCard(
      padding: const EdgeInsets.all(14),
      tintColor: AppTheme.primary.withValues(alpha: 0.13),
      borderColor: AppTheme.primary.withValues(alpha: 0.42),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 36,
                height: 36,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: isProcessing ? null : (task.progress / 100.0).clamp(0.0, 1.0),
                      strokeWidth: 3.4,
                      backgroundColor: AppTheme.surfaceLight,
                      color: isProcessing ? AppTheme.secondary : AppTheme.emerald,
                    ),
                    Text(
                      '${task.progress.round()}%',
                      style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isProcessing
                          ? task.statusLine
                          : '${task.formatLabel}${extraCount > 0 ? ' (+$extraCount more)' : ''}',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              TextButton(onPressed: onOpenDownloads, child: const Text('View')),
              IconButton(
                tooltip: 'Cancel',
                onPressed: onCancel,
                icon: Icon(Icons.close_rounded, size: 18, color: AppTheme.rose),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: isProcessing ? null : (task.progress / 100.0).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: AppTheme.surfaceLight,
              color: isProcessing ? AppTheme.secondary : AppTheme.emerald,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _MetaChip(
                icon: Icons.percent_rounded,
                label: '${task.progress.toStringAsFixed(1)}%',
                highlight: AppTheme.emerald,
              ),
              if (task.speed.isNotEmpty)
                _MetaChip(
                  icon: Icons.speed_rounded,
                  label: task.speed,
                  highlight: AppTheme.cyan,
                ),
              if (task.eta.isNotEmpty)
                _MetaChip(
                  icon: Icons.timer_outlined,
                  label: '${task.eta} remaining',
                  highlight: AppTheme.amber,
                ),
              if (task.totalSizeText.isNotEmpty)
                _MetaChip(
                  icon: Icons.storage_rounded,
                  label: task.downloadedText.isNotEmpty
                      ? '${task.downloadedText} / ${task.totalSizeText}'
                      : task.totalSizeText,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EngineStatusPill extends StatelessWidget {
  final bool initializing;
  final EngineStatus? status;

  const _EngineStatusPill({required this.initializing, required this.status});

  @override
  Widget build(BuildContext context) {
    final ready = status?.ready == true;
    final color = initializing ? AppTheme.amber : (ready ? AppTheme.emerald : AppTheme.rose);
    final label = initializing ? 'Starting...' : (ready ? 'Ready' : 'Setup');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color)),
        ],
      ),
    );
  }
}

class _OverlayPill extends StatelessWidget {
  final String text;
  final Color? color;

  const _OverlayPill({required this.text, this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: color ?? Colors.black.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? highlight;

  const _MetaChip({required this.icon, required this.label, this.highlight});

  @override
  Widget build(BuildContext context) {
    final fg = highlight ?? AppTheme.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
      decoration: BoxDecoration(
        color: highlight != null ? highlight!.withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: highlight != null ? highlight!.withValues(alpha: 0.35) : Colors.white.withValues(alpha: 0.09),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 11.5, color: fg, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _TrimTimePill extends StatelessWidget {
  final String label;
  final String time;
  final VoidCallback onMinus;
  final VoidCallback onPlus;

  const _TrimTimePill({
    required this.label,
    required this.time,
    required this.onMinus,
    required this.onPlus,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: AppTheme.inputFill.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.secondary.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onMinus,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(Icons.remove_rounded, size: 15, color: AppTheme.textSecondary),
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '$label: ',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
          ),
          Text(
            time,
            style: TextStyle(
              fontSize: 11.5,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w800,
              color: AppTheme.textPrimary,
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: onPlus,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(Icons.add_rounded, size: 15, color: AppTheme.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String label;
  final int count;
  final Gradient gradient;
  final VoidCallback onTap;

  const _TabButton({
    required this.selected,
    required this.icon,
    required this.label,
    required this.count,
    required this.gradient,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          gradient: selected ? gradient : null,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: selected ? Colors.white : AppTheme.textSecondary),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                color: selected ? Colors.white : AppTheme.textSecondary,
              ),
            ),
            const SizedBox(width: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: selected ? Colors.white : AppTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
