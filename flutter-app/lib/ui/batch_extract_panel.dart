import 'dart:ui';
import 'package:flutter/material.dart';
import '../models/media_info.dart';
import '../services/format_parser.dart';
import '../services/license_service.dart';
import '../services/subtitle_ai_service.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';
import 'pro_upgrade_dialog.dart';

/// Holds the extracted `MediaInfo` and per-video format/MP3/SRT selection for one link
/// inside an imported `.txt` batch file.
class BatchVideoSelection {
  final String url;
  MediaInfo? media;
  String? error;
  bool extracting;
  bool selected;

  /// `'video'`, `'audio'`, or `'srt'`
  String mode;
  MediaFormat? chosenFormat;

  // Subtitle options (used in `'video'` and `'srt'` modes)
  bool includeSubs;
  String? origSubCode;
  String? origSubUrl;
  bool translateSub;
  String targetSubLang;

  BatchVideoSelection({
    required this.url,
    this.media,
    this.error,
    this.extracting = false,
    this.selected = true,
    this.mode = 'video',
    this.chosenFormat,
    this.includeSubs = false,
    this.origSubCode,
    this.origSubUrl,
    this.translateSub = false,
    this.targetSubLang = 'si',
  });

  bool get isReady => media != null;

  /// Picks the closest matching format on [media] for a bulk "Apply to All" preset key
  /// (`best_video`, `1080p`, `720p`, `480p`, `mp3_320`, `mp3_192`).
  static ({String mode, MediaFormat? format}) pickMatchingFormat(
    MediaInfo media,
    String presetKey,
  ) {
    if (presetKey == 'mp3_320' || presetKey == 'mp3_192') {
      final targetBitrate = presetKey == 'mp3_320' ? 320 : 192;
      final audio = media.audioFormats;
      if (audio.isEmpty) {
        return (mode: 'video', format: media.videoFormats.isNotEmpty ? media.videoFormats.first : null);
      }
      final exact = audio.where((f) => f.isMp3 && f.mp3Bitrate == targetBitrate).toList();
      if (exact.isNotEmpty) return (mode: 'audio', format: exact.first);
      return (mode: 'audio', format: audio.first);
    }

    final videos = media.videoFormats;
    if (videos.isEmpty) {
      return (mode: 'audio', format: media.audioFormats.isNotEmpty ? media.audioFormats.first : null);
    }
    if (presetKey == 'best_video') {
      return (mode: 'video', format: videos.first);
    }
    final targetH = presetKey == '1080p' ? 1080 : (presetKey == '720p' ? 720 : 480);
    // Find highest available video format with height <= targetH (preferring exact height)
    final matching = videos.where((v) => v.height > 0 && v.height <= targetH).toList()
      ..sort((a, b) => b.height.compareTo(a.height));
    if (matching.isNotEmpty) {
      return (mode: 'video', format: matching.first);
    }
    return (mode: 'video', format: videos.last);
  }

  String summaryLabel() {
    if (media == null) return 'Not extracted';
    if (mode == 'srt') {
      final hasOrig = media!.subtitles.isNotEmpty;
      if (hasOrig && !translateSub) {
        final code = origSubCode ?? media!.subtitles.first.code;
        return 'SRT • Original (${code.toUpperCase()})';
      }
      final targetName = SubtitleAiService.friendlyLanguageName(targetSubLang);
      return hasOrig ? 'SRT • Translate → $targetName' : 'SRT • AI Audio ($targetName)';
    }
    if (mode == 'audio') {
      final fmt = chosenFormat ?? (media!.audioFormats.isNotEmpty ? media!.audioFormats.first : null);
      if (fmt == null) return 'Audio';
      final sz = fmt.filesize != null ? ' • ${formatFileSize(fmt.filesize!)}' : '';
      return '${fmt.label}$sz';
    }
    final fmt = chosenFormat ?? (media!.videoFormats.isNotEmpty ? media!.videoFormats.first : null);
    final base = fmt?.quality.isNotEmpty == true ? '${fmt!.quality} ${fmt.ext.toUpperCase()}' : 'Video';
    final sz = fmt?.filesize != null ? ' • ${formatFileSize(fmt!.filesize!)}' : '';
    final subTag = includeSubs
        ? (translateSub
            ? ' + SRT (${targetSubLang.toUpperCase()})'
            : (media!.subtitles.isNotEmpty
                ? ' + SRT'
                : ' + AI SRT (${targetSubLang.toUpperCase()})'))
        : '';
    return '$base$sz$subTag';
  }
}

