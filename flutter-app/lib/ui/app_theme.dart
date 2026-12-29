import 'package:flutter/material.dart';

class AppMeta {
  static const appName = 'VeloGrab';
  static const appVersion = '1.0.1';
  static const developerName = 'Tharusha Akash';
  static const githubHandle = '@TharushaAkash';
  static const githubProfileUrl = 'https://github.com/TharushaAkash';
  static const githubRepoUrl = 'https://github.com/TharushaAkash/MP3-MP4-downloader';
  static const githubLatestReleaseApi =
      'https://api.github.com/repos/TharushaAkash/MP3-MP4-downloader/releases/latest';
}

enum AccentPreset {
  indigo(
    id: 'indigo',
    label: 'Indigo Glow',
    primary: Color(0xFF6366F1),
    secondary: Color(0xFFA855F7),
    highlight: Color(0xFF38BDF8),
  ),
  emerald(
    id: 'emerald',
    label: 'Emerald Pulse',
    primary: Color(0xFF10B981),
    secondary: Color(0xFF06B6D4),
    highlight: Color(0xFF34D399),
  ),
  rose(
    id: 'rose',
    label: 'Crimson Neon',
    primary: Color(0xFFF43F5E),
    secondary: Color(0xFFEC4899),
    highlight: Color(0xFFFB7185),
  ),
  amber(
    id: 'amber',
    label: 'Solar Gold',
    primary: Color(0xFFF59E0B),
    secondary: Color(0xFFEA580C),
    highlight: Color(0xFFFBBF24),
  );

  final String id;
  final String label;
  final Color primary;
  final Color secondary;
  final Color highlight;

  const AccentPreset({
    required this.id,
    required this.label,
    required this.primary,
    required this.secondary,
    required this.highlight,
  });

  static AccentPreset fromId(String? id) {
    return AccentPreset.values.firstWhere(
      (p) => p.id == id,
      orElse: () => AccentPreset.indigo,
    );
  }
}

class AppTheme {
  static bool _isDark = true;
  static bool get isDark => _isDark;
  static void setBrightness(Brightness brightness) {
    _isDark = brightness == Brightness.dark;
  }

  /// Lite Performance Mode: disables heavy blur filters, drop shadows, and
  /// ambient gradient orbs for butter-smooth 60 FPS on low-spec phones.
  static bool _liteMode = false;
  static bool get liteMode => _liteMode;
  static void setLiteMode(bool enabled) {
    _liteMode = enabled;
  }

  // Dynamic Light/Dark palette with careful WCAG AA+ contrast in both modes
  static Color get bg => _isDark ? const Color(0xFF050814) : const Color(0xFFF3F6FC);
  static Color get surface => _isDark ? const Color(0xFF0C1224) : const Color(0xFFFFFFFF);
  static Color get surfaceLight => _isDark ? const Color(0xFF141D35) : const Color(0xFFEAF0FA);
  static Color get inputFill => _isDark ? const Color(0xFF060A16) : const Color(0xFFEEF3FB);
  static Color get tileBg => _isDark ? const Color(0xFF060B18) : const Color(0xFFF6F8FD);
  static Color get border => _isDark ? const Color(0xFF223052) : const Color(0xFFCBD5E1);
  static Color get subtleBorder =>
      _isDark ? Colors.white.withValues(alpha: 0.09) : const Color(0xFF0F172A).withValues(alpha: 0.10);
  static Color get textPrimary => _isDark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A);
  static Color get textSecondary => _isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

  // Carefully tuned semantic colors (high legibility on both obsidian & alabaster)
  static const primary = Color(0xFF6366F1);
  static const secondary = Color(0xFFA855F7);
  static Color get cyan => _isDark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7);
  static Color get emerald => _isDark ? const Color(0xFF10B981) : const Color(0xFF059669);
  static Color get amber => _isDark ? const Color(0xFFF59E0B) : const Color(0xFFD97706);
  static Color get rose => _isDark ? const Color(0xFFF43F5E) : const Color(0xFFE11D48);

  static AccentPreset _activeAccent = AccentPreset.indigo;

  static AccentPreset get activeAccent => _activeAccent;
  static void setAccent(AccentPreset preset) => _activeAccent = preset;

  static Color get accentPrimary => _activeAccent.primary;
  static Color get accentSecondary => _activeAccent.secondary;
  static Color get accentHighlight =>
      _isDark ? _activeAccent.highlight : _activeAccent.primary;

  static LinearGradient get primaryGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_activeAccent.primary, _activeAccent.secondary],
      );

  static LinearGradient get brandTextGradient => _isDark
      ? LinearGradient(
          colors: [
            Colors.white,
            Color.lerp(Colors.white, _activeAccent.primary, 0.35) ?? Colors.white,
            _activeAccent.highlight,
          ],
        )
      : LinearGradient(
          colors: [
            const Color(0xFF0F172A),
            _activeAccent.primary,
            _activeAccent.secondary,
          ],
        );

  static SnackBarThemeData _snackBarTheme({required bool dark}) {
    return SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 10,
      backgroundColor: dark ? const Color(0xFF101933) : const Color(0xFF1E293B),
      actionTextColor: const Color(0xFF38BDF8),
      actionBackgroundColor: const Color(0xFF38BDF8).withValues(alpha: 0.14),
      contentTextStyle: const TextStyle(
        color: Color(0xFFF8FAFC),
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: _activeAccent.primary.withValues(alpha: dark ? 0.42 : 0.35),
          width: 1.1,
        ),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
    );
  }

  static ThemeData darkTheme([AccentPreset? preset]) {
    if (preset != null) _activeAccent = preset;
    final pColor = _activeAccent.primary;
    final sColor = _activeAccent.secondary;
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: const Color(0xFF050814),
      colorScheme: ColorScheme.dark(
        primary: pColor,
        secondary: sColor,
        surface: const Color(0xFF0C1224),
        error: const Color(0xFFF43F5E),
      ),
      snackBarTheme: _snackBarTheme(dark: true),
      cardTheme: CardThemeData(
        color: const Color(0xFF0C1224).withValues(alpha: 0.78),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08), width: 1),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFFF8FAFC),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFF070C1A).withValues(alpha: 0.9),
        hintStyle: const TextStyle(color: Color(0xFF64748B)),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.09)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: pColor, width: 1.8),
        ),
      ),
    );
  }

  static ThemeData lightTheme([AccentPreset? preset]) {
    if (preset != null) _activeAccent = preset;
    final pColor = _activeAccent.primary;
    final sColor = _activeAccent.secondary;
    final base = ThemeData.light(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: const Color(0xFFF3F6FC),
      colorScheme: ColorScheme.light(
        primary: pColor,
        secondary: sColor,
        surface: const Color(0xFFFFFFFF),
        onSurface: const Color(0xFF0F172A),
        error: const Color(0xFFE11D48),
      ),
      snackBarTheme: _snackBarTheme(dark: false),
      cardTheme: CardThemeData(
        color: const Color(0xFFFFFFFF),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: const Color(0xFF0F172A).withValues(alpha: 0.08), width: 1),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF0F172A),
          side: BorderSide(color: const Color(0xFF0F172A).withValues(alpha: 0.16)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: const Color(0xFFEEF3FB),
        labelStyle: const TextStyle(color: Color(0xFF0F172A)),
        side: BorderSide(color: const Color(0xFF0F172A).withValues(alpha: 0.10)),
      ),
      dividerTheme: DividerThemeData(
        color: const Color(0xFF0F172A).withValues(alpha: 0.09),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: const Color(0xFFEEF3FB),
        hintStyle: const TextStyle(color: Color(0xFF64748B)),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: const Color(0xFF0F172A).withValues(alpha: 0.12)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: const Color(0xFF0F172A).withValues(alpha: 0.12)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: pColor, width: 1.8),
        ),
      ),
    );
  }
}

