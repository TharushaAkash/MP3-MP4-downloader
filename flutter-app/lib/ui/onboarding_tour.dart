import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../l10n/app_strings.dart';
import 'app_theme.dart';

class TourStepItem {
  final GlobalKey targetKey;
  final IconData icon;
  final Color accent;
  final String title;
  final String description;
  final String tip;
  final int? targetTab;

  const TourStepItem({
    required this.targetKey,
    required this.icon,
    required this.accent,
    required this.title,
    required this.description,
    required this.tip,
    this.targetTab,
  });
}

/// Interactive First-Time Walkthrough Guide with punched-out spotlight box,
/// animated morphing highlight frame, bouncing neon arrow, and Next/Back/Skip controls.
/// Designed cleanly for both Windows Desktop & Android Mobile at 60/120 FPS.
class VeloSpotlightTour extends StatefulWidget {
  final List<TourStepItem> steps;
  final ValueChanged<int>? onSwitchTab;
  final VoidCallback onFinish;

  const VeloSpotlightTour({
    super.key,
    required this.steps,
    this.onSwitchTab,
    required this.onFinish,
  });

  /// Localized step descriptions (English default, plus Sinhala & Tamil).
  static List<TourStepItem> buildDefaultSteps({
    required GlobalKey extractDockKey,
    required GlobalKey navDownloadsKey,
    required GlobalKey navShareKey,
    required GlobalKey navWatchlistKey,
    required GlobalKey navSettingsKey,
  }) {
    final lang = AppStrings.current;
    final isWin = Platform.isWindows;

    if (lang == AppLanguage.si) {
      return [
        TourStepItem(
          targetKey: extractDockKey,
          icon: Icons.auto_awesome_rounded,
          accent: AppTheme.primary,
          targetTab: 0,
          title: '1. ඕනෑම වීඩියෝ හෝ MP3 ලින්ක් එකක් අලවන්න',
          description:
              'YouTube, Facebook, Instagram හෝ වෙනත් වෙබ් අඩවියක ලින්ක් එක මෙතැන අලවා "Extract" ඔබන්න. 4K වීඩියෝ, ප්ලේලිස්ට් සහ 320 kbps MP3 ආකෘති සියල්ල ලැබේ.',
          tip: 'YouTube/Browser වලින් කෙලින්ම Share කළත් ස්වයංක්‍රීයව extract වේ!',
        ),
        TourStepItem(
          targetKey: navDownloadsKey,
          icon: Icons.download_rounded,
          accent: AppTheme.emerald,
          title: '2. බාගත කිරීම්, කාලසටහන් සහ Private Vault',
          description:
              'Pause/Resume, ස්වයංක්‍රීය SHA-256 සත්‍යාපනය (Verified), Wi-Fi Beam සහ PIN/Fingerprint ආරක්ෂිත Private Vault මෙතැනින් පාලනය කරන්න.',
          tip: 'බාගත වන ගොනු /Video සහ /Audio ෆෝල්ඩර වලට ස්වයංක්‍රීයව වර්ගීකරණය වේ.',
        ),
        TourStepItem(
          targetKey: navShareKey,
          icon: Icons.radar_rounded,
          accent: AppTheme.cyan,
          title: '3. VeloShare සහ Quick Radar (0 MB දත්ත)',
          description:
              'QR කේතයෙන් හෝ Quick Radar මගින් ඔබේ PC සහ දුරකථනය අතර ගොනු සහ පසුරු පුවරු (Clipboard) අධිවේගයෙන් බෙදාගන්න.',
          tip: 'අංක 6 PIN එකෙන් එක් වරක් Pair කළ පසු යෙදුම විවෘත කළ සැණින් රේඩාර් හි පෙනේ!',
        ),
        TourStepItem(
          targetKey: navWatchlistKey,
          icon: Icons.subscriptions_rounded,
          accent: AppTheme.secondary,
          title: '4. Creator & Playlist Watchlist',
          description:
              'ඔබ කැමති YouTube නාලිකා හෝ ප්ලේලිස්ට් මෙහි එක් කරන්න. අලුත් වීඩියෝ ආව ගමන් NEW දැනුම්දීම් ලැබී එක් ක්ලික් එකකින් බාගත කළ හැක.',
          tip: 'වීඩියෝවක් extract කළ පසු "Follow Creator" මගින්ද එක් කළ හැක.',
        ),
        TourStepItem(
          targetKey: navSettingsKey,
          icon: Icons.tune_rounded,
          accent: AppTheme.amber,
          title: '5. සැකසුම්, Light/Dark තේමා සහ භාෂාව',
          description:
              'Light/Dark mode, ඉංග්‍රීසි/සිංහල/දෙමළ භාෂා, බාගත ෆෝල්ඩර, වේග සීමා සහ Browser Extension ආරක්ෂාව මෙතැනින් වෙනස් කරන්න.',
          tip: isWin
              ? 'Window එක Close (X) කළත් System Tray හි පසුබිමෙන් බාගත කිරීම් දිගටම ක්‍රියාත්මක වේ!'
              : 'ඕනෑම වේලාවක භාෂාව සහ තේමාව මෙතැනින් මාරු කළ හැක.',
        ),
      ];
    }

    if (lang == AppLanguage.ta) {
      return [
        TourStepItem(
          targetKey: extractDockKey,
          icon: Icons.auto_awesome_rounded,
          accent: AppTheme.primary,
          targetTab: 0,
          title: '1. வீடியோ அல்லது MP3 இணைப்பை ஒட்டவும்',
          description:
              'YouTube, Facebook, Instagram அல்லது பிற தள இணைப்பை இங்கே ஒட்டி Extract அழுத்தவும். 4K வீடியோ, பிளேலிஸ்ட் & 320 kbps MP3 கிடைக்கும்.',
          tip: 'பிற செயலிகளிலிருந்து நேரடியாக Share செய்தாலும் தானாகப் பிரித்தெடுக்கும்!',
        ),
        TourStepItem(
          targetKey: navDownloadsKey,
          icon: Icons.download_rounded,
          accent: AppTheme.emerald,
          title: '2. பதிவிறக்க மையம் & Private Vault',
          description:
              'Pause/Resume, நேரமிடல், SHA-256 Verified சரிபார்ப்பு, Wi-Fi Beam மற்றும் PIN/Fingerprint Private Vault ஆகியவற்றை இங்கே கட்டுப்படுத்தவும்.',
          tip: 'கோப்புகள் /Video மற்றும் /Audio கோப்புறைகளில் தானாக சேமிக்கப்படும்.',
        ),
        TourStepItem(
          targetKey: navShareKey,
          icon: Icons.radar_rounded,
          accent: AppTheme.cyan,
          title: '3. VeloShare & குவிக் ரேடார் (0 MB தரவு)',
          description:
              'QR பகிர்வு அல்லது Quick Radar மூலம் PC மற்றும் தொலைபேசி இடையே கோப்புகளையும் கிளிப்போர்டையும் அதிவேகமாகப் பகிரவும்.',
          tip: '6-இலக்க PIN மூலம் ஒருமுறை இணைத்தால் போதும் — செயலி திறந்ததும் ரேடாரில் தோன்றும்!',
        ),
        TourStepItem(
          targetKey: navWatchlistKey,
          icon: Icons.subscriptions_rounded,
          accent: AppTheme.secondary,
          title: '4. சேனல் கண்காணிப்பு (Watchlist)',
          description:
              'விருப்பமான YouTube சேனல்கள் & பிளேலிஸ்ட்களைப் பின்தொடர்ந்து புதிய வீடியோக்களை ஒரே தட்டலில் பதிவிறக்கவும்.',
          tip: 'புதிய பதிவேற்றங்களுக்கு தானாக NEW அறிவிப்பு கிடைக்கும்.',
        ),
        TourStepItem(
          targetKey: navSettingsKey,
          icon: Icons.tune_rounded,
          accent: AppTheme.amber,
          title: '5. அமைப்புகள், ஒளி/இருள் தீம் & மொழி',
          description:
              'Light/Dark தீம், ஆங்கிலம்/சிங்களம்/தமிழ் மொழி, சேமிப்பு கோப்புறை மற்றும் பாதுகாப்பு அமைப்புகளை இங்கே மாற்றவும்.',
          tip: isWin
              ? 'சாளரத்தை மூடினாலும் (X) System Tray-இல் பின்னணியில் பதிவிறக்கங்கள் தொடரும்!'
              : 'எப்போது வேண்டுமானாலும் மொழி & தீமை மாற்றலாம்.',
        ),
      ];
    }

    // Default: English
    return [
      TourStepItem(
        targetKey: extractDockKey,
        icon: Icons.auto_awesome_rounded,
        accent: AppTheme.primary,
        targetTab: 0,
        title: '1. Paste Any Video, Playlist or MP3 Link',
        description:
            'Paste any YouTube, Facebook, Instagram, or web link here and tap Extract to unlock 4K video, batch playlists, and 320 kbps studio MP3 — 100% on-device.',
        tip: 'Tip: You can also use Browser Sniff (HD) or Scan QR right inside this dock.',
      ),
      TourStepItem(
        targetKey: navDownloadsKey,
        icon: Icons.download_rounded,
        accent: AppTheme.emerald,
        title: '2. Download Center, Scheduler & Private Vault',
        description:
            'Track live speed & ETA, Pause/Resume anytime, verify every file with automatic SHA-256 hashing, beam files over Wi-Fi, or hide private media in your PIN/Biometric Vault.',
        tip: 'Files are auto-sorted into /Video and /Audio folders inside your Download folder.',
      ),
      TourStepItem(
        targetKey: navShareKey,
        icon: Icons.radar_rounded,
        accent: AppTheme.cyan,
        title: '3. VeloShare & Auto-Live Quick Radar',
        description:
            'Send any files or clipboard text between PC & Phone with zero internet data via QR Share or Quick Radar — with resumable transfers & live received file previews.',
        tip: 'Pair once with a 6-digit PIN; paired devices appear automatically whenever VeloGrab is open.',
      ),
      TourStepItem(
        targetKey: navWatchlistKey,
        icon: Icons.subscriptions_rounded,
        accent: AppTheme.secondary,
        title: '4. Creator & Playlist Watchlist',
        description:
            'Follow your favorite YouTube channels and playlists to automatically detect new uploads with glowing NEW badges and 1-tap Quick Grab downloads.',
        tip: 'You can also tap "Follow Creator" right after extracting any video.',
      ),
      TourStepItem(
        targetKey: navSettingsKey,
        icon: Icons.tune_rounded,
        accent: AppTheme.amber,
        title: '5. Themes, Languages & Background Mode',
        description:
            'Switch between Dark & Light mode, change language (English, Sinhala, Tamil), configure download folders, speed limits, and hardened Browser Extension security.',
        tip: isWin
            ? 'Closing the window (X) minimizes VeloGrab to the Windows System Tray so downloads keep running in the background!'
            : 'Customize your accent color, download folder, and privacy auto-lock anytime.',
      ),
    ];
  }

