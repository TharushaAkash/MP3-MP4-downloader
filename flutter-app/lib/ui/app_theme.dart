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
  static const bg = Color(0xFF050814);
  static const surface = Color(0xFF0C1224);
  static const surfaceLight = Color(0xFF141D35);
  static const border = Color(0xFF223052);
  static const primary = Color(0xFF6366F1);
  static const secondary = Color(0xFFA855F7);
  static const cyan = Color(0xFF38BDF8);
  static const emerald = Color(0xFF10B981);
  static const amber = Color(0xFFF59E0B);
  static const rose = Color(0xFFF43F5E);
  static const textPrimary = Color(0xFFF8FAFC);
  static const textSecondary = Color(0xFF94A3B8);

  static AccentPreset _activeAccent = AccentPreset.indigo;

  static AccentPreset get activeAccent => _activeAccent;
  static void setAccent(AccentPreset preset) => _activeAccent = preset;

  static Color get accentPrimary => _activeAccent.primary;
  static Color get accentSecondary => _activeAccent.secondary;
  static Color get accentHighlight => _activeAccent.highlight;

  static LinearGradient get primaryGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [_activeAccent.primary, _activeAccent.secondary],
      );

  static LinearGradient get brandTextGradient => LinearGradient(
        colors: [
          Colors.white,
          Color.lerp(Colors.white, _activeAccent.primary, 0.35) ?? Colors.white,
          _activeAccent.highlight,
        ],
      );

  static ThemeData darkTheme([AccentPreset? preset]) {
    if (preset != null) _activeAccent = preset;
    final pColor = _activeAccent.primary;
    final sColor = _activeAccent.secondary;
    final base = ThemeData.dark(useMaterial3: true);
    return base.copyWith(
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.dark(
        primary: pColor,
        secondary: sColor,
        surface: surface,
        error: rose,
      ),
      cardTheme: CardThemeData(
        color: surface.withValues(alpha: 0.78),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08), width: 1),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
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
}

/// Reusable translucent frosted card optimized for 60/120 FPS scrolling
/// (uses layered translucent gradients instead of expensive per-card GPU blur).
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
    final baseTint = tintColor ?? AppTheme.surface.withValues(alpha: 0.86);
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          gradient: tintColor != null
              ? null
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    const Color(0xFF131C36).withValues(alpha: 0.84),
                    AppTheme.surface.withValues(alpha: 0.90),
                  ],
                ),
          color: tintColor != null ? baseTint : null,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: borderColor ?? Colors.white.withValues(alpha: 0.09),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.26),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

/// Ambient dark mesh gradient backdrop used behind the entire VeloGrab app.
class AmbientBackdrop extends StatelessWidget {
  final Widget child;

  const AmbientBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: AppTheme.bg),
        Positioned(
          top: -120,
          left: -90,
          child: Container(
            width: 340,
            height: 340,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AppTheme.accentPrimary.withValues(alpha: 0.23),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        Positioned(
          top: 140,
          right: -110,
          child: Container(
            width: 360,
            height: 360,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AppTheme.accentSecondary.withValues(alpha: 0.17),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        Positioned(
          bottom: -140,
          left: 120,
          child: Container(
            width: 340,
            height: 340,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  AppTheme.accentHighlight.withValues(alpha: 0.13),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}
