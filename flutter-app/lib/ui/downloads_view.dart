import 'dart:io';
import 'dart:ui';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../l10n/app_strings.dart';
import '../models/media_info.dart';
import '../services/error_formatter.dart';
import '../services/format_parser.dart';
import '../services/subtitle_ai_service.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';
import 'error_prompt.dart';
import 'onboarding_tour.dart';
import 'pro_upgrade_dialog.dart';
import 'qr_link_dialog.dart';
import 'vault_pin_dialog.dart';

enum _DownloadFilter { all, downloading, paused, completed, cancelled, failed }

class DownloadsView extends StatefulWidget {
  final AppController controller;
  final TourAnchors? tourAnchors;

  const DownloadsView({super.key, required this.controller, this.tourAnchors});

  @override
  State<DownloadsView> createState() => _DownloadsViewState();
}

class _DownloadsViewState extends State<DownloadsView> {
  _DownloadFilter _filter = _DownloadFilter.all;
  bool _viewingVault = false;
  bool _vaultRevealAll = false;
  final Set<String> _revealedSensitiveIds = {};

  Future<void> _openVault() async {
    final c = widget.controller;
    if (!c.isProActive) {
      await showProUpgradeDialog(
        context,
        controller: c,
        lockedFeatureName: 'Private Vault',
      );
      return;
    }
    if (c.vaultUnlocked) {
      setState(() {
        _viewingVault = true;
        _filter = _DownloadFilter.all;
      });
      return;
    }

    final ok = await showVaultPinDialog(
      context,
      mode: c.hasVaultPin ? VaultPinMode.unlock : VaultPinMode.setup,
      controller: c,
    );
    if (ok && mounted) {
      setState(() {
        _viewingVault = true;
        _filter = _DownloadFilter.all;
      });
    }
  }

  void _lockAndExitVault() {
    widget.controller.lockVault();
    setState(() {
      _viewingVault = false;
      _vaultRevealAll = false;
      _revealedSensitiveIds.clear();
      _filter = _DownloadFilter.all;
    });
  }

