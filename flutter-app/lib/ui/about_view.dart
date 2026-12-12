import 'dart:io';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../l10n/app_strings.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';

class AboutView extends StatelessWidget {
  final AppController controller;

  const AboutView({super.key, required this.controller});

  Future<void> _openUrl(BuildContext context, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!launched && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open $url')),
      );
    }
  }

  String _platformLabel() {
    if (Platform.isWindows) return 'Windows Desktop';
    if (Platform.isAndroid) return 'Android Mobile';
    if (Platform.isMacOS) return 'macOS Desktop';
    if (Platform.isLinux) return 'Linux Desktop';
    return 'Cross-Platform';
  }

  @override
  Widget build(BuildContext context) {
    final updateInfo = controller.appUpdateInfo;
    final hasUpdate = updateInfo?.hasUpdate == true;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 108),
          children: [
            ShaderMask(
              shaderCallback: (bounds) => AppTheme.brandTextGradient.createShader(bounds),
              child: Text(
                AppStrings.t('about_title'),
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.6,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'App version, GitHub updates & developer details',
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 18),

            // Brand & App Version Hero Card
            GlassCard(
              padding: const EdgeInsets.all(22),
              radius: 24,
              borderColor: AppTheme.accentPrimary.withValues(alpha: 0.30),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.accentPrimary.withValues(alpha: 0.45),
                          blurRadius: 22,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(20),
                      child: Image.asset('assets/logo.png', fit: BoxFit.cover),
                    ),
                  ),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 10,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            ShaderMask(
                              shaderCallback: (b) => AppTheme.brandTextGradient.createShader(b),
                              child: const Text(
                                AppMeta.appName,
                                style: TextStyle(
                                  fontSize: 24,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                  letterSpacing: -0.4,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
                              decoration: BoxDecoration(
                                gradient: AppTheme.primaryGradient,
                                borderRadius: BorderRadius.circular(99),
                              ),
                              child: const Text(
                                'v${AppMeta.appVersion}',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Fast on-device 4K Video, YouTube Playlist & 320 kbps MP3 downloader built with Flutter.',
                          style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // In-App Update Checker (GitHub Releases)
            GlassCard(
              padding: const EdgeInsets.all(20),
              radius: 24,
              tintColor: hasUpdate ? AppTheme.emerald.withValues(alpha: 0.11) : null,
              borderColor: hasUpdate ? AppTheme.emerald.withValues(alpha: 0.40) : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        hasUpdate ? Icons.new_releases_rounded : Icons.system_update_rounded,
                        size: 20,
                        color: hasUpdate ? AppTheme.emerald : AppTheme.accentHighlight,
                      ),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Text(
                          'App Updates (GitHub Releases)',
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (updateInfo != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: (hasUpdate ? AppTheme.emerald : AppTheme.accentPrimary)
                                .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            hasUpdate ? 'v${updateInfo.latestVersion} available' : 'Up to date',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: hasUpdate ? AppTheme.emerald : AppTheme.accentHighlight,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    hasUpdate
                        ? 'A newer version (${updateInfo!.releaseName.isNotEmpty ? updateInfo.releaseName : 'v${updateInfo.latestVersion}'}) is ready to download from GitHub.'
                        : 'Current version: v${AppMeta.appVersion}. Check GitHub Releases anytime for new features and fixes.',
                    style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.45),
                  ),
                  if (hasUpdate && updateInfo!.releaseNotes.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.30),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                      ),
                      child: Text(
                        updateInfo.releaseNotes,
                        style: TextStyle(fontSize: 12, color: AppTheme.textPrimary, height: 1.4),
                      ),
                    ),
                  ],
                  if (controller.appUpdateError != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Could not check updates: ${controller.appUpdateError}',
                      style: TextStyle(fontSize: 12, color: AppTheme.rose),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      if (hasUpdate && updateInfo != null)
                        FilledButton.icon(
                          onPressed: () => _openUrl(context, updateInfo.releaseUrl),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.emerald,
                            foregroundColor: Colors.black,
                          ),
                          icon: const Icon(Icons.download_rounded, size: 18),
                          label: Text(
                            'Download v${updateInfo.latestVersion}',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      OutlinedButton.icon(
                        onPressed: controller.checkingAppUpdate
                            ? null
                            : () async {
                                final messenger = ScaffoldMessenger.of(context);
                                final res = await controller.checkForAppUpdate(silent: false);
                                if (res != null && context.mounted) {
                                  messenger.showSnackBar(
                                    SnackBar(
                                      behavior: SnackBarBehavior.floating,
                                      content: Text(
                                        res.hasUpdate
                                            ? 'New version v${res.latestVersion} available!'
                                            : 'You are on the latest version (v${res.currentVersion}).',
                                      ),
                                    ),
                                  );
                                }
                              },
                        icon: controller.checkingAppUpdate
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.refresh_rounded, size: 17),
                        label: Text(
                          controller.checkingAppUpdate ? 'Checking...' : 'Check for Updates',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Developer Profile Card with GitHub Link
            GlassCard(
              padding: const EdgeInsets.all(20),
              radius: 24,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.code_rounded, size: 19, color: AppTheme.accentHighlight),
                      const SizedBox(width: 9),
                      const Text(
                        'Developer',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          gradient: AppTheme.primaryGradient,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.accentPrimary.withValues(alpha: 0.35),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'TA',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppMeta.developerName,
                              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Creator & Developer â€¢ ${AppMeta.githubHandle}',
                              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: AppTheme.primaryGradient,
                          borderRadius: BorderRadius.circular(13),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.accentPrimary.withValues(alpha: 0.32),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ElevatedButton.icon(
                          onPressed: () => _openUrl(context, AppMeta.githubProfileUrl),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          ),
                          icon: const Icon(Icons.person_outline_rounded, size: 18),
                          label: const Text(
                            'Visit GitHub Profile',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5),
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => _openUrl(context, AppMeta.githubRepoUrl),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
                        ),
                        icon: Icon(Icons.open_in_new_rounded, size: 17, color: AppTheme.accentHighlight),
                        label: const Text(
                          'View Project Repository',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Technical Info Card
            GlassCard(
              padding: const EdgeInsets.all(20),
              radius: 24,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.info_outline_rounded, size: 19, color: AppTheme.accentSecondary),
                      const SizedBox(width: 9),
                      const Text(
                        'Application Details',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const _InfoRow(label: 'Application', value: AppMeta.appName),
                  Divider(height: 20, color: Colors.white.withValues(alpha: 0.08)),
                  const _InfoRow(label: 'Version', value: 'v${AppMeta.appVersion}'),
                  Divider(height: 20, color: Colors.white.withValues(alpha: 0.08)),
                  _InfoRow(label: 'Platform', value: _platformLabel()),
                  Divider(height: 20, color: Colors.white.withValues(alpha: 0.08)),
                  const _InfoRow(label: 'Engine Stack', value: 'Flutter â€¢ yt-dlp â€¢ FFmpeg'),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;

  const _InfoRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
          ),
        ),
        Text(
          value,
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
        ),
      ],
    );
  }
}