class BatchExtractPanel extends StatefulWidget {
  final AppController controller;
  final String? customSaveDir;
  final bool saveToPrivateVault;
  final VoidCallback onNavigateToDownloads;

  const BatchExtractPanel({
    super.key,
    required this.controller,
    required this.customSaveDir,
    required this.saveToPrivateVault,
    required this.onNavigateToDownloads,
  });

  @override
  State<BatchExtractPanel> createState() => _BatchExtractPanelState();
}

class _BatchExtractPanelState extends State<BatchExtractPanel> {
  final List<BatchVideoSelection> _items = [];
  final Set<String> _revealedThumbUrls = {};
  final Set<String> _savingThumbUrls = {};
  int _lastSyncedVersion = -1;
  bool _extractingBatch = false;
  bool _cancelRequested = false;
  int _extractDone = 0;
  int _extractTotal = 0;
  String? _activeBulkPreset;

  static const List<(String, String)> _bulkPresets = [
    ('best_video', 'Best Video'),
    ('1080p', '1080p'),
    ('720p', '720p'),
    ('480p', '480p'),
    ('mp3_320', 'MP3 320k'),
    ('mp3_192', 'MP3 192k'),
  ];

  @override
  void initState() {
    super.initState();
    _syncFromController();
  }

  @override
  void didUpdateWidget(covariant BatchExtractPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncFromController();
  }

  void _syncFromController() {
    final c = widget.controller;
    if (c.importedBatchVersion != _lastSyncedVersion) {
      _lastSyncedVersion = c.importedBatchVersion;
      _items
        ..clear()
        ..addAll(c.importedBatchLinks.map((u) => BatchVideoSelection(url: u)));
      _activeBulkPreset = null;
      _revealedThumbUrls.clear();
      return;
    }
    // Keep removals in sync if controller list shrank
    final validSet = c.importedBatchLinks.toSet();
    _items.removeWhere((it) => !validSet.contains(it.url));
  }

  void _applyDefaultSelection(BatchVideoSelection item, MediaInfo info) {
    item.media = info;
    item.error = null;
    if (_activeBulkPreset != null) {
      final picked = BatchVideoSelection.pickMatchingFormat(info, _activeBulkPreset!);
      item.mode = picked.mode;
      item.chosenFormat = picked.format;
    } else if (info.videoFormats.isNotEmpty) {
      // Default to 720p if Free user, or Best Video if Pro active
      final pro = widget.controller.isProActive;
      final picked = BatchVideoSelection.pickMatchingFormat(info, pro ? 'best_video' : '720p');
      item.mode = picked.mode;
      item.chosenFormat = picked.format;
    } else if (info.audioFormats.isNotEmpty) {
      item.mode = 'audio';
      item.chosenFormat = info.audioFormats.first;
    }
    if (info.subtitles.isNotEmpty) {
      item.origSubCode = info.subtitles.first.code;
      item.origSubUrl = info.subtitles.first.url;
    }
  }