  Future<void> _pickAndBeamAnyFile() async {
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: 'Choose a file to beam over Wi-Fi',
    );
    final path = picked?.files.single.path;
    if (path == null || path.trim().isEmpty || !mounted) return;
    await showLanBeamDialog(
      context,
      filePath: path,
      title: p.basename(path),
      controller: widget.controller,
    );
  }

  bool _matchesFilter(DownloadTask task, _DownloadFilter filter) {
    switch (filter) {
      case _DownloadFilter.all:
        return true;
      case _DownloadFilter.downloading:
        return task.isActive;
      case _DownloadFilter.paused:
        return task.status == DownloadStatus.paused;
      case _DownloadFilter.completed:
        return task.status == DownloadStatus.completed;
      case _DownloadFilter.cancelled:
        return task.status == DownloadStatus.cancelled;
      case _DownloadFilter.failed:
        return task.status == DownloadStatus.failed;
    }
  }

  int _countFor(List<DownloadTask> items, _DownloadFilter filter) {
    if (filter == _DownloadFilter.all) return items.length;
    return items.where((t) => _matchesFilter(t, filter)).length;
  }

  String _filterLabel(_DownloadFilter filter) {
    switch (filter) {
      case _DownloadFilter.all:
        return 'All';
      case _DownloadFilter.downloading:
        return 'Downloading';
      case _DownloadFilter.paused:
        return 'Paused';
      case _DownloadFilter.completed:
        return 'Completed';
      case _DownloadFilter.cancelled:
        return 'Cancelled';
      case _DownloadFilter.failed:
        return 'Failed';
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final inVault = _viewingVault && controller.vaultUnlocked;
    final allItems = inVault ? controller.privateDownloads : controller.publicDownloads;
    final filtered = allItems.where((d) => _matchesFilter(d, _filter)).toList();
    final hasFinished = allItems.any((d) =>
        d.status == DownloadStatus.completed ||
        d.status == DownloadStatus.cancelled ||
        d.status == DownloadStatus.failed);
    const vaultAccent = Color(0xFFA855F7);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 14),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (inVault) ...[
                            Container(
                              width: 30,
                              height: 30,
                              margin: const EdgeInsets.only(right: 9),
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [Color(0xFF8B5CF6), Color(0xFFEC4899)],
                                ),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(Icons.shield_rounded, size: 17, color: Colors.white),
                            ),
                          ],
                          ShaderMask(
                            shaderCallback: (bounds) => (inVault
                                    ? const LinearGradient(
                                        colors: [Colors.white, Color(0xFFE9D5FF), Color(0xFFF472B6)],
                                      )
                                    : AppTheme.brandTextGradient)
                                .createShader(bounds),
                            child: Text(
                              inVault ? AppStrings.t('private_vault') : AppStrings.t('downloads_title'),
                              style: const TextStyle(
                                fontSize: 26,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.6,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        inVault
                            ? 'PIN-protected downloads • Hidden from normal Download Center'
                            : AppStrings.t('downloads_subtitle'),
                        style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                  Wrap(
                    key: widget.tourAnchors?.downloadsHeaderActionsKey,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (inVault) ...[
                        OutlinedButton.icon(
                          onPressed: () => setState(() {
                            _vaultRevealAll = !_vaultRevealAll;
                            _revealedSensitiveIds.clear();
                          }),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: _vaultRevealAll ? AppTheme.amber : const Color(0xFF9B8AFB),
                            side: BorderSide(
                              color: (_vaultRevealAll ? AppTheme.amber : const Color(0xFF9B8AFB))
                                  .withValues(alpha: 0.50),
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                          icon: Icon(
                            _vaultRevealAll ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                            size: 16,
                          ),
                          label: Text(
                            _vaultRevealAll ? 'Unhidden • Hide All' : 'Hidden • Show All',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => setState(() {
                            _viewingVault = false;
                            _vaultRevealAll = false;
                            _revealedSensitiveIds.clear();
                            _filter = _DownloadFilter.all;
                          }),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                          icon: const Icon(Icons.arrow_back_rounded, size: 17),
                          label: Text(AppStrings.t('normal_downloads'), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        FilledButton.icon(
                          onPressed: _lockAndExitVault,
                          style: FilledButton.styleFrom(
                            backgroundColor: vaultAccent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                          ),
                          icon: const Icon(Icons.lock_rounded, size: 16),
                          label: Text(AppStrings.t('lock_vault'), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      ] else ...[
                        OutlinedButton.icon(
                          onPressed: _openVault,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.isDark ? const Color(0xFFD8B4FE) : vaultAccent,
                            side: BorderSide(color: vaultAccent.withValues(alpha: 0.45)),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                          icon: Icon(
                            controller.vaultUnlocked
                                ? Icons.lock_open_rounded
                                : Icons.lock_outline_rounded,
                            size: 16,
                            color: vaultAccent,
                          ),
                          label: Text(AppStrings.t('private_vault'), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                        if (!Platform.isAndroid)
                          OutlinedButton.icon(
                            onPressed: () => showLanBeamReceiveDialog(context, controller: controller),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.emerald,
                              side: BorderSide(color: AppTheme.emerald.withValues(alpha: 0.45)),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                            icon: const Icon(Icons.wifi_tethering_rounded, size: 17),
                            label: const Text('Receive', style: TextStyle(fontWeight: FontWeight.w800)),
                          )
                        else
                          OutlinedButton.icon(
                            onPressed: _pickAndBeamAnyFile,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.cyan,
                              side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.45)),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                            icon: const Icon(Icons.wifi_tethering_rounded, size: 17),
                            label: const Text('Send to PC', style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                        if (!Platform.isAndroid && controller.effectiveDownloadDir.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () => controller.openFile(controller.effectiveDownloadDir),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            ),
                            icon: const Icon(Icons.folder_open_rounded, size: 17),
                            label: const Text('Folder', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                      ],
                      if (hasFinished)
                        OutlinedButton.icon(
                          onPressed: () => controller.clearCompletedHistory(privateOnly: inVault),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textSecondary,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                          icon: const Icon(Icons.delete_sweep_rounded, size: 17),
                          label: const Text('Clear Finished', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            // Compact Data Usage Telemetry Strip (GB / MB)
            if (!inVault)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        _DataStatPill(
                          icon: Icons.data_usage_rounded,
                          label: 'This Month',
                          value: formatDataUsage(controller.monthlyDataUsedBytes),
                          color: AppTheme.cyan,
                        ),
                        const SizedBox(width: 8),
                        _DataStatPill(
                          icon: Icons.cloud_download_outlined,
                          label: 'Total Used',
                          value: formatDataUsage(controller.totalDataUsedBytes),
                          color: AppTheme.accentHighlight,
                        ),
                        const SizedBox(width: 8),
                        _DataStatPill(
                          icon: Icons.check_circle_outline_rounded,
                          label: 'Saved',
                          value: '${controller.totalFilesDownloaded} ${controller.totalFilesDownloaded == 1 ? 'file' : 'files'}',
                          color: AppTheme.emerald,
                        ),
                        if (controller.wifiBeamBytes > 0) ...[
                          const SizedBox(width: 8),
                          _DataStatPill(
                            icon: Icons.wifi_tethering_rounded,
                            label: 'Wi-Fi Beam (0 Data)',
                            value: formatDataUsage(controller.wifiBeamBytes),
                            color: AppTheme.amber,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),

            // Modern Segmented Filter Pill Bar
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Container(
                    key: widget.tourAnchors?.downloadsFiltersKey,
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: AppTheme.surface.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: _DownloadFilter.values.map((f) {
                        final selected = _filter == f;
                        final count = _countFor(allItems, f);
                        return Padding(
                          padding: const EdgeInsets.only(right: 3),
                          child: InkWell(
                            onTap: () => setState(() => _filter = f),
                            borderRadius: BorderRadius.circular(13),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                gradient: selected ? AppTheme.primaryGradient : null,
                                borderRadius: BorderRadius.circular(13),
                                boxShadow: selected
                                    ? [
                                        BoxShadow(
                                          color: AppTheme.primary.withValues(alpha: 0.35),
                                          blurRadius: 12,
                                          offset: const Offset(0, 3),
                                        ),
                                      ]
                                    : null,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    _filterLabel(f),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                      color: selected ? Colors.white : AppTheme.textSecondary,
                                    ),
                                  ),
                                  if (count > 0) ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: selected
                                            ? Colors.black.withValues(alpha: 0.25)
                                            : Colors.white.withValues(alpha: 0.08),
                                        borderRadius: BorderRadius.circular(99),
                                      ),
                                      child: Text(
                                        '$count',
                                        style: TextStyle(
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          color: selected ? Colors.white : AppTheme.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),
            ),

            // Task List / Empty State
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: GlassCard(
                          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 34),
                          radius: 26,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: LinearGradient(
                                    colors: [
                                      AppTheme.primary.withValues(alpha: 0.22),
                                      AppTheme.cyan.withValues(alpha: 0.14),
                                    ],
                                  ),
                                  border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
                                ),
                                child: Icon(
                                  _filter == _DownloadFilter.all
                                      ? Icons.download_for_offline_rounded
                                      : Icons.filter_list_off_rounded,
                                  size: 30,
                                  color: AppTheme.cyan,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                _filter == _DownloadFilter.all
                                    ? (inVault ? 'Private Vault is empty' : 'No downloads yet')
                                    : 'No ${_filterLabel(_filter).toLowerCase()} downloads',
                                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                _filter == _DownloadFilter.all
                                    ? (inVault
                                        ? 'Toggle "Save to Private Vault" after extracting a video\nto hide its download here behind your PIN.'
                                        : 'Paste a video or YouTube playlist link on Home\nto start downloading in HD or MP3.')
                                    : 'Switch to another filter tab to view your other downloads.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(18, 2, 18, 108),
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final task = filtered[index];
                        final toggled = _revealedSensitiveIds.contains(task.id);
                        final revealed = (inVault && _vaultRevealAll) ? !toggled : toggled;
                        return _DownloadTaskCard(
                          task: task,
                          controller: controller,
                          isRevealed: revealed,
                          onToggleReveal: () {
                            setState(() {
                              if (toggled) {
                                _revealedSensitiveIds.remove(task.id);
                              } else {
                                _revealedSensitiveIds.add(task.id);
                              }
                            });
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadTaskCard extends StatelessWidget {
  final DownloadTask task;
  final AppController controller;
  final bool isRevealed;
  final VoidCallback? onToggleReveal;

  const _DownloadTaskCard({
    required this.task,
    required this.controller,
    this.isRevealed = false,
    this.onToggleReveal,
  });

  Color _statusColor() {
    switch (task.status) {
      case DownloadStatus.completed:
        return AppTheme.emerald;
      case DownloadStatus.paused:
        return AppTheme.amber;
      case DownloadStatus.failed:
        return AppTheme.rose;
      case DownloadStatus.cancelled:
        return AppTheme.textSecondary;
      case DownloadStatus.processing:
        return AppTheme.secondary;
      case DownloadStatus.queued:
        return task.isScheduled ? AppTheme.amber : AppTheme.cyan;
      case DownloadStatus.downloading:
        return AppTheme.primary;
    }
  }

  IconData _statusIcon() {
    switch (task.status) {
      case DownloadStatus.completed:
        return Icons.check_rounded;
      case DownloadStatus.paused:
        return Icons.pause_rounded;
      case DownloadStatus.failed:
        return Icons.error_outline_rounded;
      case DownloadStatus.cancelled:
        return Icons.block_rounded;
      case DownloadStatus.processing:
        return Icons.auto_fix_high_rounded;
      case DownloadStatus.queued:
        return Icons.schedule_rounded;
      case DownloadStatus.downloading:
        return Icons.downloading_rounded;
    }
  }

  String _statusLabel() {
    switch (task.status) {
      case DownloadStatus.completed:
        return 'Completed';
      case DownloadStatus.paused:
        return 'Paused';
      case DownloadStatus.failed:
        return 'Failed';
      case DownloadStatus.cancelled:
        return 'Cancelled';
      case DownloadStatus.processing:
        return 'Merging';
      case DownloadStatus.queued:
        return task.isScheduled ? 'Scheduled' : 'Queued';
      case DownloadStatus.downloading:
        return 'Downloading';
    }
  }

  String _telemetrySummary() {
    final parts = <String>[];
    if (task.status == DownloadStatus.completed) {
      if (task.fileSize > 0) parts.add(formatFileSize(task.fileSize));
      parts.add('Completed');
      return parts.join(' • ');
    }
    if (task.status == DownloadStatus.paused) {
      if (task.downloadedText.isNotEmpty && task.totalSizeText.isNotEmpty) {
        parts.add('${task.downloadedText} / ${task.totalSizeText}');
      } else if (task.totalSizeText.isNotEmpty) {
        parts.add(task.totalSizeText);
      }
      parts.add('Paused — tap Resume to continue');
      return parts.join(' • ');
    }
    if (task.status == DownloadStatus.cancelled) {
      return 'Download cancelled';
    }
    if (task.status == DownloadStatus.failed) {
      if (task.error?.isNotEmpty == true) {
        final friendly = AppErrorFormatter.format(task.error!, contextHint: 'Download');
        return '${friendly.title} — ${friendly.userMessage}';
      }
      return 'Download failed';
    }
    if (task.status == DownloadStatus.queued) {
      if (task.isScheduled && task.scheduledAt != null) {
        final dt = task.scheduledAt!;
        final now = DateTime.now();
        final isToday = dt.year == now.year && dt.month == now.month && dt.day == now.day;
        final hour12 = dt.hour == 0 ? 12 : (dt.hour > 12 ? dt.hour - 12 : dt.hour);
        final minStr = dt.minute.toString().padLeft(2, '0');
        final ampm = dt.hour >= 12 ? 'PM' : 'AM';
        final diff = dt.difference(now);
        final rem = diff.inHours > 0
            ? '${diff.inHours}h ${diff.inMinutes % 60}m'
            : '${diff.inMinutes.clamp(1, 59)}m';
        return 'Scheduled for ${isToday ? 'Today' : 'Tomorrow'} $hour12:$minStr $ampm • starts in $rem';
      }
      return 'Waiting in download queue...';
    }
    if (task.status == DownloadStatus.processing) {
      return task.statusLine.isNotEmpty ? task.statusLine : 'Finalizing media file...';
    }

    // Active downloading telemetry
    if (task.downloadedText.isNotEmpty && task.totalSizeText.isNotEmpty) {
      parts.add('${task.downloadedText} / ${task.totalSizeText}');
    } else if (task.totalSizeText.isNotEmpty) {
      parts.add(task.totalSizeText);
    }
    if (task.speed.isNotEmpty) parts.add(task.speed);
    if (task.eta.isNotEmpty) parts.add('${task.eta} remaining');
    return parts.isNotEmpty ? parts.join(' • ') : task.statusLine;
  }

  @override
  Widget build(BuildContext context) {
    final color = _statusColor();
    final isDesktop = !Platform.isAndroid && !Platform.isIOS;
    final isWide = MediaQuery.of(context).size.width >= 640;
    final isProcessing = task.status == DownloadStatus.processing;
    final progressValue = task.status == DownloadStatus.completed
        ? 1.0
        : (task.progress / 100.0).clamp(0.0, 1.0);
    final pctLabel = task.status == DownloadStatus.completed
        ? '100%'
        : '${task.progress.round()}%';

    final sizeDisplay = task.fileSize > 0
        ? formatFileSize(task.fileSize)
        : (task.totalSizeText.isNotEmpty ? task.totalSizeText : '');
    final hostLabel = Uri.tryParse(task.url)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? task.platform;

    final metaTags = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        if (sizeDisplay.isNotEmpty) _MetaTag(title: 'Size', value: sizeDisplay),
        if (task.durationString.isNotEmpty) _MetaTag(title: 'Duration', value: task.durationString),
        if (task.resolution.isNotEmpty) _MetaTag(title: 'Quality', value: task.resolution),
        _MetaTag(
          title: 'Format',
          value: task.ext.toUpperCase(),
          valueColor: task.isMp3 ? AppTheme.secondary : AppTheme.cyan,
        ),
        if (task.hasTrim)
          _MetaTag(
            title: 'Trim',
            value: '${formatDuration(task.trimStartSec!)}-${formatDuration(task.trimEndSec!)}',
            valueColor: AppTheme.secondary,
          ),
        if (task.status == DownloadStatus.completed &&
            task.subtitlePath != null &&
            task.subtitlePath!.isNotEmpty)
          InkWell(
            onTap: () => controller.openFile(task.subtitlePath!),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
              decoration: BoxDecoration(
                color: AppTheme.cyan.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.42)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.subtitles_rounded, size: 12.5, color: AppTheme.cyan),
                  const SizedBox(width: 4),
                  Text(
                    'CC .SRT',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.cyan,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (task.status == DownloadStatus.completed && task.isVerified)
          InkWell(
            onTap: () => _showSha256Dialog(context, task, controller),
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
              decoration: BoxDecoration(
                color: AppTheme.emerald.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.42)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.verified_rounded, size: 12.5, color: AppTheme.emerald),
                  const SizedBox(width: 4),
                  Text(
                    'Verified',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.emerald,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );

    final isSensitive = AppController.isSensitiveTask(task);
    final shieldActive = isSensitive && !isRevealed;
    final displayTitle = shieldActive ? AppController.maskSensitiveTitle(task.title) : task.title;
    final displayHost = shieldActive ? 'Protected Source • •••••••' : hostLabel;

    final thumbMedia = task.thumbnail != null
        ? Image.network(
            task.thumbnail!,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => Container(
              color: AppTheme.surfaceLight,
              child: Icon(Icons.movie_outlined, color: AppTheme.textSecondary),
            ),
          )
        : Container(
            color: AppTheme.surfaceLight,
            child: Icon(
              task.isMp3 ? Icons.music_note_rounded : Icons.movie_outlined,
              color: AppTheme.textSecondary,
            ),
          );

    final thumbBox = ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: isWide ? 148 : 122,
        height: isWide ? 84 : 72,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (shieldActive)
              ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: thumbMedia,
              )
            else
              thumbMedia,
            if (shieldActive)
              Container(
                color: Colors.black.withValues(alpha: 0.45),
                alignment: Alignment.center,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: const Color(0xFF9B8AFB).withValues(alpha: 0.50)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.visibility_off_rounded, size: 12, color: Color(0xFF9B8AFB)),
                      SizedBox(width: 4),
                      Text(
                        'Hidden',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.55),
                    ],
                    stops: const [0.55, 1.0],
                  ),
                ),
              ),
            ),
            if (task.durationString.isNotEmpty)
              Positioned(
                right: 6,
                bottom: 5,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.play_arrow_rounded, size: 11, color: Colors.white),
                      const SizedBox(width: 2),
                      Text(
                        task.durationString,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );

    final hostRow = Row(
      children: [
        Icon(
          shieldActive ? Icons.shield_rounded : Icons.language_rounded,
          size: 13,
          color: shieldActive ? const Color(0xFF9B8AFB) : AppTheme.textSecondary,
        ),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            displayHost,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: shieldActive ? const Color(0xFF9B8AFB) : AppTheme.textSecondary,
              fontWeight: shieldActive ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
        if (isSensitive && onToggleReveal != null) ...[
          const SizedBox(width: 4),
          InkWell(
            onTap: onToggleReveal,
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(
                shieldActive ? Icons.visibility_rounded : Icons.visibility_off_rounded,
                size: 14,
                color: AppTheme.amber,
              ),
            ),
          ),
        ],
        if (!shieldActive) ...[
          const SizedBox(width: 4),
          InkWell(
            onTap: () {
              Clipboard.setData(ClipboardData(text: task.url));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Media link copied'),
                  behavior: SnackBarBehavior.floating,
                  duration: Duration(seconds: 2),
                ),
              );
            },
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(Icons.copy_rounded, size: 13, color: AppTheme.textSecondary),
            ),
          ),
        ],
      ],
    );

    return GlassCard(
      padding: EdgeInsets.all(isWide ? 15 : 14),
      radius: 22,
      borderColor: task.isActive || task.isPaused
          ? color.withValues(alpha: 0.34)
          : AppTheme.subtleBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isWide)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                thumbBox,
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Text(
                              displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 14.5,
                                height: 1.25,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _StatusBadge(
                            icon: _statusIcon(),
                            label: _statusLabel(),
                            color: color,
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      hostRow,
                      const SizedBox(height: 8),
                      metaTags,
                    ],
                  ),
                ),
              ],
            )
          else ...[
            // Mobile-first clean aligned header: crisp 16:9 thumbnail + full-width title/host/status
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                thumbBox,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        displayTitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.8,
                          height: 1.25,
                        ),
                      ),
                      const SizedBox(height: 4),
                      hostRow,
                      const SizedBox(height: 6),
                      _StatusBadge(
                        icon: _statusIcon(),
                        label: _statusLabel(),
                        color: color,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 11),
            // Full-width metadata details strip (zero squeezing, all details cleanly aligned)
            metaTags,
          ],
          const SizedBox(height: 12),

          // Progress Bar + Percentage
          Row(
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(99),
                  child: isProcessing
                      ? LinearProgressIndicator(
                          minHeight: 6.5,
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          color: AppTheme.secondary,
                        )
                      : Container(
                          height: 6.5,
                          color: Colors.white.withValues(alpha: 0.08),
                          alignment: Alignment.centerLeft,
                          child: FractionallySizedBox(
                            widthFactor: progressValue,
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: task.status == DownloadStatus.downloading
                                    ? LinearGradient(colors: [AppTheme.primary, AppTheme.cyan])
                                    : task.status == DownloadStatus.completed
                                        ? LinearGradient(colors: [AppTheme.cyan, AppTheme.emerald])
                                        : null,
                                color: (task.status == DownloadStatus.downloading ||
                                        task.status == DownloadStatus.completed)
                                    ? null
                                    : color,
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 40,
                child: Text(
                  pctLabel,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: task.status == DownloadStatus.completed
                        ? AppTheme.emerald
                        : AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Bottom Telemetry Text + Action Buttons
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isWide ? 470 : double.infinity),
                child: Text(
                  _telemetrySummary(),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: task.status == DownloadStatus.failed
                        ? AppTheme.rose
                        : AppTheme.textSecondary,
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Scheduled -> Start Now + Cancel
                  if (task.isScheduled) ...[
                    _ActionChipButton(
                      icon: Icons.play_arrow_rounded,
                      label: 'Start Now',
                      accent: AppTheme.emerald,
                      filled: true,
                      onTap: () => controller.startScheduledDownloadNow(task.id),
                    ),
                    const SizedBox(width: 7),
                  ],

                  // Active -> Pause + Cancel
                  if (task.canPause) ...[
                    _ActionChipButton(
                      icon: Icons.pause_rounded,
                      label: 'Pause',
                      accent: AppTheme.amber,
                      onTap: () => controller.pauseDownload(task.id),
                    ),
                    const SizedBox(width: 7),
                  ],
                  if (task.isActive)
                    _ActionChipButton(
                      icon: Icons.close_rounded,
                      label: 'Cancel',
                      accent: AppTheme.rose,
                      onTap: () => controller.cancelDownload(task.id),
                    ),

                  // Paused -> Resume + Cancel
                  if (task.canResume) ...[
                    _ActionChipButton(
                      icon: Icons.play_arrow_rounded,
                      label: 'Resume',
                      accent: AppTheme.cyan,
                      filled: true,
                      onTap: () => controller.resumeDownload(task.id),
                    ),
                    const SizedBox(width: 7),
                    _ActionChipButton(
                      icon: Icons.close_rounded,
                      label: 'Cancel',
                      accent: AppTheme.rose,
                      onTap: () => controller.cancelDownload(task.id),
                    ),
                  ],

                  // Completed -> Play (desktop) + Beam (2-way!) + Folder (desktop) + Vault move + Remove
                  if (task.status == DownloadStatus.completed) ...[
                    if (isDesktop && task.filePath != null && task.filePath!.isNotEmpty) ...[
                      _ActionChipButton(
                        icon: Icons.play_arrow_rounded,
                        label: 'Play',
                        accent: AppTheme.emerald,
                        onTap: () => controller.openFile(task.filePath!),
                      ),
                      const SizedBox(width: 7),
                    ],
                    if (task.filePath != null && task.filePath!.isNotEmpty) ...[
                      _ActionChipButton(
                        icon: Icons.subtitles_rounded,
                        label: (task.subtitlePath != null && task.subtitlePath!.isNotEmpty)
                            ? 'AI Subs ✓'
                            : 'AI Subs',
                        accent: AppTheme.amber,
                        onTap: () async {
                          if (!controller.isProActive) {
                            await showProUpgradeDialog(
                              context,
                              controller: controller,
                              lockedFeatureName: 'AI Subtitles & Translation',
                            );
                            return;
                          }
                          if (context.mounted) {
                            await _showAiSubtitleDialog(context, task, controller);
                          }
                        },
                      ),
                      const SizedBox(width: 7),
                    ],
                    if (task.filePath != null && task.filePath!.isNotEmpty) ...[
                      _ActionChipButton(
                        icon: Icons.wifi_tethering_rounded,
                        label: 'Beam',
                        accent: AppTheme.cyan,
                        onTap: () => showLanBeamDialog(
                          context,
                          filePath: task.filePath!,
                          title: task.title,
                          controller: controller,
                        ),
                      ),
                      const SizedBox(width: 7),
                    ],
                    if (isDesktop && task.filePath != null && task.filePath!.isNotEmpty) ...[
                      _ActionChipButton(
                        icon: Icons.folder_open_rounded,
                        label: 'Folder',
                        accent: AppTheme.textPrimary,
                        onTap: () => controller.openFile(task.filePath!, revealInFolder: true),
                      ),
                      const SizedBox(width: 7),
                    ],
                    _ActionChipButton(
                      icon: task.isPrivate ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
                      label: task.isPrivate ? 'Unhide' : 'Vault',
                      accent: const Color(0xFFA855F7),
                      onTap: () async {
                        if (!task.isPrivate && !controller.hasVaultPin) {
                          final ok = await showVaultPinDialog(
                            context,
                            mode: VaultPinMode.setup,
                            controller: controller,
                          );
                          if (!ok) return;
                        }
                        await controller.toggleTaskPrivacy(task.id);
                      },
                    ),
                    const SizedBox(width: 7),
                    _ActionChipButton(
                      icon: Icons.delete_outline_rounded,
                      label: 'Remove',
                      accent: AppTheme.textSecondary,
                      onTap: () => controller.removeDownloadRecord(task.id),
                    ),
                  ],

                  // Cancelled / Failed -> Details + Retry + Remove
                  if (task.canRetry) ...[
                    if (task.status == DownloadStatus.failed && task.error?.isNotEmpty == true) ...[
                      _ActionChipButton(
                        icon: Icons.info_outline_rounded,
                        label: 'Details',
                        accent: AppTheme.rose,
                        onTap: () => showDualErrorDialog(
                          context,
                          task.error!,
                          contextHint: 'Download',
                        ),
                      ),
                      const SizedBox(width: 7),
                    ],
                    _ActionChipButton(
                      icon: Icons.refresh_rounded,
                      label: 'Retry',
                      accent: AppTheme.primary,
                      onTap: () => controller.retryDownload(task.id),
                    ),
                    const SizedBox(width: 7),
                    _ActionChipButton(
                      icon: Icons.delete_outline_rounded,
                      label: 'Remove',
                      accent: AppTheme.textSecondary,
                      onTap: () => controller.removeDownloadRecord(task.id),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Future<void> _showAiSubtitleDialog(
  BuildContext context,
  DownloadTask task,
  AppController controller,
) async {
  String selectedLang = controller.defaultAiSubtitleLang;
  bool generating = false;
  String statusText = '';
  String? errorMsg;
  String? savedSrtPath = task.subtitlePath;

  await showDialog<void>(
    context: context,
    barrierDismissible: !generating,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final configured = controller.hasAiSubtitlesConfigured;
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: GlassCard(
              padding: const EdgeInsets.all(20),
              radius: 24,
              borderColor: AppTheme.amber.withValues(alpha: 0.45),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppTheme.amber.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: AppTheme.amber.withValues(alpha: 0.45)),
                        ),
                        child: Icon(Icons.subtitles_rounded, size: 20, color: AppTheme.amber),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'AI Subtitle Generator',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                            Text(
                              controller.usingBuiltInAiSubtitles
                                  ? 'Built-In Free VeloGrab AI (No setup needed)'
                                  : 'Custom Groq Whisper / Cloudflare AI',
                              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      if (!generating)
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                    decoration: BoxDecoration(
                      color: AppTheme.cyan.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.record_voice_over_rounded, size: 14, color: AppTheme.cyan),
                        const SizedBox(width: 6),
                        Text(
                          'Video Audio Language: ${SubtitleAiService.friendlyLanguageName(task.sourceLanguage)}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.cyan,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (!configured)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.amber.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.amber.withValues(alpha: 0.35)),
                      ),
                      child: Text(
                        'To generate AI subtitles for videos without captions, open Settings → AI Subtitle Generator and paste either a free Groq API Key (console.groq.com) or your free Cloudflare Worker URL.',
                        style: TextStyle(fontSize: 12, height: 1.4, color: AppTheme.textPrimary),
                      ),
                    )
                  else ...[
                    Text(
                      'Subtitle Output Language (Auto-Translates any audio!)',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: SubtitleAiService.supportedLanguages.take(6).map((opt) {
                        final active = selectedLang == opt.$1;
                        return ChoiceChip(
                          label: Text(
                            opt.$2,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                              color: active ? Colors.black : AppTheme.textPrimary,
                            ),
                          ),
                          selected: active,
                          selectedColor: AppTheme.amber,
                          onSelected: generating ? null : (_) => setState(() => selectedLang = opt.$1),
                        );
                      }).toList(),
                    ),
                  ],
                  if (generating) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.amber),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            statusText.isEmpty ? 'Transcribing audio...' : statusText,
                            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.amber),
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (errorMsg != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      errorMsg!,
                      style: TextStyle(fontSize: 12, color: AppTheme.rose),
                    ),
                  ],
                  if (savedSrtPath != null && savedSrtPath!.isNotEmpty && !generating) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.emerald.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.35)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.check_circle_rounded, size: 17, color: AppTheme.emerald),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Saved: ${p.basename(savedSrtPath!)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.emerald),
                            ),
                          ),
                          TextButton(
                            onPressed: () => controller.openFile(savedSrtPath!),
                            child: const Text('Open'),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (!generating)
                        TextButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('Close'),
                        ),
                      const SizedBox(width: 8),
                      if (configured)
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.amber,
                            foregroundColor: Colors.black,
                          ),
                          onPressed: generating
                              ? null
                              : () async {
                                  setState(() {
                                    generating = true;
                                    errorMsg = null;
                                    statusText = 'Preparing media...';
                                  });
                                  try {
                                    final out = await controller.generateAiSubtitlesForTask(
                                      task,
                                      language: selectedLang,
                                      onStatus: (s) {
                                        if (ctx.mounted) setState(() => statusText = s);
                                      },
                                    );
                                    if (ctx.mounted) {
                                      setState(() {
                                        generating = false;
                                        savedSrtPath = out;
                                      });
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      setState(() {
                                        generating = false;
                                        errorMsg = e.toString().replaceFirst('Exception: ', '');
                                      });
                                    }
                                  }
                                },
                          icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                          label: Text(
                            generating ? 'Generating...' : 'Generate .SRT',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

Future<void> _showSha256Dialog(
  BuildContext context,
  DownloadTask task,
  AppController controller,
) async {
  bool checking = false;
  String? liveCheckMsg;
  bool? liveCheckOk;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final hash = task.sha256 ?? '';
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: GlassCard(
              padding: const EdgeInsets.all(20),
              radius: 24,
              borderColor: AppTheme.emerald.withValues(alpha: 0.45),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppTheme.emerald.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.45)),
                        ),
                        child: Icon(Icons.verified_rounded, size: 20, color: AppTheme.emerald),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'SHA-256 Verified',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                            Text(
                              'Cryptographic file integrity digest',
                              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    task.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF070C1A),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                    ),
                    child: SelectableText(
                      hash,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontFamily: 'monospace',
                        color: AppTheme.emerald,
                        height: 1.4,
                      ),
                    ),
                  ),
                  if (liveCheckMsg != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Icon(
                          liveCheckOk == true ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
                          size: 16,
                          color: liveCheckOk == true ? AppTheme.emerald : AppTheme.rose,
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            liveCheckMsg!,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: liveCheckOk == true ? AppTheme.emerald : AppTheme.rose,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 15),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: hash));
                            ScaffoldMessenger.of(ctx).showSnackBar(
                              const SnackBar(
                                content: Text('SHA-256 hash copied'),
                                behavior: SnackBarBehavior.floating,
                                duration: Duration(seconds: 2),
                              ),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('Copy Hash'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: checking
                              ? null
                              : () async {
                                  setState(() {
                                    checking = true;
                                    liveCheckMsg = null;
                                  });
                                  final ok = await controller.reverifyTaskSha256(task.id);
                                  if (!ctx.mounted) return;
                                  setState(() {
                                    checking = false;
                                    liveCheckOk = ok == true;
                                    if (ok == true) {
                                      liveCheckMsg = 'File intact — disk hash matches SHA-256 ✓';
                                    } else if (ok == false) {
                                      liveCheckMsg = 'Hash mismatch — file was modified on disk!';
                                    } else {
                                      liveCheckMsg = 'File no longer found at saved location.';
                                    }
                                  });
                                },
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.emerald,
                            foregroundColor: const Color(0xFF050814),
                          ),
                          icon: checking
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                                )
                              : const Icon(Icons.verified_user_rounded, size: 16),
                          label: Text(
                            checking ? 'Checking...' : 'Re-Verify',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _DataStatPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  const _DataStatPill({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: BoxDecoration(
        color: AppTheme.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 7),
          Text(
            '$label: ',
            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
          ),
          Text(
            value,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _StatusBadge({required this.icon, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.34)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: color),
          ),
        ],
      ),
    );
  }
}

class _MetaTag extends StatelessWidget {
  final String title;
  final String value;
  final Color? valueColor;

  const _MetaTag({required this.title, required this.value, this.valueColor});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$title ',
            style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: valueColor ?? AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color accent;
  final bool filled;
  final VoidCallback onTap;

  const _ActionChipButton({
    required this.icon,
    required this.label,
    required this.accent,
    this.filled = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
        decoration: BoxDecoration(
          color: filled ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: filled ? accent.withValues(alpha: 0.6) : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14.5, color: accent),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: filled ? Colors.white : AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