  @override
  State<VeloSpotlightTour> createState() => _VeloSpotlightTourState();
}

class _VeloSpotlightTourState extends State<VeloSpotlightTour> with TickerProviderStateMixin {
  int _index = 0;
  Rect? _fromRect;
  Rect? _toRect;

  late final AnimationController _morphCtrl;
  late final Animation<double> _morphCurve;
  late final AnimationController _pulseCtrl;
  late final AnimationController _cardFadeCtrl;

  @override
  void initState() {
    super.initState();
    _morphCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _morphCurve = CurvedAnimation(parent: _morphCtrl, curve: Curves.easeInOutCubic);

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _cardFadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) => _measureStep(0, animate: false));
  }

  @override
  void dispose() {
    _morphCtrl.dispose();
    _pulseCtrl.dispose();
    _cardFadeCtrl.dispose();
    super.dispose();
  }

  Rect? _findRectForKey(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final offset = box.localToGlobal(Offset.zero);
    return (offset & box.size).inflate(6);
  }

  void _measureStep(int stepIdx, {bool animate = true}) {
    if (!mounted || stepIdx < 0 || stepIdx >= widget.steps.length) return;
    final step = widget.steps[stepIdx];
    if (step.targetTab != null) {
      widget.onSwitchTab?.call(step.targetTab!);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final screen = MediaQuery.of(context).size;
      final measured = _findRectForKey(step.targetKey) ??
          Rect.fromCenter(
            center: Offset(screen.width / 2, screen.height * 0.35),
            width: math.min(screen.width - 48, 320),
            height: 72,
          );
      setState(() {
        _fromRect = animate ? (_toRect ?? measured) : measured;
        _toRect = measured;
        _index = stepIdx;
      });
      if (animate) {
        _morphCtrl.forward(from: 0);
      } else {
        _morphCtrl.value = 1.0;
      }
      _cardFadeCtrl.forward(from: 0);
    });
  }

  void _next() {
    if (_index + 1 >= widget.steps.length) {
      widget.onFinish();
      return;
    }
    _measureStep(_index + 1);
  }

  void _prev() {
    if (_index <= 0) return;
    _measureStep(_index - 1);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    final step = widget.steps[_index];
    final isLast = _index == widget.steps.length - 1;
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Material(
      color: Colors.transparent,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: Listenable.merge([_morphCtrl, _pulseCtrl]),
          builder: (context, _) {
            final currentRect = Rect.lerp(
                  _fromRect ?? _toRect ?? Rect.zero,
                  _toRect ?? Rect.zero,
                  _morphCurve.value,
                ) ??
                Rect.zero;

            // Compute smart placement for the tooltip card + pointing arrow
            final cardMaxWidth = math.min(screen.width - 32, 410.0);
            final bool targetIsLeftSidebar =
                screen.width >= 760 && currentRect.right < 260 && currentRect.width < 240;
            final bool placeBelow =
                !targetIsLeftSidebar && (currentRect.bottom + 275 < screen.height);

            double cardLeft;
            double cardTop;
            Offset arrowStart;
            Offset arrowTip;

            if (targetIsLeftSidebar) {
              // Desktop sidebar nav item -> place tooltip cleanly to the RIGHT with arrow pointing LEFT!
              cardLeft = (currentRect.right + 44).clamp(16.0, screen.width - cardMaxWidth - 16);
              cardTop = (currentRect.center.dy - 115).clamp(28.0, screen.height - 285);
              final bob = (_pulseCtrl.value - 0.5) * 8.0;
              arrowStart = Offset(cardLeft - 4 + bob, currentRect.center.dy.clamp(cardTop + 26, cardTop + 190));
              arrowTip = Offset(currentRect.right + 8 + bob * 0.4, currentRect.center.dy);
            } else if (placeBelow) {
              // Target near top (e.g. URL Extract Dock) -> place tooltip BELOW with arrow pointing UP!
              cardLeft = (currentRect.center.dx - cardMaxWidth / 2)
                  .clamp(16.0, screen.width - cardMaxWidth - 16);
              cardTop = (currentRect.bottom + 42).clamp(24.0, screen.height - 280);
              final bob = (_pulseCtrl.value - 0.5) * 8.0;
              final ax = currentRect.center.dx.clamp(cardLeft + 34, cardLeft + cardMaxWidth - 34);
              arrowStart = Offset(ax, cardTop - 4 + bob);
              arrowTip = Offset(ax, currentRect.bottom + 8 + bob * 0.4);
            } else {
              // Target near bottom (e.g. Mobile floating nav bar) -> place tooltip ABOVE with arrow pointing DOWN!
              cardLeft = (currentRect.center.dx - cardMaxWidth / 2)
                  .clamp(16.0, screen.width - cardMaxWidth - 16);
              const approxCardH = 248.0;
              cardTop = (currentRect.top - approxCardH - 42).clamp(28.0, screen.height - approxCardH - 24);
              final bob = (_pulseCtrl.value - 0.5) * 8.0;
              final ax = currentRect.center.dx.clamp(cardLeft + 34, cardLeft + cardMaxWidth - 34);
              arrowStart = Offset(ax, cardTop + approxCardH + 2 + bob);
              arrowTip = Offset(ax, currentRect.top - 8 + bob * 0.4);
            }

            return Stack(
              fit: StackFit.expand,
              children: [
                // 1. Dimmed Spotlight Cutout + Glowing Highlight Box + Animated Neon Arrow
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _next,
                  child: CustomPaint(
                    painter: _SpotlightOverlayPainter(
                      highlightRect: currentRect,
                      accent: step.accent,
                      pulse: _pulseCtrl.value,
                      arrowStart: arrowStart,
                      arrowTip: arrowTip,
                    ),
                  ),
                ),

                // 2. Animated Glassmorphic Walkthrough Tooltip Card
                Positioned(
                  left: cardLeft,
                  top: cardTop,
                  width: cardMaxWidth,
                  child: FadeTransition(
                    opacity: CurvedAnimation(parent: _cardFadeCtrl, curve: Curves.easeOut),
                    child: Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: dark
                              ? [
                                  const Color(0xFF131D3A).withValues(alpha: 0.97),
                                  const Color(0xFF0A1023).withValues(alpha: 0.98),
                                ]
                              : [
                                  const Color(0xFFFFFFFF),
                                  const Color(0xFFF6F9FF),
                                ],
                        ),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: step.accent.withValues(alpha: 0.65), width: 1.4),
                        boxShadow: [
                          BoxShadow(
                            color: step.accent.withValues(alpha: 0.28),
                            blurRadius: 28,
                            offset: const Offset(0, 10),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(alpha: dark ? 0.55 : 0.20),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: step.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(step.icon, color: step.accent, size: 21),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  step.title,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w900,
                                    color: dark ? const Color(0xFFF8FAFC) : const Color(0xFF0F172A),
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: step.accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(
                                  '${_index + 1}/${widget.steps.length}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    color: step.accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            step.description,
                            style: TextStyle(
                              fontSize: 12.6,
                              height: 1.45,
                              color: dark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: step.accent.withValues(alpha: dark ? 0.11 : 0.08),
                              borderRadius: BorderRadius.circular(11),
                              border: Border.all(color: step.accent.withValues(alpha: 0.25)),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.tips_and_updates_rounded, size: 14, color: step.accent),
                                const SizedBox(width: 7),
                                Expanded(
                                  child: Text(
                                    step.tip,
                                    style: TextStyle(
                                      fontSize: 11.4,
                                      height: 1.35,
                                      fontWeight: FontWeight.w600,
                                      color: dark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              // Animated Step Dots
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: List.generate(widget.steps.length, (i) {
                                  final active = i == _index;
                                  return AnimatedContainer(
                                    duration: const Duration(milliseconds: 220),
                                    margin: const EdgeInsets.only(right: 5),
                                    width: active ? 18 : 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: active
                                          ? step.accent
                                          : (dark
                                              ? Colors.white.withValues(alpha: 0.22)
                                              : Colors.black.withValues(alpha: 0.16)),
                                      borderRadius: BorderRadius.circular(99),
                                    ),
                                  );
                                }),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: widget.onFinish,
                                child: Text(
                                  'Skip',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                  ),
                                ),
                              ),
                              if (_index > 0) ...[
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: _prev,
                                  child: const Text('Back', style: TextStyle(fontSize: 12.5)),
                                ),
                                const SizedBox(width: 8),
                              ],
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: step.accent,
                                  foregroundColor: step.accent == AppTheme.cyan ||
                                          step.accent == AppTheme.emerald ||
                                          step.accent == AppTheme.amber
                                      ? Colors.black
                                      : Colors.white,
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                                  minimumSize: Size.zero,
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                onPressed: _next,
                                icon: Icon(
                                  isLast ? Icons.check_rounded : Icons.arrow_forward_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  isLast ? 'Start' : 'Next',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w900),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _SpotlightOverlayPainter extends CustomPainter {
  final Rect highlightRect;
  final Color accent;
  final double pulse;
  final Offset arrowStart;
  final Offset arrowTip;

  _SpotlightOverlayPainter({
    required this.highlightRect,
    required this.accent,
    required this.pulse,
    required this.arrowStart,
    required this.arrowTip,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Darkened backdrop with a real punched-out rounded hole around the target widget
    final fullPath = Path()..addRect(Offset.zero & size);
    final holeRRect = RRect.fromRectAndRadius(highlightRect, const Radius.circular(18));
    final holePath = Path()..addRRect(holeRRect);
    final combined = Path.combine(PathOperation.difference, fullPath, holePath);

    canvas.drawPath(
      combined,
      Paint()..color = const Color(0xFF030712).withValues(alpha: 0.76),
    );

    if (highlightRect.width <= 0 || highlightRect.height <= 0) return;

    // 2. Pulsing outer halo around the highlighted target box
    final glowInflate = 2.0 + pulse * 5.0;
    final glowRect = RRect.fromRectAndRadius(
      highlightRect.inflate(glowInflate),
      const Radius.circular(21),
    );
    canvas.drawRRect(
      glowRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..color = accent.withValues(alpha: 0.35 + (1 - pulse) * 0.35),
    );

    // Crisp bright inner border around target box
    canvas.drawRRect(
      holeRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = accent,
    );

    // 3. Animated glowing neon arrow pointing from the guide card to the target box
    final dx = arrowTip.dx - arrowStart.dx;
    final dy = arrowTip.dy - arrowStart.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist > 10) {
      final linePaint = Paint()
        ..color = accent
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      canvas.drawLine(arrowStart, arrowTip, linePaint);

      final angle = math.atan2(dy, dx);
      const headLen = 11.5;
      const spread = 0.52;
      final p1 = Offset(
        arrowTip.dx - headLen * math.cos(angle - spread),
        arrowTip.dy - headLen * math.sin(angle - spread),
      );
      final p2 = Offset(
        arrowTip.dx - headLen * math.cos(angle + spread),
        arrowTip.dy - headLen * math.sin(angle + spread),
      );
      final headPath = Path()
        ..moveTo(arrowTip.dx, arrowTip.dy)
        ..lineTo(p1.dx, p1.dy)
        ..moveTo(arrowTip.dx, arrowTip.dy)
        ..lineTo(p2.dx, p2.dy);
      canvas.drawPath(headPath, linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SpotlightOverlayPainter old) =>
      old.highlightRect != highlightRect ||
      old.accent != accent ||
      old.pulse != pulse ||
      old.arrowStart != arrowStart ||
      old.arrowTip != arrowTip;
}
