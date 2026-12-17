import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_strings.dart';
import '../services/desktop_bridge.dart';
import '../services/format_parser.dart';
import '../services/license_service.dart';
import '../services/subtitle_ai_service.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';
import 'onboarding_tour.dart';
import 'pro_upgrade_dialog.dart';
import 'vault_pin_dialog.dart';
import 'velo_toast.dart';

class SettingsView extends StatelessWidget {
  final AppController controller;
  final TourAnchors? tourAnchors;
  final VoidCallback? onReplayFullGuide;
  final VoidCallback? onReplayPageGuide;

  const SettingsView({
    super.key,
    required this.controller,
    this.tourAnchors,
    this.onReplayFullGuide,
    this.onReplayPageGuide,
  });

  static const _speedOptions = <(String, String)>[
    ('', 'Unlimited'),
    ('1M', '1 MB/s'),
    ('2M', '2 MB/s'),
    ('5M', '5 MB/s'),
    ('10M', '10 MB/s'),
    ('20M', '20 MB/s'),
  ];

  static const _browserCookieOptions = <(String, String)>[
    ('', 'Off'),
    ('firefox', 'Firefox'),
    ('edge', 'Edge'),
    ('chrome', 'Chrome'),
    ('brave', 'Brave'),
  ];

  Future<void> _pickCookiesFile(BuildContext context) async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: 'Select Netscape cookies.txt File',
      type: FileType.custom,
      allowedExtensions: const ['txt'],
    );
    final path = result?.files.single.path;
    if (path != null && path.trim().isNotEmpty) {
      await controller.setCustomCookiesFile(path);
    }
  }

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
        constraints: const BoxConstraints(maxWidth: 940),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 108),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ShaderMask(
                        shaderCallback: (bounds) => AppTheme.brandTextGradient.createShader(bounds),
                        child: Text(
                          AppStrings.t('settings_title'),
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
                        AppStrings.t('settings_subtitle'),
                        style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                  if (onReplayPageGuide != null || onReplayFullGuide != null)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (onReplayPageGuide != null)
                          OutlinedButton.icon(
                            onPressed: onReplayPageGuide,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.cyan,
                              side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.45)),
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            ),
                            icon: const Icon(Icons.help_outline_rounded, size: 16),
                            label: const Text('Settings Guide', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                          ),
                        if (onReplayFullGuide != null)
                          FilledButton.tonalIcon(
                            onPressed: onReplayFullGuide,
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            ),
                            icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                            label: const Text('Full Guide', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                          ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 18),

            // VeloGrab Pro Plan & License Activation Card
            GlassCard(
              padding: const EdgeInsets.all(18),
              radius: 22,
              borderColor: (controller.hasPaidPro
                      ? AppTheme.emerald
                      : (controller.isTrialActive ? AppTheme.cyan : AppTheme.amber))
                  .withValues(alpha: 0.42),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: controller.hasPaidPro
                          ? LinearGradient(colors: [AppTheme.emerald, AppTheme.cyan])
                          : const LinearGradient(colors: [Color(0xFFF59E0B), Color(0xFFEA580C)]),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Icon(
                      controller.hasPaidPro ? Icons.verified_rounded : Icons.workspace_premium_rounded,
                      color: Colors.white,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          controller.hasPaidPro
                              ? (controller.activeLicense?.planLabel ?? 'VeloGrab Pro Active')
                              : (controller.isTrialActive
                                  ? '24-Hour Pro Trial (${controller.trialRemainingText})'
                                  : 'Free Plan • Upgrade to VeloGrab Pro'),
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          controller.hasPaidPro
                              ? 'All Pro features unlocked • Device: ${controller.deviceCode}'
                              : 'Device Code: ${controller.deviceCode} • Unlock 1080p–8K, Unlimited Share, AI Subs & Trim',
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: controller.hasPaidPro ? AppTheme.emerald : AppTheme.amber,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                    ),
                    onPressed: () => showProUpgradeDialog(context, controller: controller),
                    icon: Icon(
                      controller.hasPaidPro ? Icons.check_circle_rounded : Icons.vpn_key_rounded,
                      size: 16,
                    ),
                    label: Text(
                      controller.hasPaidPro ? 'Manage' : 'Activate Pro',
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Appearance (Dark / Light / System) + Language (EN / SI / TA) Card
            GlassCard(
              key: tourAnchors?.settingsAppearanceKey,
              padding: const EdgeInsets.all(18),
              radius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        AppTheme.isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                        size: 19,
                        color: AppTheme.amber,
                      ),
                      const SizedBox(width: 9),
                      Text(
                        AppStrings.t('appearance_title'),
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<ThemeMode>(
                    segments: [
                      ButtonSegment(
                        value: ThemeMode.dark,
                        icon: const Icon(Icons.dark_mode_rounded, size: 16),
                        label: Text(AppStrings.t('theme_dark')),
                      ),
                      ButtonSegment(
                        value: ThemeMode.light,
                        icon: const Icon(Icons.light_mode_rounded, size: 16),
                        label: Text(AppStrings.t('theme_light')),
                      ),
                      ButtonSegment(
                        value: ThemeMode.system,
                        icon: const Icon(Icons.brightness_auto_rounded, size: 16),
                        label: Text(AppStrings.t('theme_system')),
                      ),
                    ],
                    selected: {controller.themeMode},
                    onSelectionChanged: (sel) => controller.setThemeMode(sel.first),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Icon(Icons.translate_rounded, size: 19, color: AppTheme.cyan),
                      const SizedBox(width: 9),
                      Text(
                        AppStrings.t('language_title'),
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppStrings.t('language_subtitle'),
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 11),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: AppLanguage.values.map((lang) {
                      final selected = controller.appLanguage == lang;
                      return ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: selected
                              ? Colors.black.withValues(alpha: 0.18)
                              : AppTheme.accentPrimary.withValues(alpha: 0.16),
                          child: Text(
                            lang.shortLabel,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: selected ? Colors.white : AppTheme.accentHighlight,
                            ),
                          ),
                        ),
                        label: Text(
                          lang.displayName,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                            color: selected ? Colors.white : AppTheme.textPrimary,
                          ),
                        ),
                        selected: selected,
                        selectedColor: AppTheme.accentPrimary,
                        onSelected: (_) {
                          controller.setLanguage(lang);
                          VeloToast.success(
                            context,
                            lang.displayName,
                            subtitle: AppStrings.t('language_title'),
                          );
                        },
                      );
                    }).toList(),
                  ),
                  Divider(height: 26, color: AppTheme.subtleBorder),
                  Row(
                    children: [
                      Icon(Icons.bolt_rounded, size: 20, color: AppTheme.emerald),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Lite Performance Mode',
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Turns off glass blur, glow & shadows for smoother 60 FPS on low-spec phones',
                              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        value: controller.liteMode,
                        onChanged: (v) async {
                          await controller.setLiteMode(v);
                          if (!context.mounted) return;
                          VeloToast.info(
                            context,
                            v ? 'Lite Performance Mode ON' : 'Full Visual Effects Restored',
                            subtitle: v
                                ? 'Blur & shadow rendering disabled for faster speed'
                                : 'Liquid Glass & ambient glow enabled',
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Windows Explorer Right-Click File Share Menu Card (Desktop Windows Only)
            if (Platform.isWindows) ...[
              GlassCard(
                padding: const EdgeInsets.all(18),
                radius: 22,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.mouse_rounded, size: 19, color: AppTheme.emerald),
                        const SizedBox(width: 9),
                        Text(
                          AppStrings.t('windows_context_menu'),
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      AppStrings.t('windows_context_desc'),
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () async {
                        final ok = await DesktopBridge.registerWindowsContextMenu();
                        if (!context.mounted) return;
                        if (ok) {
                          VeloToast.success(
                            context,
                            'Windows Right-Click Share Menu Added',
                            subtitle: 'Right-click any file â†’ "Send with VeloGrab Share" or "Send to â†’ VeloGrab Share"',
                          );
                        } else {
                          VeloToast.error(
                            context,
                            'Could not update Windows Right-Click menu',
                            subtitle: 'Run the installed VeloGrab desktop app to register Explorer actions.',
                          );
                        }
                      },
                      icon: const Icon(Icons.add_task_rounded, size: 17),
                      label: Text(AppStrings.t('repair_context_menu')),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],

            // Custom Glass Accent Theme Card
            GlassCard(
              padding: const EdgeInsets.all(18),
              radius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.palette_outlined, size: 19, color: AppTheme.accentHighlight),
                      const SizedBox(width: 9),
                      Text(
                        AppStrings.t('accent_theme'),
                        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Personalize VeloGrab ambient glow, buttons & navigation highlights',
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 13),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: AccentPreset.values.map((preset) {
                      final selected = controller.accentPreset == preset;
                      return InkWell(
                        onTap: () => controller.setAccentPreset(preset),
                        borderRadius: BorderRadius.circular(14),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                          decoration: BoxDecoration(
                            color: selected
                                ? preset.primary.withValues(alpha: 0.20)
                                : AppTheme.surfaceLight.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: selected ? preset.primary : AppTheme.subtleBorder,
                              width: selected ? 1.5 : 1,
                            ),
                            boxShadow: selected
                                ? [
                                    BoxShadow(
                                      color: preset.primary.withValues(alpha: 0.28),
                                      blurRadius: 14,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 18,
                                height: 18,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  gradient: LinearGradient(
                                    colors: [preset.primary, preset.secondary],
                                  ),
                                ),
                                child: selected
                                    ? const Icon(Icons.check_rounded, size: 12, color: Colors.white)
                                    : null,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                preset.label,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                  color: selected ? AppTheme.textPrimary : AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Download Performance (Concurrency & Speed Limit) Card
            GlassCard(
              key: tourAnchors?.settingsPerformanceKey,
              padding: const EdgeInsets.all(18),
              radius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.speed_rounded, size: 19, color: AppTheme.accentPrimary),
                      const SizedBox(width: 9),
                      const Text(
                        'Download Performance',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Simultaneous Downloads',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [1, 2, 3, 4].map((count) {
                      final selected = controller.maxConcurrentDownloads == count;
                      final proLocked = !controller.isProActive && count > LicenseService.freeMaxConcurrentDownloads;
                      return InkWell(
                        onTap: () async {
                          if (proLocked) {
                            await showProUpgradeDialog(
                              context,
                              controller: controller,
                              lockedFeatureName: '$count Simultaneous Downloads',
                            );
                            return;
                          }
                          await controller.setMaxConcurrentDownloads(count);
                        },
                        borderRadius: BorderRadius.circular(11),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
                          decoration: BoxDecoration(
                            gradient: selected ? AppTheme.primaryGradient : null,
                            color: selected ? null : Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: selected
                                  ? Colors.transparent
                                  : Colors.white.withValues(alpha: 0.10),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (proLocked) ...[
                                Icon(Icons.lock_rounded, size: 12, color: AppTheme.amber),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                '$count ${count == 1 ? 'file' : 'files'}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                  color: selected ? Colors.white : AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Download Speed Limit (per active download)',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _speedOptions.map((opt) {
                      final selected = controller.speedLimit == opt.$1;
                      return InkWell(
                        onTap: () => controller.setSpeedLimit(opt.$1),
                        borderRadius: BorderRadius.circular(11),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            gradient: selected ? AppTheme.primaryGradient : null,
                            color: selected ? null : Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: selected
                                  ? Colors.transparent
                                  : Colors.white.withValues(alpha: 0.10),
                            ),
                          ),
                          child: Text(
                            opt.$2,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                              color: selected ? Colors.white : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  Divider(height: 28, color: Colors.white.withValues(alpha: 0.08)),
                  Row(
                    children: [
                      Icon(Icons.album_rounded, size: 20, color: AppTheme.accentHighlight),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Embed MP3 Cover Art & Music Tags',
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Automatically embeds album thumbnail, artist & title ID3 tags into MP3 files',
                              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        value: controller.embedMp3Metadata,
                        onChanged: controller.setEmbedMp3Metadata,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Data Usage Tracker Card (MB / GB)
            GlassCard(
              padding: const EdgeInsets.all(18),
              radius: 22,
              borderColor: AppTheme.cyan.withValues(alpha: 0.28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.data_usage_rounded, size: 19, color: AppTheme.cyan),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Text(
                          'Data Usage',
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: (controller.totalDataUsedBytes == 0 &&
                                controller.wifiBeamBytes == 0 &&
                                controller.totalFilesDownloaded == 0)
                            ? null
                            : () async {
                                final confirmed = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    backgroundColor: AppTheme.surface,
                                    title: const Text('Reset Data Usage?'),
                                    content: const Text(
                                      'This resets the monthly and all-time MB/GB counters back to 0 MB. Your downloaded files will not be deleted.',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () => Navigator.of(ctx).pop(false),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        onPressed: () => Navigator.of(ctx).pop(true),
                                        child: const Text('Reset'),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirmed == true) {
                                  await controller.resetDataUsageStats();
                                }
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.textSecondary,
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        ),
                        icon: const Icon(Icons.restart_alt_rounded, size: 15),
                        label: const Text('Reset', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Tracks how much internet data (MB / GB) VeloGrab has downloaded on this device. Persists even if you clear download history.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _UsageMetricTile(
                        icon: Icons.calendar_today_rounded,
                        label: 'This Month',
                        value: formatDataUsage(controller.monthlyDataUsedBytes),
                        accent: AppTheme.cyan,
                      ),
                      _UsageMetricTile(
                        icon: Icons.cloud_download_rounded,
                        label: 'All-Time Data',
                        value: formatDataUsage(controller.totalDataUsedBytes),
                        accent: AppTheme.accentHighlight,
                      ),
                      _UsageMetricTile(
                        icon: Icons.folder_copy_rounded,
                        label: 'Files Saved',
                        value: '${controller.totalFilesDownloaded}',
                        accent: AppTheme.emerald,
                      ),
                      _UsageMetricTile(
                        icon: Icons.wifi_tethering_rounded,
                        label: 'Wi-Fi Beam (0 Data)',
                        value: formatDataUsage(controller.wifiBeamBytes),
                        accent: AppTheme.amber,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Private Vault Privacy Card
            GlassCard(
              key: tourAnchors?.settingsVaultKey,
              padding: const EdgeInsets.all(18),
              radius: 22,
              borderColor: const Color(0xFFA855F7).withValues(alpha: 0.30),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.shield_rounded, size: 19, color: Color(0xFFA855F7)),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Text(
                          'Private Vault',
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: (controller.hasVaultPin
                                  ? const Color(0xFFA855F7)
                                  : AppTheme.textSecondary)
                              .withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: (controller.hasVaultPin
                                    ? const Color(0xFFA855F7)
                                    : AppTheme.textSecondary)
                                .withValues(alpha: 0.40),
                          ),
                        ),
                        child: Text(
                          controller.hasVaultPin ? 'PIN Active' : 'Not Set',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: controller.hasVaultPin
                                ? const Color(0xFFD8B4FE)
                                : AppTheme.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Hide private downloads from the normal Download Center behind a 4â€“6 digit PIN with discreet completion notifications. Files still save normally to your chosen folder.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () async {
                          final ok = await showVaultPinDialog(
                            context,
                            mode: controller.hasVaultPin ? VaultPinMode.change : VaultPinMode.setup,
                            controller: controller,
                          );
                          if (ok && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                behavior: SnackBarBehavior.floating,
                                content: Text(
                                  controller.hasVaultPin
                                      ? 'Private Vault PIN updated!'
                                      : 'Private Vault PIN created!',
                                ),
                              ),
                            );
                          }
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFA855F7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        ),
                        icon: Icon(
                          controller.hasVaultPin ? Icons.password_rounded : Icons.lock_rounded,
                          size: 16,
                        ),
                        label: Text(
                          controller.hasVaultPin ? 'Change Vault PIN' : 'Set Vault PIN',
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                        ),
                      ),
                      if (controller.vaultUnlocked)
                        OutlinedButton.icon(
                          onPressed: controller.lockVault,
                          icon: const Icon(Icons.lock_outline_rounded, size: 16),
                          label: const Text('Lock Now', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
                  Divider(height: 26, color: Colors.white.withValues(alpha: 0.08)),
                  Text(
                    'Auto-Lock Vault (plus Manual Lock anytime)',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: const [
                      ('leave', 'On Tab Leave'),
                      ('1m', 'After 1 min'),
                      ('5m', 'After 5 min'),
                      ('minimize', 'Minimize Only'),
                    ].map((opt) {
                      final selected = controller.vaultAutoLockMode == opt.$1;
                      return InkWell(
                        onTap: () => controller.setVaultAutoLockMode(opt.$1),
                        borderRadius: BorderRadius.circular(11),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: selected
                                ? const Color(0xFFA855F7).withValues(alpha: 0.28)
                                : Colors.white.withValues(alpha: 0.04),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: selected
                                  ? const Color(0xFFA855F7)
                                  : Colors.white.withValues(alpha: 0.10),
                            ),
                          ),
                          child: Text(
                            opt.$2,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                              color: selected ? Colors.white : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  if (Platform.isAndroid && controller.biometricAvailable) ...[
                    Divider(height: 26, color: Colors.white.withValues(alpha: 0.08)),
                    Row(
                      children: [
                        const Icon(Icons.fingerprint_rounded, size: 21, color: Color(0xFFD8B4FE)),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Fingerprint / Face Unlock',
                                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Unlock Private Vault instantly with your Android biometrics',
                                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Switch(
                          value: controller.biometricVaultEnabled,
                          onChanged: controller.setBiometricVaultEnabled,
                        ),
                      ],
                    ),
                  ],
                  Divider(height: 26, color: Colors.white.withValues(alpha: 0.08)),
                  Row(
                    children: [
                      const Icon(Icons.auto_awesome_rounded, size: 19, color: Color(0xFFD8B4FE)),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Smart Auto-Vault',
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Automatically pre-enables "Save to Private Vault" for sensitive or private links',
                              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Switch(
                        value: controller.autoVaultAdultSites,
                        onChanged: (v) async {
                          if (v && !controller.hasVaultPin) {
                            final ok = await showVaultPinDialog(
                              context,
                              mode: VaultPinMode.setup,
                              controller: controller,
                            );
                            if (!ok) return;
                          }
                          await controller.setAutoVaultAdultSites(v);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Instagram & Social Login Cookies Card
            if (!Platform.isAndroid && !Platform.isIOS) ...[
              _BridgeSecurityCard(
                key: tourAnchors?.settingsBridgeTokenKey,
                controller: controller,
              ),
              const SizedBox(height: 14),
            ],
            GlassCard(
              key: tourAnchors?.settingsCookiesKey,
              padding: const EdgeInsets.all(18),
              radius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.camera_alt_rounded, size: 19, color: Color(0xFFE1306C)),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Text(
                          'Instagram & Social Login Cookies',
                          style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      if (Platform.isAndroid)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                          decoration: BoxDecoration(
                            color: (controller.androidCookiesConnected ? AppTheme.emerald : AppTheme.textSecondary)
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(
                              color: (controller.androidCookiesConnected ? AppTheme.emerald : AppTheme.textSecondary)
                                  .withValues(alpha: 0.35),
                            ),
                          ),
                          child: Text(
                            controller.androidCookiesConnected ? 'Connected' : 'Not Connected',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: controller.androidCookiesConnected ? AppTheme.emerald : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Unlocks Instagram Reels, Posts & login-walled social videos. Cookies stay 100% locally on your device.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
                  ),
                  const SizedBox(height: 13),
                  if (Platform.isAndroid)
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final ok = await controller.connectSocialCookies();
                            messenger.showSnackBar(
                              SnackBar(
                                behavior: SnackBarBehavior.floating,
                                content: Text(
                                  ok
                                      ? 'Instagram cookies saved locally! You can now download Reels & posts.'
                                      : 'No login cookies detected. Log in first, then tap Save & Done (or import cookies.txt).',
                                ),
                              ),
                            );
                          },
                          icon: const Icon(Icons.login_rounded, size: 18),
                          label: Text(
                            controller.androidCookiesConnected ? 'Reconnect Instagram' : 'Connect Instagram',
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final picked = await FilePicker.platform.pickFiles(
                              dialogTitle: 'Select Netscape cookies.txt file',
                            );
                            final path = picked?.files.single.path;
                            if (path == null || path.trim().isEmpty) return;
                            final ok = await controller.importAndroidCookiesFile(path);
                            messenger.showSnackBar(
                              SnackBar(
                                behavior: SnackBarBehavior.floating,
                                content: Text(
                                  ok
                                      ? 'cookies.txt imported! Instagram & social HD downloads unlocked.'
                                      : 'Invalid cookies.txt file. Make sure it is in Netscape format.',
                                ),
                              ),
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.cyan,
                            side: BorderSide(color: AppTheme.cyan.withValues(alpha: 0.45)),
                          ),
                          icon: const Icon(Icons.upload_file_rounded, size: 17),
                          label: const Text('Import cookies.txt', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                        if (controller.androidCookiesConnected)
                          OutlinedButton.icon(
                            onPressed: () async {
                              await controller.clearSocialCookies();
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    behavior: SnackBarBehavior.floating,
                                    content: Text('Saved social cookies cleared.'),
                                  ),
                                );
                              }
                            },
                            icon: Icon(Icons.logout_rounded, size: 17, color: AppTheme.rose),
                            label: const Text('Clear Cookies'),
                          ),
                      ],
                    )
                  else ...[
                    Text(
                      'Read Cookies From Installed Browser',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _browserCookieOptions.map((opt) {
                        final selected = controller.desktopBrowserCookies == opt.$1;
                        return InkWell(
                          onTap: () => controller.setDesktopBrowserCookies(opt.$1),
                          borderRadius: BorderRadius.circular(11),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                            decoration: BoxDecoration(
                              gradient: selected ? AppTheme.primaryGradient : null,
                              color: selected ? null : Colors.white.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(
                                color: selected ? Colors.transparent : Colors.white.withValues(alpha: 0.10),
                              ),
                            ),
                            child: Text(
                              opt.$2,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                color: selected ? Colors.white : AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _pickCookiesFile(context),
                          icon: const Icon(Icons.upload_file_rounded, size: 17),
                          label: Text(
                            controller.customCookiesFile.isNotEmpty
                                ? 'Change cookies.txt'
                                : 'Import cookies.txt (Optional)',
                          ),
                        ),
                        if (controller.customCookiesFile.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () => controller.setCustomCookiesFile(''),
                            icon: Icon(Icons.close_rounded, size: 16, color: AppTheme.rose),
                            label: const Text('Remove File'),
                          ),
                      ],
                    ),
                    if (controller.customCookiesFile.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Active file: ${controller.customCookiesFile}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, fontFamily: 'monospace', color: AppTheme.emerald),
                      ),
                    ],
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Save Location Card
            GlassCard(
              key: tourAnchors?.settingsFolderKey,
              padding: const EdgeInsets.all(18),
              radius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.folder_special_rounded, size: 19, color: AppTheme.cyan),
                      SizedBox(width: 9),
                      Text(
                        'Default Download Location',
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
                    decoration: BoxDecoration(
                      color: AppTheme.inputFill.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: SelectableText(
                      controller.effectiveDownloadDir.isEmpty
                          ? 'Default Downloads folder'
                          : controller.effectiveDownloadDir,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontFamily: 'monospace',
                        color: AppTheme.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Auto-sorted into /Video, /Audio, and /VeloShare subfolders.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 11),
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
            const SizedBox(height: 14),

            // AI Subtitle Generator (Groq Whisper / Cloudflare Worker) Card
            _AiSubtitlesCard(controller: controller),
            const SizedBox(height: 14),

            // Engine & Updates Card
            GlassCard(
              key: tourAnchors?.settingsEngineYtDlpKey,
              padding: const EdgeInsets.all(18),
              radius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.memory_rounded, size: 19, color: AppTheme.accentPrimary),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          status?.platformName ?? 'On-Device Engine',
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                        decoration: BoxDecoration(
                          color: (status?.ready == true ? AppTheme.emerald : AppTheme.amber)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(
                            color: (status?.ready == true ? AppTheme.emerald : AppTheme.amber)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          status?.ready == true ? 'Ready' : 'Setup Needed',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: status?.ready == true ? AppTheme.emerald : AppTheme.amber,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _StatusRow(
                    label: 'yt-dlp Core',
                    ok: status?.hasYtDlp == true,
                    value: status?.ytDlpVersion ?? 'Checking...',
                  ),
                  Divider(height: 20, color: Colors.white.withValues(alpha: 0.08)),
                  _StatusRow(
                    label: 'FFmpeg (MP3 & HD Merge)',
                    ok: status?.hasFfmpeg == true,
                    value: status?.hasFfmpeg == true ? 'Ready' : 'Not installed',
                  ),
                  Divider(height: 20, color: Colors.white.withValues(alpha: 0.08)),
                  _StatusRow(
                    label: 'Deno JS Runtime (Desktop)',
                    ok: status?.hasDeno == true,
                    value: status?.hasDeno == true ? 'Ready' : 'Optional / Android bundled',
                  ),
                  const SizedBox(height: 18),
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
                    const SizedBox(height: 14),
                    Text(
                      controller.installStatusText,
                      style: TextStyle(fontSize: 12, color: AppTheme.amber, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 7),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: controller.installProgress,
                        minHeight: 6,
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  ],
                  if (controller.updateMessage != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      controller.updateMessage!,
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Quick Share Tip Card
            GlassCard(
              padding: const EdgeInsets.all(18),
              radius: 22,
              tintColor: AppTheme.accentPrimary.withValues(alpha: 0.11),
              borderColor: AppTheme.accentPrimary.withValues(alpha: 0.25),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.share_rounded, size: 22, color: AppTheme.cyan),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Instant Share-to-Extract (Android)',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Tap Share in YouTube, Facebook, TikTok, Instagram, or Chrome and select VeloGrab â€” your link automatically pastes and starts extracting right away.',
                          style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.45),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

class _AiSubtitlesCard extends StatefulWidget {
  final AppController controller;

  const _AiSubtitlesCard({required this.controller});

  @override
  State<_AiSubtitlesCard> createState() => _AiSubtitlesCardState();
}

class _AiSubtitlesCardState extends State<_AiSubtitlesCard> {
  late final TextEditingController _groqCtrl;
  late final TextEditingController _workerCtrl;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    _groqCtrl = TextEditingController(text: widget.controller.groqApiKey);
    _workerCtrl = TextEditingController(text: widget.controller.subtitleWorkerUrl);
  }

  @override
  void dispose() {
    _groqCtrl.dispose();
    _workerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final configured = c.hasAiSubtitlesConfigured;
    final hasCustom = !c.usingBuiltInAiSubtitles;

    return GlassCard(
      padding: const EdgeInsets.all(18),
      radius: 22,
      borderColor: AppTheme.amber.withValues(alpha: 0.30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.subtitles_rounded, size: 19, color: AppTheme.amber),
              const SizedBox(width: 9),
              const Expanded(
                child: Text(
                  'AI Subtitle Generator (Whisper)',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: (configured ? AppTheme.emerald : AppTheme.textSecondary).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(
                    color: (configured ? AppTheme.emerald : AppTheme.textSecondary).withValues(alpha: 0.38),
                  ),
                ),
                child: Text(
                  hasCustom ? 'Custom Ready' : 'Built-In Ready',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: configured ? AppTheme.emerald : AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Built-in free VeloGrab AI works automatically with zero setup! (Optional: enter your own Groq API Key or Cloudflare Worker URL below for personal quota.)',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _groqCtrl,
            obscureText: _obscureKey,
            decoration: InputDecoration(
              labelText: 'Groq API Key (Free at console.groq.com)',
              hintText: 'gsk_...',
              prefixIcon: const Icon(Icons.vpn_key_rounded, size: 18),
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscureKey = !_obscureKey),
                icon: Icon(_obscureKey ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
              ),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _workerCtrl,
            decoration: const InputDecoration(
              labelText: 'Cloudflare Worker URL (Optional)',
              hintText: 'https://velograb-ai-subtitles.yourname.workers.dev',
              prefixIcon: Icon(Icons.cloud_outlined, size: 18),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Default AI Subtitle Output Language (Auto-Translates)',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: SubtitleAiService.supportedLanguages.take(6).map((opt) {
              final active = c.defaultAiSubtitleLang == opt.$1;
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
                onSelected: (_) => c.setDefaultAiSubtitleLang(opt.$1),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.amber,
                  foregroundColor: Colors.black,
                ),
                onPressed: () async {
                  await c.setGroqApiKey(_groqCtrl.text);
                  await c.setSubtitleWorkerUrl(_workerCtrl.text);
                  if (!context.mounted) return;
                  VeloToast.success(
                    context,
                    'AI Subtitle Settings Saved',
                    subtitle: c.usingBuiltInAiSubtitles
                        ? 'Using built-in free VeloGrab AI Subtitles'
                        : 'Using your custom Groq / Cloudflare endpoint',
                  );
                },
                icon: const Icon(Icons.save_rounded, size: 16),
                label: const Text('Save AI Subtitle Config', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
              if (hasCustom)
                OutlinedButton.icon(
                  onPressed: () async {
                    _groqCtrl.clear();
                    _workerCtrl.clear();
                    await c.setGroqApiKey('');
                    await c.setSubtitleWorkerUrl('');
                    if (!context.mounted) return;
                    VeloToast.success(context, 'Reset to Built-In Free AI Subtitles');
                  },
                  icon: Icon(Icons.restart_alt_rounded, size: 16, color: AppTheme.amber),
                  label: const Text('Use Built-In'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BridgeSecurityCard extends StatefulWidget {
  final AppController controller;

  const _BridgeSecurityCard({super.key, required this.controller});

  @override
  State<_BridgeSecurityCard> createState() => _BridgeSecurityCardState();
}

class _BridgeSecurityCardState extends State<_BridgeSecurityCard> {
  bool _revealed = false;
  bool _regenerating = false;

  @override
  Widget build(BuildContext context) {
    final token = widget.controller.desktopBridgeToken;
    final masked = token.length > 12
        ? '${token.substring(0, 6)}â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢${token.substring(token.length - 6)}'
        : 'â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢â€¢';

    return GlassCard(
      padding: const EdgeInsets.all(18),
      radius: 22,
      borderColor: AppTheme.emerald.withValues(alpha: 0.30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.extension_rounded, size: 19, color: AppTheme.emerald),
              const SizedBox(width: 9),
              const Expanded(
                child: Text(
                  'Browser Extension Bridge Security',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: AppTheme.emerald.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.40)),
                ),
                child: Text(
                  'Token Protected',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.emerald),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Localhost bridge (127.0.0.1:47391) enforces strict extension Origin validation, rate limiting, and requires this secret X-VeloGrab-Token.',
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF070C1A),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: SelectableText(
                    token.isEmpty ? 'Initializing...' : (_revealed ? token : masked),
                    style: TextStyle(
                      fontSize: 12,
                      fontFamily: 'monospace',
                      color: AppTheme.cyan,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: _revealed ? 'Hide token' : 'Reveal token',
                  onPressed: () => setState(() => _revealed = !_revealed),
                  icon: Icon(
                    _revealed ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                    size: 18,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 7),
          Text(
            'Official Extension ID: ${DesktopBridge.officialExtensionId}',
            style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: token.isEmpty
                    ? null
                    : () {
                        Clipboard.setData(ClipboardData(text: token));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text('Auth token copied â€” paste it into the VeloGrab Chrome Extension!'),
                          ),
                        );
                      },
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.emerald,
                  foregroundColor: const Color(0xFF050814),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('Copy Token', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
              ),
              OutlinedButton.icon(
                onPressed: _regenerating
                    ? null
                    : () async {
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: AppTheme.surface,
                            title: const Text('Regenerate Auth Token?'),
                            content: const Text(
                              'This immediately revokes the current token. You will need to paste the new token into your Chrome Extension once.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(ctx).pop(false),
                                child: const Text('Cancel'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.of(ctx).pop(true),
                                child: const Text('Revoke & Regenerate'),
                              ),
                            ],
                          ),
                        );
                        if (confirm != true || !context.mounted) return;
                        setState(() => _regenerating = true);
                        await widget.controller.regenerateDesktopBridgeToken();
                        if (!context.mounted) return;
                        setState(() => _regenerating = false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            behavior: SnackBarBehavior.floating,
                            content: Text('New token generated! Copy and paste it into your browser extension.'),
                          ),
                        );
                      },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppTheme.amber,
                  side: BorderSide(color: AppTheme.amber.withValues(alpha: 0.45)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
                icon: const Icon(Icons.autorenew_rounded, size: 16),
                label: Text(
                  _regenerating ? 'Rotating...' : 'Revoke & Regenerate',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _UsageMetricTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color accent;

  const _UsageMetricTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 142),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: accent),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            value,
            style: TextStyle(
              fontSize: 16.5,
              fontWeight: FontWeight.w900,
              color: accent,
              letterSpacing: -0.3,
            ),
          ),
        ],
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
        Expanded(child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5))),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Text(
            value,
            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
