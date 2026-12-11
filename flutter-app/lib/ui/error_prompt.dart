import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/error_formatter.dart';
import 'app_theme.dart';

/// Reusable glassmorphic error card showing a clear user-friendly message by
/// default with an instant `Simple | Technical` toggle for developers.
class DualErrorCard extends StatefulWidget {
  final Object error;
  final String? contextHint;
  final String? technicalDetails;
  final VoidCallback? onDismiss;
  final Widget? extraAction;

  const DualErrorCard({
    super.key,
    required this.error,
    this.contextHint,
    this.technicalDetails,
    this.onDismiss,
    this.extraAction,
  });

  @override
  State<DualErrorCard> createState() => _DualErrorCardState();
}

class _DualErrorCardState extends State<DualErrorCard> {
  bool _showTechnical = false;

  @override
  Widget build(BuildContext context) {
    final formatted = AppErrorFormatter.format(
      widget.error,
      contextHint: widget.contextHint,
      technicalOverride: widget.technicalDetails,
    );

    return GlassCard(
      padding: const EdgeInsets.all(14),
      radius: 18,
      borderColor: AppTheme.rose.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: AppTheme.rose.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.error_outline_rounded, size: 18, color: AppTheme.rose),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatted.title,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.rose,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _showTechnical ? 'Technical Details (Developer View)' : 'Simple Explanation',
                      style: const TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              _ErrorModeToggle(
                showTechnical: _showTechnical,
                onChanged: (v) => setState(() => _showTechnical = v),
              ),
              if (widget.onDismiss != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Dismiss',
                  constraints: const BoxConstraints(),
                  padding: const EdgeInsets.all(4),
                  icon: const Icon(Icons.close_rounded, size: 17, color: AppTheme.textSecondary),
                  onPressed: widget.onDismiss,
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          if (!_showTechnical) ...[
            Text(
              formatted.userMessage,
              style: const TextStyle(fontSize: 12.8, height: 1.45, color: AppTheme.textPrimary),
            ),
            if (formatted.hint != null && formatted.hint!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.tips_and_updates_rounded, size: 14, color: AppTheme.amber),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        formatted.hint!,
                        style: const TextStyle(fontSize: 11.8, height: 1.35, color: AppTheme.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ] else ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF060A16).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: AppTheme.rose.withValues(alpha: 0.25)),
              ),
              child: SelectableText(
                formatted.technicalMessage,
                style: const TextStyle(
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                  height: 1.4,
                  color: Color(0xFFFDA4AF),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (widget.extraAction != null) widget.extraAction!,
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: formatted.technicalMessage));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Technical error copied to clipboard'),
                      behavior: SnackBarBehavior.floating,
                    ),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 14),
                label: const Text('Copy Error', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Opens a clean modal prompt showing both User-Friendly & Technical error views
/// with a live toggle switch so both everyday users and developers get what they need.
Future<void> showDualErrorDialog(
  BuildContext context,
  Object error, {
  String? contextHint,
  String? technicalDetails,
}) async {
  final formatted = AppErrorFormatter.format(
    error,
    contextHint: contextHint,
    technicalOverride: technicalDetails,
  );
  bool showTechnical = false;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: GlassCard(
            padding: const EdgeInsets.all(20),
            radius: 22,
            borderColor: AppTheme.rose.withValues(alpha: 0.45),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: AppTheme.rose.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.warning_amber_rounded, size: 22, color: AppTheme.rose),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        formatted.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    const Text(
                      'Error View:',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(width: 10),
                    _ErrorModeToggle(
                      showTechnical: showTechnical,
                      onChanged: (v) => setState(() => showTechnical = v),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: !showTechnical
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                formatted.userMessage,
                                style: const TextStyle(fontSize: 13.5, height: 1.5, color: AppTheme.textPrimary),
                              ),
                              if (formatted.hint != null && formatted.hint!.isNotEmpty) ...[
                                const SizedBox(height: 12),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(11),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.04),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Icon(Icons.tips_and_updates_rounded, size: 16, color: AppTheme.amber),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          formatted.hint!,
                                          style: const TextStyle(
                                            fontSize: 12.2,
                                            height: 1.4,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          )
                        : Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF060A16).withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(color: AppTheme.rose.withValues(alpha: 0.28)),
                            ),
                            child: SelectableText(
                              formatted.technicalMessage,
                              style: const TextStyle(
                                fontSize: 12,
                                fontFamily: 'monospace',
                                height: 1.45,
                                color: Color(0xFFFDA4AF),
                              ),
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: formatted.technicalMessage));
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                            content: Text('Technical details copied'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('Copy Technical'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _ErrorModeToggle extends StatelessWidget {
  final bool showTechnical;
  final ValueChanged<bool> onChanged;

  const _ErrorModeToggle({
    required this.showTechnical,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: const Color(0xFF070C1B),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _pill('Simple', !showTechnical, () => onChanged(false)),
          _pill('Technical', showTechnical, () => onChanged(true)),
        ],
      ),
    );
  }

  Widget _pill(String label, bool active, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: active ? AppTheme.rose.withValues(alpha: 0.24) : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: active ? Colors.white : AppTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}
