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

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 22, 18, 12),
              child: Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Downloads',
                          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                        ),
                        SizedBox(height: 3),
                        Text(
                          'Real-time progress & saved files on your device',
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
                    TextButton(
                      onPressed: controller.clearCompletedHistory,
                      child: const Text('Clear History'),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.download_for_offline_outlined, size: 54, color: AppTheme.border),
                          SizedBox(height: 12),
                          Text(
                            'No downloads yet',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Extract a link and pick a quality to start downloading.',
                            style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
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

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 84,
                    height: 52,
                    child: task.thumbnail != null
                        ? Image.network(
                            task.thumbnail!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => Container(
                              color: AppTheme.surfaceLight,
                              child: const Icon(Icons.movie_outlined, color: AppTheme.textSecondary),
                            ),
                          )
                        : Container(
                            color: AppTheme.surfaceLight,
                            child: const Icon(Icons.movie_outlined, color: AppTheme.textSecondary),
                          ),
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
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        [
                          task.platform,
                          task.formatLabel,
                          if (task.fileSize > 0) formatFileSize(task.fileSize),
                        ].where((s) => s.isNotEmpty).join(' • '),
                        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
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
                          tooltip: 'Open file',
                          onPressed: () => controller.openFile(task.filePath!),
                          icon: const Icon(Icons.play_circle_outline_rounded, color: AppTheme.emerald),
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
            const SizedBox(height: 10),
            if (task.isActive) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: task.status == DownloadStatus.processing
                      ? null
                      : (task.progress / 100.0).clamp(0.0, 1.0),
                  minHeight: 7,
                  backgroundColor: AppTheme.surfaceLight,
                  color: color,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      task.status == DownloadStatus.processing
                          ? task.statusLine
                          : '${task.progress.toStringAsFixed(1)}%${task.speed.isNotEmpty ? ' • ${task.speed}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (task.eta.isNotEmpty)
                    Text('ETA ${task.eta}', style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary)),
                ],
              ),
            ] else ...[
              Row(
                children: [
                  Icon(
                    task.status == DownloadStatus.completed
                        ? Icons.check_circle_rounded
                        : (task.status == DownloadStatus.failed ? Icons.error_rounded : Icons.cancel_rounded),
                    size: 16,
                    color: color,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      task.status == DownloadStatus.failed
                          ? (task.error ?? 'Download failed')
                          : (task.filePath ?? task.statusLine),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: color),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