  Future<void> _extractAllPending() async {
    if (_extractingBatch) return;
    final pending = _items.where((it) => it.media == null).toList();
    if (pending.isEmpty) return;

    setState(() {
      _extractingBatch = true;
      _cancelRequested = false;
      _extractDone = 0;
      _extractTotal = pending.length;
    });

    for (final item in pending) {
      if (!mounted || _cancelRequested) break;
      setState(() {
        item.extracting = true;
        item.error = null;
      });
      try {
        final info = await widget.controller.extractMediaForBatch(item.url);
        if (!mounted || _cancelRequested) {
          item.extracting = false;
          break;
        }
        setState(() {
          item.extracting = false;
          _applyDefaultSelection(item, info);
          _extractDone++;
        });
      } catch (e) {
        if (!mounted) break;
        setState(() {
          item.extracting = false;
          item.error = e.toString().replaceFirst('Exception: ', '');
          _extractDone++;
        });
      }
    }

    if (mounted) {
      final wasStopped = _cancelRequested;
      setState(() {
        _extractingBatch = false;
        _cancelRequested = false;
      });
      if (wasStopped) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Stopped extraction ($_extractDone of $_extractTotal processed)'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  Future<void> _extractSingleItem(BatchVideoSelection item) async {
    if (item.extracting) return;
    setState(() {
      item.extracting = true;
      item.error = null;
    });
    try {
      final info = await widget.controller.extractMediaForBatch(item.url);
      if (!mounted) return;
      setState(() {
        item.extracting = false;
        _applyDefaultSelection(item, info);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        item.extracting = false;
        item.error = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _stopExtraction() {
    if (!_extractingBatch) return;
    setState(() => _cancelRequested = true);
    widget.controller.cancelExtract();
  }

  void _applyPresetToAll(String presetKey) {
    setState(() {
      _activeBulkPreset = presetKey;
      for (final item in _items) {
        if (item.media == null) continue;
        final picked = BatchVideoSelection.pickMatchingFormat(item.media!, presetKey);
        item.mode = picked.mode;
        item.chosenFormat = picked.format;
      }
    });
  }

  Future<bool> _ensurePro(String featureName) async {
    if (widget.controller.isProActive) return true;
    return await showProUpgradeDialog(
      context,
      controller: widget.controller,
      lockedFeatureName: featureName,
    );
  }

  Future<void> _startBulkDownload() async {
    final readySelected = _items.where((it) => it.selected && it.media != null).toList();
    if (readySelected.isEmpty) return;

    // Check Pro gates upfront once so user isn't prompted 10 times
    final needsProFormat = readySelected.any(
      (it) => it.mode != 'srt' && it.chosenFormat != null && LicenseService.isFormatPro(it.chosenFormat!),
    );
    if (needsProFormat && !await _ensurePro('Full HD / 4K / 320 kbps Bulk Download')) {
      return;
    }
    final needsProAiSubs = readySelected.any((it) {
      final hasOrig = it.media!.subtitles.isNotEmpty;
      if (it.mode == 'srt') return !hasOrig || it.translateSub;
      return it.mode == 'video' && it.includeSubs && (!hasOrig || it.translateSub);
    });
    if (needsProAiSubs && !await _ensurePro('AI Subtitles & Auto-Translation')) {
      return;
    }

    final c = widget.controller;
    int started = 0;

    for (final item in readySelected) {
      final media = item.media!;
      final isPrivate = widget.saveToPrivateVault || AppController.isSensitiveMedia(media);

      if (item.mode == 'srt') {
        final hasOrig = media.subtitles.isNotEmpty;
        if (hasOrig) {
          final track = media.subtitles.firstWhere(
            (t) => t.code == item.origSubCode,
            orElse: () => media.subtitles.first,
          );
          await c.startSubtitleOnlyDownload(
            media,
            langCode: track.code,
            langLabel: track.name,
            useAi: false,
            sourceTrackUrl: track.url,
            translateToLang: item.translateSub ? item.targetSubLang : null,
            translateToLabel: item.translateSub
                ? SubtitleAiService.friendlyLanguageName(item.targetSubLang)
                : null,
            overrideOutputDir: widget.customSaveDir,
            isPrivate: isPrivate,
          );
        } else {
          await c.startSubtitleOnlyDownload(
            media,
            langCode: item.targetSubLang,
            langLabel: SubtitleAiService.friendlyLanguageName(item.targetSubLang),
            useAi: true,
            overrideOutputDir: widget.customSaveDir,
            isPrivate: isPrivate,
          );
        }
        started++;
        continue;
      }

      final fmt = item.chosenFormat ??
          (item.mode == 'audio'
              ? (media.audioFormats.isNotEmpty ? media.audioFormats.first : null)
              : (media.videoFormats.isNotEmpty ? media.videoFormats.first : null));
      if (fmt == null) continue;

      final isVideo = item.mode == 'video';
      final hasOrig = media.subtitles.isNotEmpty;
      final useOrigSub = isVideo && item.includeSubs && hasOrig;
      final useTranslateOrig = useOrigSub && item.translateSub;
      final useAiAudioSub = isVideo && item.includeSubs && !hasOrig;

      await c.startDownload(
        media,
        fmt,
        overrideOutputDir: widget.customSaveDir,
        isPrivate: isPrivate,
        subtitleLang: useOrigSub ? (item.origSubCode ?? media.subtitles.first.code) : null,
        subtitleUrl: useOrigSub ? item.origSubUrl : null,
        generateAiSubtitles: useTranslateOrig || useAiAudioSub,
        aiSubtitleLang: (useTranslateOrig || useAiAudioSub) ? item.targetSubLang : null,
      );
      started++;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Started bulk download for $started item${started == 1 ? '' : 's'}'),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'Downloads',
          onPressed: widget.onNavigateToDownloads,
        ),
      ),
    );
  }

  Future<void> _saveBatchItemThumbnail(MediaInfo media, String itemUrl) async {
    if (_savingThumbUrls.contains(itemUrl)) return;
    setState(() => _savingThumbUrls.add(itemUrl));
    try {
      final savedPath = await widget.controller.saveThumbnail(
        media,
        overrideOutputDir: widget.customSaveDir,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Thumbnail saved: ${savedPath.split(RegExp(r'[/\\]')).last}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not save thumbnail: ${e.toString().replaceFirst('Exception: ', '')}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) setState(() => _savingThumbUrls.remove(itemUrl));
    }
  }

  void _showLargeThumbnailPreview(MediaInfo media, String itemUrl) {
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
                    onPressed: _savingThumbUrls.contains(itemUrl)
                        ? null
                        : () {
                            Navigator.of(ctx).pop();
                            _saveBatchItemThumbnail(media, itemUrl);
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

  Future<void> _openPerVideoFormatPicker(BatchVideoSelection item) async {
    final media = item.media;
    if (media == null) return;
    final isWide = MediaQuery.of(context).size.width >= 700;

    final content = _PerVideoFormatSheet(
      media: media,
      selection: item,
      onChanged: () {
        if (mounted) setState(() => _activeBulkPreset = null);
      },
    );

    if (isWide) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: AppTheme.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
            child: content,
          ),
        ),
      );
    } else {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: AppTheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.92,
          builder: (_, _) => content,
        ),
      );
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final sourceName = c.importedBatchSourceName ?? 'links.txt';
    final extractedCount = _items.where((it) => it.media != null).length;
    final pendingCount = _items.where((it) => it.media == null).length;
    final selectedReady = _items.where((it) => it.selected && it.media != null).toList();
    final allSelected = extractedCount > 0 && selectedReady.length == extractedCount;

    final vidCount = selectedReady.where((it) => it.mode == 'video').length;
    final audCount = selectedReady.where((it) => it.mode == 'audio').length;
    final srtCount = selectedReady.where((it) => it.mode == 'srt').length;
    final breakdownParts = <String>[
      if (vidCount > 0) '$vidCount Video',
      if (audCount > 0) '$audCount MP3',
      if (srtCount > 0) '$srtCount SRT',
    ];

    return GlassCard(
      padding: const EdgeInsets.all(14),
      radius: 20,
      tintColor: AppTheme.primary.withValues(alpha: 0.08),
      borderColor: AppTheme.primary.withValues(alpha: 0.34),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  gradient: AppTheme.primaryGradient,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(Icons.description_rounded, size: 19, color: Colors.white),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$sourceName • ${_items.length} link${_items.length == 1 ? '' : 's'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      _extractingBatch
                          ? (_cancelRequested
                              ? 'Stopping extraction...'
                              : 'Extracting $_extractDone / $_extractTotal...')
                          : (extractedCount == 0
                              ? 'Extract all links first, then pick Video / MP3 / SRT per video'
                              : '$extractedCount extracted • Tap any card to customize Video / MP3 / SRT'),
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              if (pendingCount > 0 && !_extractingBatch)
                FilledButton.icon(
                  onPressed: _extractAllPending,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  icon: const Icon(Icons.auto_awesome_rounded, size: 15),
                  label: Text(
                    extractedCount > 0 ? 'Extract Remaining ($pendingCount)' : 'Extract All ($pendingCount)',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                  ),
                ),
              if (_extractingBatch)
                FilledButton.icon(
                  onPressed: _cancelRequested ? null : _stopExtraction,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.rose,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  icon: const Icon(Icons.stop_rounded, size: 16),
                  label: const Text('Stop', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                ),
              if (!_extractingBatch) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Clear batch list',
                  onPressed: c.clearImportedBatchLinks,
                  icon: Icon(Icons.close_rounded, size: 18, color: AppTheme.textSecondary),
                ),
              ],
            ],
          ),