/// Reusable frosted card optimized for 60/120 FPS scrolling in both Dark & Light modes.
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? tintColor;
  final Color? borderColor;
  final double radius;

  const GlassCard({
    super.key,
    required this.child,
    this.padding,
    this.tintColor,
    this.borderColor,
    this.radius = 22,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final lite = AppTheme.liteMode;
    final defaultBorder = dark
        ? Colors.white.withValues(alpha: 0.09)
        : const Color(0xFF0F172A).withValues(alpha: 0.09);

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          gradient: (tintColor != null || lite)
              ? null
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: dark
                      ? [
                          const Color(0xFF131C36).withValues(alpha: 0.86),
                          const Color(0xFF0C1224).withValues(alpha: 0.92),
                        ]
                      : [
                          const Color(0xFFFFFFFF),
                          const Color(0xFFF8FAFF),
                        ],
                ),
          color: tintColor ?? (lite ? (dark ? const Color(0xFF0F162B) : const Color(0xFFFFFFFF)) : null),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: borderColor ?? defaultBorder,
            width: 1,
          ),
          boxShadow: lite
              ? null
              : [
                  BoxShadow(
                    color: dark
                        ? Colors.black.withValues(alpha: 0.26)
                        : const Color(0xFF0F172A).withValues(alpha: 0.06),
                    blurRadius: dark ? 20 : 18,
                    offset: Offset(0, dark ? 8 : 6),
                  ),
                ],
        ),
        child: child,
      ),
    );
  }
}

/// Ambient mesh gradient backdrop supporting both Obsidian Dark & Crisp Daylight modes.
class AmbientBackdrop extends StatelessWidget {
  final Widget child;

  const AmbientBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = dark ? const Color(0xFF050814) : const Color(0xFFF3F6FC);
    if (AppTheme.liteMode) {
      return ColoredBox(color: bgColor, child: child);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: bgColor),
        Positioned(
          top: -120,
          left: -90,
          child: IgnorePointer(
            child: Container(
              width: 340,
              height: 340,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppTheme.accentPrimary.withValues(alpha: dark ? 0.23 : 0.11),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 140,
          right: -110,
          child: IgnorePointer(
            child: Container(
              width: 360,
              height: 360,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppTheme.accentSecondary.withValues(alpha: dark ? 0.17 : 0.09),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          bottom: -140,
          left: 120,
          child: IgnorePointer(
            child: Container(
              width: 340,
              height: 340,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    AppTheme.accentHighlight.withValues(alpha: dark ? 0.13 : 0.08),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}
