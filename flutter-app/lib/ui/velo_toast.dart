import 'dart:async';
import 'package:flutter/material.dart';
import 'app_theme.dart';

enum VeloToastType { success, info, warning, error }

/// Smooth 60/120 FPS animated floating card toast notification (replaces default white SnackBars).
class VeloToast {
  static OverlayEntry? _activeEntry;
  static Timer? _dismissTimer;

  static void success(BuildContext context, String title, {String? subtitle}) =>
      show(context, title: title, subtitle: subtitle, type: VeloToastType.success);

  static void info(BuildContext context, String title, {String? subtitle}) =>
      show(context, title: title, subtitle: subtitle, type: VeloToastType.info);

  static void warning(BuildContext context, String title, {String? subtitle}) =>
      show(context, title: title, subtitle: subtitle, type: VeloToastType.warning);

  static void error(BuildContext context, String title, {String? subtitle}) =>
      show(context, title: title, subtitle: subtitle, type: VeloToastType.error);

  static void dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    try {
      _activeEntry?.remove();
    } catch (_) {}
    _activeEntry = null;
  }

  static void show(
    BuildContext context, {
    required String title,
    String? subtitle,
    VeloToastType type = VeloToastType.success,
    Duration duration = const Duration(milliseconds: 3400),
  }) {
    dismiss();
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    final key = GlobalKey<_VeloToastCardState>();
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (ctx) => _VeloToastCard(
        key: key,
        title: title,
        subtitle: subtitle,
        type: type,
        duration: duration,
        onDismissed: () {
          if (_activeEntry == entry) {
            dismiss();
          }
        },
      ),
    );
    _activeEntry = entry;
    overlay.insert(entry);

    _dismissTimer = Timer(duration, () async {
      await key.currentState?.animateOut();
      if (_activeEntry == entry) {
        dismiss();
      }
    });
  }
}

class _VeloToastCard extends StatefulWidget {
  final String title;
  final String? subtitle;
  final VeloToastType type;
  final Duration duration;
  final VoidCallback onDismissed;

  const _VeloToastCard({
    super.key,
    required this.title,
    this.subtitle,
    required this.type,
    required this.duration,
    required this.onDismissed,
  });

  @override
  State<_VeloToastCard> createState() => _VeloToastCardState();
}

class _VeloToastCardState extends State<_VeloToastCard> with TickerProviderStateMixin {
  late final AnimationController _entryAnim;
  late final AnimationController _progressAnim;
  late final Animation<Offset> _slide;
  late final Animation<double> _fade;
  late final Animation<double> _scale;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _entryAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 200),
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, -0.35),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _entryAnim, curve: Curves.easeOutCubic));
    _fade = CurvedAnimation(parent: _entryAnim, curve: Curves.easeOut);
    _scale = Tween<double>(begin: 0.94, end: 1.0).animate(
      CurvedAnimation(parent: _entryAnim, curve: Curves.easeOutBack),
    );

    _progressAnim = AnimationController(
      vsync: this,
      duration: widget.duration,
    )..forward();

    _entryAnim.forward();
  }

  Future<void> animateOut() async {
    if (_closing || !mounted) return;
    _closing = true;
    try {
      await _entryAnim.reverse();
    } catch (_) {}
  }

  @override
  void dispose() {
    _entryAnim.dispose();
    _progressAnim.dispose();
    super.dispose();
  }

  Color _accent() {
    switch (widget.type) {
      case VeloToastType.success:
        return AppTheme.emerald;
      case VeloToastType.info:
        return AppTheme.cyan;
      case VeloToastType.warning:
        return AppTheme.amber;
      case VeloToastType.error:
        return AppTheme.rose;
    }
  }

  IconData _icon() {
    switch (widget.type) {
      case VeloToastType.success:
        return Icons.check_circle_rounded;
      case VeloToastType.info:
        return Icons.info_rounded;
      case VeloToastType.warning:
        return Icons.warning_amber_rounded;
      case VeloToastType.error:
        return Icons.error_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = _accent();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final topPad = MediaQuery.of(context).padding.top + 14;

    return Positioned(
      top: topPad,
      left: 16,
      right: 16,
      child: RepaintBoundary(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SlideTransition(
              position: _slide,
              child: FadeTransition(
                opacity: _fade,
                child: ScaleTransition(
                  scale: _scale,
                  child: Material(
                    color: Colors.transparent,
                    child: GestureDetector(
                      onTap: () async {
                        await animateOut();
                        widget.onDismissed();
                      },
                      onVerticalDragEnd: (_) async {
                        await animateOut();
                        widget.onDismissed();
                      },
                      child: Container(
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          gradient: AppTheme.liteMode
                              ? null
                              : LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: dark
                                      ? [
                                          const Color(0xFF1B2748).withValues(alpha: 0.94),
                                          const Color(0xFF0A1022).withValues(alpha: 0.96),
                                        ]
                                      : [
                                          const Color(0xFFFFFFFF),
                                          const Color(0xFFF3F7FF),
                                        ],
                                ),
                          color: AppTheme.liteMode
                              ? (dark ? const Color(0xFF10182E) : const Color(0xFFFFFFFF))
                              : null,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: accent.withValues(alpha: dark ? 0.55 : 0.45),
                            width: 1.2,
                          ),
                          boxShadow: AppTheme.liteMode
                              ? null
                              : [
                                  BoxShadow(
                                    color: accent.withValues(alpha: dark ? 0.22 : 0.14),
                                    blurRadius: 22,
                                    offset: const Offset(0, 8),
                                  ),
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: dark ? 0.42 : 0.12),
                                    blurRadius: 18,
                                    offset: const Offset(0, 6),
                                  ),
                                ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                    child: Icon(_icon(), color: accent, size: 21),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          widget.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                            color: dark
                                                ? const Color(0xFFF8FAFC)
                                                : const Color(0xFF0F172A),
                                          ),
                                        ),
                                        if (widget.subtitle != null &&
                                            widget.subtitle!.trim().isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            widget.subtitle!,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 11.8,
                                              color: dark
                                                  ? const Color(0xFF94A3B8)
                                                  : const Color(0xFF475569),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    constraints: const BoxConstraints(),
                                    padding: const EdgeInsets.all(6),
                                    icon: Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                      color: dark
                                          ? const Color(0xFF94A3B8)
                                          : const Color(0xFF64748B),
                                    ),
                                    onPressed: () async {
                                      await animateOut();
                                      widget.onDismissed();
                                    },
                                  ),
                                ],
                              ),
                            ),
                            AnimatedBuilder(
                              animation: _progressAnim,
                              builder: (_, _) => LinearProgressIndicator(
                                value: (1.0 - _progressAnim.value).clamp(0.0, 1.0),
                                minHeight: 2.8,
                                backgroundColor: accent.withValues(alpha: 0.12),
                                valueColor: AlwaysStoppedAnimation<Color>(accent),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