          if (_extractingBatch && _extractTotal > 0) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: _extractDone / _extractTotal,
                minHeight: 5,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                color: AppTheme.cyan,
              ),
            ),
          ],

          // Quick "Apply Same Format to All" Strip (appears once >= 1 video is extracted)
          if (extractedCount > 0) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  'Same format for all:',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      for (final it in _items) {
                        if (it.media != null) it.selected = !allSelected;
                      }
                    });
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    minimumSize: const Size(0, 26),
                  ),
                  icon: Icon(
                    allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
                    size: 14,
                  ),
                  label: Text(
                    allSelected ? 'Deselect All' : 'Select All',
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _bulkPresets.map((p) {
                  final active = _activeBulkPreset == p.$1;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(
                        p.$2,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                        ),
                      ),
                      selected: active,
                      onSelected: (_) => _applyPresetToAll(p.$1),
                    ),
                  );
                }).toList(),
              ),
            ),
          ],

          const SizedBox(height: 12),

          // Full-size single-link-style per-video cards (natural page scroll, zero cramped inner box)
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, idx) => _buildBatchItemCard(_items[idx], idx),
          ),

          // Sticky Bottom Bulk Download Bar
          if (extractedCount > 0) ...[
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: (_extractingBatch || selectedReady.isEmpty) ? null : _startBulkDownload,
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                ),
                icon: const Icon(Icons.download_for_offline_rounded, size: 19),
                label: Text(
                  selectedReady.isEmpty
                      ? 'Select at least 1 video to Bulk Download'
                      : 'Bulk Download (${selectedReady.length})${breakdownParts.isNotEmpty ? ' • ${breakdownParts.join(' · ')}' : ''}',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBatchItemCard(BatchVideoSelection item, int idx) {
    final media = item.media;
    const shieldViolet = Color(0xFF9B8AFB);

    if (media == null) {
      final isSens = AppController.isSensitiveUrl(item.url);
      final displayUrl = isSens ? AppController.maskSensitiveUrl(item.url) : item.url;
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: AppTheme.surface.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: item.error != null
                ? AppTheme.rose.withValues(alpha: 0.42)
                : AppTheme.subtleBorder,
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: item.extracting
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(
                      '${idx + 1}.',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.textSecondary),
                    ),
            ),
            if (isSens) ...[
              const Icon(Icons.shield_rounded, size: 13.5, color: shieldViolet),
              const SizedBox(width: 5),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: isSens ? shieldViolet : AppTheme.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (item.error != null)
                    Text(
                      item.error!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: AppTheme.rose),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            TextButton(
              onPressed: item.extracting ? null : () => _extractSingleItem(item),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                minimumSize: const Size(0, 28),
              ),
              child: Text(
                item.error != null ? 'Retry' : 'Extract',
                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              tooltip: 'Remove',
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              padding: EdgeInsets.zero,
              onPressed: _extractingBatch
                  ? null
                  : () {
                      setState(() => _items.remove(item));
                      widget.controller.removeImportedBatchLink(item.url);
                    },
              icon: Icon(Icons.close_rounded, size: 15, color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }

    // Full-size Single-Link-Style Video Card (Large 16:9 Thumbnail + Zoom + Save Thumbnail + Full Details + Format Picker)
    final isSens = AppController.isSensitiveMedia(media);
    final shieldActive = isSens && !_revealedThumbUrls.contains(item.url);
    final displayTitle = shieldActive ? AppController.maskSensitiveTitle(media.title) : media.title;
    final canZoomThumb = !shieldActive && media.thumbnail != null && media.thumbnail!.isNotEmpty;
    final savingThumb = _savingThumbUrls.contains(item.url);
    final modeColor = item.mode == 'srt'
        ? AppTheme.amber
        : (item.mode == 'audio' ? AppTheme.cyan : AppTheme.primary);

    return GlassCard(
      padding: const EdgeInsets.all(14),
      radius: 18,
      tintColor: item.selected
          ? AppTheme.surface.withValues(alpha: 0.72)
          : AppTheme.surface.withValues(alpha: 0.35),
      borderColor: item.selected
          ? modeColor.withValues(alpha: 0.38)
          : AppTheme.subtleBorder,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 560;
          Widget rawThumbImage = media.thumbnail != null
              ? Image.network(
                  media.thumbnail!,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(Icons.movie_outlined, size: 38, color: AppTheme.textSecondary),
                  ),
                )
              : Center(
                  child: Icon(Icons.movie_outlined, size: 38, color: AppTheme.textSecondary),
                );
          if (shieldActive) {
            rawThumbImage = AppTheme.liteMode
                ? Container(
                    color: const Color(0xFF0E1428),
                    child: const Center(
                      child: Icon(Icons.shield_rounded, size: 38, color: shieldViolet),
                    ),
                  )
                : ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: rawThumbImage,
                  );
          }

          final thumbWidget = MouseRegion(
            cursor: (isSens || canZoomThumb)
                ? SystemMouseCursors.click
                : SystemMouseCursors.basic,
            child: GestureDetector(
              onTap: shieldActive
                  ? () => setState(() => _revealedThumbUrls.add(item.url))
                  : (canZoomThumb ? () => _showLargeThumbnailPreview(media, item.url) : null),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(color: AppTheme.surfaceLight),
                      rawThumbImage,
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
                                      Colors.black.withValues(alpha: 0.18),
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
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(color: shieldViolet.withValues(alpha: 0.55)),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.visibility_off_rounded, size: 14, color: shieldViolet),
                                SizedBox(width: 6),
                                Text(
                                  'Protected • Tap to Peek',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      Positioned(
                        top: 8,
                        left: 8,
                        child: _batchOverlayPill(shieldActive ? 'Protected' : media.platform),
                      ),
                      if (media.maxResolution != null)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: _batchOverlayPill(
                            media.maxResolution!,
                            bg: AppTheme.primary.withValues(alpha: 0.90),
                          ),
                        ),
                      if (canZoomThumb)
                        Positioned(
                          bottom: 8,
                          left: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.zoom_in_rounded, size: 12.5, color: Colors.white),
                                SizedBox(width: 4),
                                Text(
                                  'Preview',
                                  style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (media.durationString.isNotEmpty)
                        Positioned(
                          bottom: 8,
                          right: 8,
                          child: _batchOverlayPill(media.durationString),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );

          final infoCol = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: item.selected,
                    visualDensity: VisualDensity.compact,
                    onChanged: (v) => setState(() => item.selected = v ?? true),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${idx + 1}. $displayTitle',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, height: 1.25),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove from batch',
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      setState(() => _items.remove(item));
                      widget.controller.removeImportedBatchLink(item.url);
                    },
                    icon: Icon(Icons.close_rounded, size: 17, color: AppTheme.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (media.uploader.isNotEmpty && !shieldActive)
                    _batchMetaChip(Icons.person_outline_rounded, media.uploader),
                  if (media.durationString.isNotEmpty)
                    _batchMetaChip(Icons.schedule_rounded, media.durationString),
                  if (media.viewCount != null)
                    _batchMetaChip(Icons.visibility_outlined, '${_formatViews(media.viewCount!)} views'),
                  _batchMetaChip(
                    media.subtitles.isNotEmpty ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
                    media.subtitles.isNotEmpty
                        ? '${media.subtitles.length} original subs'
                        : 'No original subs',
                    color: media.subtitles.isNotEmpty ? AppTheme.emerald : AppTheme.textSecondary,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Selected format summary + Per-video action buttons (same features as single-link card!)
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: modeColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: modeColor.withValues(alpha: 0.45)),
                    ),
                    child: Text(
                      item.summaryLabel(),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: modeColor,
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: () => _openPerVideoFormatPicker(item),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    icon: const Icon(Icons.tune_rounded, size: 15),
                    label: const Text('Video / MP3 / SRT', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                  ),
                  if (media.thumbnail != null && media.thumbnail!.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: savingThumb ? null : () => _saveBatchItemThumbnail(media, item.url),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                      ),
                      icon: savingThumb
                          ? const SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(Icons.image_outlined, size: 15, color: AppTheme.accentHighlight),
                      label: Text(
                        savingThumb ? 'Saving...' : 'Save Thumbnail',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  if (isSens)
                    OutlinedButton.icon(
                      onPressed: () => setState(() {
                        if (shieldActive) {
                          _revealedThumbUrls.add(item.url);
                        } else {
                          _revealedThumbUrls.remove(item.url);
                        }
                      }),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: shieldViolet,
                        side: BorderSide(color: shieldViolet.withValues(alpha: 0.45)),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      ),
                      icon: Icon(
                        shieldActive ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                        size: 14,
                      ),
                      label: Text(
                        shieldActive ? 'Peek' : 'Hide',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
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
                SizedBox(width: 248, child: thumbWidget),
                const SizedBox(width: 14),
                Expanded(child: infoCol),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              thumbWidget,
              const SizedBox(height: 12),
              infoCol,
            ],
          );
        },
      ),
    );
  }

  String _formatViews(int count) {
    if (count >= 1000000000) return '${(count / 1000000000).toStringAsFixed(1)}B';
    if (count >= 1000000) return '${(count / 1000000).toStringAsFixed(1)}M';
    if (count >= 1000) return '${(count / 1000).toStringAsFixed(1)}K';
    return '$count';
  }

  Widget _batchOverlayPill(String text, {Color? bg}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7.5, vertical: 3),
      decoration: BoxDecoration(
        color: bg ?? Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(7),
      ),
      child: Text(
        text,
        style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800),
      ),
    );
  }

  Widget _batchMetaChip(IconData icon, String text, {Color? color}) {
    final c = color ?? AppTheme.textSecondary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13.5, color: c),
        const SizedBox(width: 4),
        Text(
          text,
          style: TextStyle(fontSize: 11.5, color: c, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Clean per-video format picker modal (Video / MP3 / SRT Only) so each video in a
/// `.txt` batch can have its own quality, MP3 bitrate, or SRT subtitle settings.
class _PerVideoFormatSheet extends StatefulWidget {
  final MediaInfo media;
  final BatchVideoSelection selection;
  final VoidCallback onChanged;

  const _PerVideoFormatSheet({
    required this.media,
    required this.selection,
    required this.onChanged,
  });

  @override
  State<_PerVideoFormatSheet> createState() => _PerVideoFormatSheetState();
}

class _PerVideoFormatSheetState extends State<_PerVideoFormatSheet> {
  late String _tab;

  @override
  void initState() {
    super.initState();
    _tab = widget.selection.mode;
  }

  @override
  Widget build(BuildContext context) {
    final media = widget.media;
    final sel = widget.selection;
    final isSens = AppController.isSensitiveMedia(media);
    final displayTitle = isSens ? AppController.maskSensitiveTitle(media.title) : media.title;
    final hasOrigSubs = media.subtitles.isNotEmpty;

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        '${isSens ? 'Protected' : media.platform}${media.durationString.isNotEmpty ? ' • ${media.durationString}' : ''}',
                        style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  ),
                  child: const Text('Done', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),

          // 3-tab selector: Video | MP3 | SRT
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                _tabPill('video', 'Video (${media.videoFormats.length})', Icons.videocam_rounded),
                const SizedBox(width: 6),
                _tabPill('audio', 'MP3 (${media.audioFormats.length})', Icons.music_note_rounded),
                const SizedBox(width: 6),
                _tabPill('srt', 'SRT Only', Icons.subtitles_rounded),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Divider(height: 1, color: AppTheme.subtleBorder),

          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: [
                if (_tab == 'video') ...[
                  // Optional Subtitles with Video toggle
                  Container(
                    padding: const EdgeInsets.all(10),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: sel.includeSubs
                          ? AppTheme.cyan.withValues(alpha: 0.08)
                          : Colors.white.withValues(alpha: 0.03),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: sel.includeSubs
                            ? AppTheme.cyan.withValues(alpha: 0.35)
                            : AppTheme.subtleBorder,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.subtitles_rounded, size: 16, color: AppTheme.cyan),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                hasOrigSubs
                                    ? 'Include Subtitles (${media.subtitles.length} original)'
                                    : 'Include AI Subtitles (from Audio)',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                              ),
                            ),
                            Switch.adaptive(
                              value: sel.includeSubs,
                              onChanged: (v) {
                                setState(() {
                                  sel.includeSubs = v;
                                  if (v && hasOrigSubs && sel.origSubCode == null) {
                                    sel.origSubCode = media.subtitles.first.code;
                                    sel.origSubUrl = media.subtitles.first.url;
                                  }
                                });
                                widget.onChanged();
                              },
                            ),
                          ],
                        ),
                        if (sel.includeSubs) ...[
                          if (hasOrigSubs) ...[
                            const SizedBox(height: 6),
                            DropdownButton<String>(
                              value: media.subtitles.any((t) => t.code == sel.origSubCode)
                                  ? sel.origSubCode
                                  : media.subtitles.first.code,
                              isExpanded: true,
                              isDense: true,
                              dropdownColor: AppTheme.surface,
                              items: media.subtitles
                                  .map((t) => DropdownMenuItem(value: t.code, child: Text(t.displayLabel)))
                                  .toList(),
                              onChanged: (val) {
                                if (val == null) return;
                                final tr = media.subtitles.firstWhere((t) => t.code == val);
                                setState(() {
                                  sel.origSubCode = tr.code;
                                  sel.origSubUrl = tr.url;
                                });
                                widget.onChanged();
                              },
                            ),
                            SwitchListTile.adaptive(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Translate original subtitle (AI)',
                                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                              ),
                              value: sel.translateSub,
                              onChanged: (v) {
                                setState(() => sel.translateSub = v);
                                widget.onChanged();
                              },
                            ),
                          ],
                          if (!hasOrigSubs || sel.translateSub) ...[
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: SubtitleAiService.supportedLanguages
                                  .where((o) => hasOrigSubs ? o.$1 != 'auto' : true)
                                  .take(6)
                                  .map((o) {
                                final active = sel.targetSubLang == o.$1;
                                return ChoiceChip(
                                  label: Text(o.$2, style: const TextStyle(fontSize: 11)),
                                  selected: active,
                                  onSelected: (_) {
                                    setState(() => sel.targetSubLang = o.$1);
                                    widget.onChanged();
                                  },
                                );
                              }).toList(),
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                  ...media.videoFormats.map((f) => _formatTile(f, mode: 'video')),
                ] else if (_tab == 'audio') ...[
                  ...media.audioFormats.map((f) => _formatTile(f, mode: 'audio')),
                ] else ...[
                  // SRT Only Tab
                  if (hasOrigSubs) ...[
                    Text(
                      'Original Subtitle Track (${media.subtitles.length} available)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.cyan),
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      initialValue: media.subtitles.any((t) => t.code == sel.origSubCode)
                          ? sel.origSubCode
                          : media.subtitles.first.code,
                      dropdownColor: AppTheme.surface,
                      items: media.subtitles
                          .map((t) => DropdownMenuItem(value: t.code, child: Text('${t.displayLabel} (${t.code})')))
                          .toList(),
                      onChanged: (val) {
                        if (val == null) return;
                        final tr = media.subtitles.firstWhere((t) => t.code == val);
                        setState(() {
                          sel.mode = 'srt';
                          sel.origSubCode = tr.code;
                          sel.origSubUrl = tr.url;
                        });
                        widget.onChanged();
                      },
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Translate original subtitle to another language (AI)',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      value: sel.translateSub,
                      onChanged: (v) {
                        setState(() {
                          sel.mode = 'srt';
                          sel.translateSub = v;
                        });
                        widget.onChanged();
                      },
                    ),
                  ] else ...[
                    Text(
                      'No original subtitles found — AI will generate .SRT from audio:',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.amber),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (!hasOrigSubs || sel.translateSub)
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: SubtitleAiService.supportedLanguages
                          .where((o) => hasOrigSubs ? o.$1 != 'auto' : true)
                          .take(8)
                          .map((o) {
                        final active = sel.targetSubLang == o.$1;
                        return ChoiceChip(
                          label: Text(o.$2, style: const TextStyle(fontSize: 12)),
                          selected: active,
                          onSelected: (_) {
                            setState(() {
                              sel.mode = 'srt';
                              sel.targetSubLang = o.$1;
                            });
                            widget.onChanged();
                          },
                        );
                      }).toList(),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabPill(String key, String label, IconData icon) {
    final active = _tab == key;
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() {
            _tab = key;
            widget.selection.mode = key;
            if (key == 'video' && widget.media.videoFormats.isNotEmpty) {
              if (widget.selection.chosenFormat == null || widget.selection.chosenFormat!.type != 'Video') {
                widget.selection.chosenFormat = widget.media.videoFormats.first;
              }
            } else if (key == 'audio' && widget.media.audioFormats.isNotEmpty) {
              if (widget.selection.chosenFormat == null || widget.selection.chosenFormat!.type != 'Audio') {
                widget.selection.chosenFormat = widget.media.audioFormats.first;
              }
            }
          });
          widget.onChanged();
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
          decoration: BoxDecoration(
            color: active ? AppTheme.primary.withValues(alpha: 0.20) : Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: active ? AppTheme.primary : AppTheme.subtleBorder,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 14, color: active ? AppTheme.primary : AppTheme.textSecondary),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: active ? AppTheme.textPrimary : AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _formatTile(MediaFormat fmt, {required String mode}) {
    final sel = widget.selection;
    final selected = sel.mode == mode && sel.chosenFormat?.formatId == fmt.formatId;
    final sizeText = fmt.filesize != null ? formatFileSize(fmt.filesize!, estimated: fmt.filesizeEstimated) : 'Auto';
    return InkWell(
      onTap: () {
        setState(() {
          sel.mode = mode;
          sel.chosenFormat = fmt;
        });
        widget.onChanged();
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 7),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.03),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppTheme.primary : AppTheme.subtleBorder,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              size: 18,
              color: selected ? AppTheme.primary : AppTheme.textSecondary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    fmt.label,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    '${fmt.ext.toUpperCase()}${fmt.resolution.isNotEmpty ? ' • ${fmt.resolution}' : ''}',
                    style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            Text(
              sizeText,
              style: TextStyle(
                fontSize: 11.5,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
