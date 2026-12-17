import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/license_service.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';
import 'velo_toast.dart';

/// Shows the VeloGrab Pro upgrade, Free vs Pro comparison, Device Code copy,
/// and offline License Key activation dialog.
Future<bool> showProUpgradeDialog(
  BuildContext context, {
  required AppController controller,
  String? lockedFeatureName,
}) async {
  final keyController = TextEditingController();
  String? errorText;
  bool activating = false;

  final activated = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final status = controller.planStatus;
        final isPro = status == UserPlanStatus.pro;
        final isTrial = status == UserPlanStatus.trial;

        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: GlassCard(
              padding: const EdgeInsets.all(20),
              radius: 24,
              borderColor: AppTheme.amber.withValues(alpha: 0.45),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFF59E0B), Color(0xFFEA580C)],
                            ),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: const Icon(Icons.workspace_premium_rounded, color: Colors.white, size: 24),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'VeloGrab Pro',
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
                              ),
                              Text(
                                isPro
                                    ? '${controller.activeLicense?.planLabel ?? 'Pro'} Active'
                                    : (isTrial
                                        ? '24-Hour Free Trial • ${controller.trialRemainingText}'
                                        : 'Free Plan • Upgrade to unlock all Pro features'),
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: isPro
                                      ? AppTheme.emerald
                                      : (isTrial ? AppTheme.cyan : AppTheme.amber),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(false),
                          icon: Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),

                    if (lockedFeatureName != null && lockedFeatureName.isNotEmpty && !controller.isProActive) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: AppTheme.amber.withValues(alpha: 0.13),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.amber.withValues(alpha: 0.42)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.lock_rounded, size: 16, color: AppTheme.amber),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '$lockedFeatureName is a VeloGrab Pro feature. Enter a Pro Key below to unlock it.',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 14),
                    // Free vs Pro Feature Comparison
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.inputFill.withValues(alpha: 0.72),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppTheme.subtleBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'PRO UNLOCKS EVERYTHING',
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.6,
                              color: AppTheme.amber,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const _FeatureRow(
                            icon: Icons.hd_rounded,
                            title: '1080p Full HD, 2K, 4K & 8K Video',
                            freeNote: 'Free: up to 720p',
                          ),
                          const _FeatureRow(
                            icon: Icons.music_note_rounded,
                            title: '320 kbps Studio MP3 Audio',
                            freeNote: 'Free: 192 / 128 kbps',
                          ),
                          const _FeatureRow(
                            icon: Icons.radar_rounded,
                            title: 'Unlimited VeloShare & Quick Radar',
                            freeNote: 'Free: 3 files / day',
                          ),
                          const _FeatureRow(
                            icon: Icons.auto_awesome_rounded,
                            title: 'AI Subtitles & Auto-Translation',
                            freeNote: 'Free: Original .SRT only',
                          ),
                          const _FeatureRow(
                            icon: Icons.content_cut_rounded,
                            title: 'Video Trim, Batch Playlists & Scheduler',
                            freeNote: 'Pro Exclusive',
                          ),
                          const _FeatureRow(
                            icon: Icons.shield_rounded,
                            title: 'Private Vault, Watchlist & 4x Speed Queue',
                            freeNote: 'Pro Exclusive',
                          ),
                        ],
                      ),
                    ),

                    if (!isPro) ...[
                      const SizedBox(height: 14),
                      // Device Code Box (for manual payment -> developer sends device-bound key)
                      Text(
                        'Step 1: Send your Device Code after payment',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: AppTheme.inputFill.withValues(alpha: 0.9),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.devices_rounded, size: 17, color: AppTheme.cyan),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SelectableText(
                                controller.deviceCode,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontWeight: FontWeight.w900,
                                  fontSize: 14,
                                  color: AppTheme.cyan,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: controller.deviceCode));
                                VeloToast.info(
                                  context,
                                  'Device Code Copied',
                                  subtitle: 'Send ${controller.deviceCode} with your payment receipt to receive your Pro Key',
                                );
                              },
                              icon: const Icon(Icons.copy_rounded, size: 15),
                              label: const Text('Copy', style: TextStyle(fontWeight: FontWeight.w800)),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 12),
                      Text(
                        'Step 2: Paste your VeloGrab Pro License Key',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        controller: keyController,
                        maxLines: 2,
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                        decoration: InputDecoration(
                          hintText: 'VGRB-...',
                          errorText: errorText,
                          suffixIcon: IconButton(
                            tooltip: 'Paste Key',
                            icon: const Icon(Icons.content_paste_rounded, size: 18),
                            onPressed: () async {
                              final data = await Clipboard.getData(Clipboard.kTextPlain);
                              if (data?.text != null) {
                                setState(() {
                                  keyController.text = data!.text!.trim();
                                  errorText = null;
                                });
                              }
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        height: 46,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.amber,
                            foregroundColor: Colors.black,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                          ),
                          onPressed: activating
                              ? null
                              : () async {
                                  setState(() {
                                    activating = true;
                                    errorText = null;
                                  });
                                  final res = await controller.activateProKey(keyController.text);
                                  if (!ctx.mounted) return;
                                  if (res.valid) {
                                    Navigator.of(ctx).pop(true);
                                    VeloToast.success(
                                      context,
                                      'VeloGrab Pro Activated!',
                                      subtitle: '${res.planLabel} unlocked on this device',
                                    );
                                  } else {
                                    setState(() {
                                      activating = false;
                                      errorText = res.error ?? 'Invalid license key';
                                    });
                                  }
                                },
                          icon: const Icon(Icons.verified_rounded, size: 18),
                          label: Text(
                            activating ? 'Verifying Key...' : 'Activate VeloGrab Pro',
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5),
                          ),
                        ),
                      ),
                    ] else ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.emerald.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.42)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.verified_rounded, color: AppTheme.emerald, size: 20),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                controller.activeLicense?.isLifetime == true
                                    ? 'Lifetime Pro License Active on ${controller.deviceCode}'
                                    : 'Pro Active until ${controller.activeLicense?.expiresAt?.toIso8601String().split('T').first ?? ''}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.emerald,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );

  keyController.dispose();
  return activated == true;
}

class _FeatureRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String freeNote;

  const _FeatureRow({
    required this.icon,
    required this.title,
    required this.freeNote,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Row(
        children: [
          Icon(icon, size: 15, color: AppTheme.amber),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            freeNote,
            style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

/// Compact golden PRO lock pill shown on gated controls when Free plan is active.
class ProLockBadge extends StatelessWidget {
  final bool compact;

  const ProLockBadge({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 7.5, vertical: compact ? 2 : 3),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFFF59E0B), Color(0xFFEA580C)]),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.lock_rounded, size: compact ? 10 : 11, color: Colors.white),
          const SizedBox(width: 3),
          Text(
            'PRO',
            style: TextStyle(
              fontSize: compact ? 9.5 : 10,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}
