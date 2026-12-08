import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';

class SettingsView extends StatelessWidget {
  final AppController controller;

  const SettingsView({super.key, required this.controller});

  Future<void> _pickFolder(BuildContext context) async {
    final selected = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Select Download Folder',
    );
    if (selected != null && selected.trim().isNotEmpty) {
      await controller.setDownloadDir(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = controller.engineStatus;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 36),
          children: [
            const Text(
              'Settings & Engine',
              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Manage local yt-dlp / FFmpeg binaries and download folder',
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 18),

            // Save Location Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Download Location',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B1120),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.border),
                      ),
                      child: SelectableText(
                        controller.effectiveDownloadDir.isEmpty
                            ? 'Default Downloads folder'
                            : controller.effectiveDownloadDir,
                        style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace', color: AppTheme.textSecondary),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: () => _pickFolder(context),
                          icon: const Icon(Icons.folder_rounded, size: 18),
                          label: const Text('Choose Folder'),
                        ),
                        if (controller.customDownloadDir.isNotEmpty)
                          OutlinedButton(
                            onPressed: () => controller.setDownloadDir(''),
                            child: const Text('Reset to Default'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),

            // Engine & Updates Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      status?.platformName ?? 'On-Device Engine',
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 12),
                    _StatusRow(
                      label: 'yt-dlp',
                      ok: status?.hasYtDlp == true,
                      value: status?.ytDlpVersion ?? 'Checking...',
                    ),
                    const Divider(height: 18, color: AppTheme.border),
                    _StatusRow(
                      label: 'FFmpeg (MP3 & HD Merge)',
                      ok: status?.hasFfmpeg == true,
                      value: status?.hasFfmpeg == true ? 'Ready' : 'Not installed',
                    ),
                    const Divider(height: 18, color: AppTheme.border),
                    _StatusRow(
                      label: 'Deno JS Runtime (Desktop)',
                      ok: status?.hasDeno == true,
                      value: status?.hasDeno == true ? 'Ready' : 'Optional / Android bundled',
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          onPressed: controller.updatingYtDlp
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  try {
                                    final msg = await controller.updateYtDlp(nightly: false);
                                    messenger.showSnackBar(SnackBar(content: Text('yt-dlp update: $msg')));
                                  } catch (e) {
                                    messenger.showSnackBar(SnackBar(content: Text('Update failed: $e')));
                                  }
                                },
                          icon: controller.updatingYtDlp
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.system_update_alt_rounded, size: 18),
                          label: Text(controller.updatingYtDlp ? 'Updating yt-dlp...' : 'Update yt-dlp (Stable)'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: controller.updatingYtDlp
                              ? null
                              : () async {
                                  final messenger = ScaffoldMessenger.of(context);
                                  try {
                                    final msg = await controller.updateYtDlp(nightly: true);
                                    messenger.showSnackBar(SnackBar(content: Text('yt-dlp nightly: $msg')));
                                  } catch (e) {
                                    messenger.showSnackBar(SnackBar(content: Text('Nightly update failed: $e')));
                                  }
                                },
                          icon: const Icon(Icons.bolt_rounded, size: 18),
                          label: const Text('Update yt-dlp (Nightly)'),
                        ),
                        OutlinedButton.icon(
                          onPressed: controller.installingTools ? null : controller.installMissingTools,
                          icon: const Icon(Icons.download_for_offline_outlined, size: 18),
                          label: Text(controller.installingTools ? 'Installing...' : 'Auto-Install / Repair Tools'),
                        ),
                      ],
                    ),
                    if (controller.installingTools && controller.installStatusText.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(controller.installStatusText, style: const TextStyle(fontSize: 12, color: AppTheme.amber)),
                      const SizedBox(height: 6),
                      LinearProgressIndicator(value: controller.installProgress),
                    ],
                    if (controller.updateMessage != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        controller.updateMessage!,
                        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  final String label;
  final bool ok;
  final String value;

  const _StatusRow({required this.label, required this.ok, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          ok ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
          size: 18,
          color: ok ? AppTheme.emerald : AppTheme.amber,
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
        Text(value, style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
      ],
    );
  }
}
