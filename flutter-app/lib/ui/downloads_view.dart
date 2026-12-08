import 'dart:io';
import 'package:flutter/material.dart';
import '../models/media_info.dart';
import '../services/format_parser.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';

class DownloadsView extends StatelessWidget {
  final AppController controller;

  const DownloadsView({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final items = controller.downloads;
    final hasCompleted = items.any((d) => !d.isActive);
    final activeCount = items.where((d) => d.isActive).length;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            ShaderMask(
                              shaderCallback: (bounds) => AppTheme.brandTextGradient.createShader(bounds),
                              child: const Text(
                                'Downloads',
                                style: TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: -0.6,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            if (activeCount > 0) ...[
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                decoration: BoxDecoration(
                                  gradient: AppTheme.primaryGradient,
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  '$activeCount active',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        const Text(
                          'Live speed, remaining time, progress & saved files',
                          style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (!Platform.isAndroid && controller.effectiveDownloadDir.isNotEmpty)
                    OutlinedButton.icon(
                      onPressed: () => controller.openFile(controller.effectiveDownloadDir),
                      icon: const Icon(Icons.folder_open_rounded, size: 17),
                      label: const Text('Open Folder'),
                    ),
                  if (hasCompleted) ...[
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: controller.clearCompletedHistory,
                      icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                      label: const Text('Clear'),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: items.isEmpty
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
                                child: const Icon(
                                  Icons.download_for_offline_rounded,
                                  size: 32,
                                  color: AppTheme.cyan,
                                ),
                              ),
                              const SizedBox(height: 14),
                              const Text(
                                'No downloads yet',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Extract a link or share from YouTube / Facebook\nand pick a quality to start downloading.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 108),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final task = items[index];
                        return _DownloadTaskCard(task: task, controller: controller);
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

  const _DownloadTaskCard({required this.task, required this.controller});

  Color _statusColor() {
    switch (task.status) {
      case DownloadStatus.completed:
        return AppTheme.emerald;
      case DownloadStatus.failed:
        return AppTheme.rose;
      case DownloadStatus.cancelled:
        return AppTheme.textSecondary;
      case DownloadStatus.processing:
        return AppTheme.secondary;
      case DownloadStatus.downloading:
      case DownloadStatus.queued:
        return AppTheme.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _statusColor();
    final isDesktop = !Platform.isAndroid && !Platform.isIOS;
    final isProcessing = task.status == DownloadStatus.processing;

    return GlassCard(
      padding: const EdgeInsets.all(15),
      radius: 22,
      borderColor: task.isActive
          ? color.withValues(alpha: 0.38)
          : Colors.white.withValues(alpha: 0.08),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 92,
                  height: 56,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (task.thumbnail != null)
                        Image.network(
                          task.thumbnail!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Container(
                            color: AppTheme.surfaceLight,
                            child: const Icon(Icons.movie_outlined, color: AppTheme.textSecondary),
                          ),
                        )
                      else
                        Container(
                          color: AppTheme.surfaceLight,
                          child: const Icon(Icons.movie_outlined, color: AppTheme.textSecondary),
                        ),
                      if (task.isActive)
                        Container(
                          color: Colors.black.withValues(alpha: 0.52),
                          alignment: Alignment.center,
                          child: Text(
                            '${task.progress.round()}%',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (task.platform.isNotEmpty)
                          _MetaPill(label: task.platform, color: AppTheme.cyan),
                        if (task.formatLabel.isNotEmpty)
                          _MetaPill(label: task.formatLabel, color: AppTheme.primary),
                        if (task.fileSize > 0)
                          _MetaPill(label: formatFileSize(task.fileSize), color: AppTheme.textSecondary),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (task.isActive)
                IconButton(
                  tooltip: 'Cancel download',
                  onPressed: () => controller.cancelDownload(task.id),
                  icon: const Icon(Icons.close_rounded, color: AppTheme.rose),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isDesktop && task.status == DownloadStatus.completed && task.filePath != null) ...[
                      IconButton(
                        tooltip: 'Play / Open file',
                        onPressed: () => controller.openFile(task.filePath!),
                        icon: const Icon(Icons.play_circle_filled_rounded, color: AppTheme.emerald),
                      ),
                      IconButton(
                        tooltip: 'Show in folder',
                        onPressed: () => controller.openFile(task.filePath!, revealInFolder: true),
                        icon: const Icon(Icons.folder_open_rounded, color: AppTheme.textSecondary),
                      ),
                    ],
                    IconButton(
                      tooltip: 'Remove from list',
                      onPressed: () => controller.removeDownloadRecord(task.id),
                      icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (task.isActive) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: isProcessing ? null : (task.progress / 100.0).clamp(0.0, 1.0),
                minHeight: 7,
                backgroundColor: Colors.white.withValues(alpha: 0.08),
                color: color,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _TelemetryBadge(
                  icon: isProcessing ? Icons.auto_fix_high_rounded : Icons.downloading_rounded,
                  label: isProcessing ? task.statusLine : '${task.progress.toStringAsFixed(1)}%',
                  color: color,
                ),
                if (task.speed.isNotEmpty)
                  _TelemetryBadge(
                    icon: Icons.speed_rounded,
                    label: task.speed,
                    color: AppTheme.cyan,
                  ),
                if (task.eta.isNotEmpty)
                  _TelemetryBadge(
                    icon: Icons.timer_outlined,
                    label: '${task.eta} remaining',
                    color: AppTheme.amber,
                  ),
                if (task.totalSizeText.isNotEmpty)
                  _TelemetryBadge(
                    icon: Icons.storage_rounded,
                    label: task.downloadedText.isNotEmpty
                        ? '${task.downloadedText} / ${task.totalSizeText}'
                        : task.totalSizeText,
                    color: AppTheme.textSecondary,
                  ),
              ],
            ),
          ] else ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: color.withValues(alpha: 0.22)),
              ),
              child: Row(
                children: [
                  Icon(
                    task.status == DownloadStatus.completed
                        ? Icons.check_circle_rounded
                        : (task.status == DownloadStatus.failed ? Icons.error_rounded : Icons.cancel_rounded),
                    size: 16,
                    color: color,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      task.status == DownloadStatus.failed
                          ? (task.error ?? 'Download failed')
                          : (task.filePath ?? task.statusLine),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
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
}

class _MetaPill extends StatelessWidget {
  final String label;
  final Color color;

  const _MetaPill({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: color.withValues(alpha: 0.24)),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}

class _TelemetryBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _TelemetryBadge({required this.icon, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}
