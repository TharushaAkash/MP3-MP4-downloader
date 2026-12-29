import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../l10n/app_strings.dart';
import '../models/media_info.dart';
import '../services/desktop_tray.dart';
import '../services/format_parser.dart';
import '../services/quick_radar_service.dart';
import '../state/app_controller.dart';
import 'about_view.dart';
import 'app_theme.dart';
import 'downloader_view.dart';
import 'downloads_view.dart';
import 'onboarding_tour.dart';
import 'pro_upgrade_dialog.dart';
import 'quick_radar_widget.dart';
import 'settings_view.dart';
import 'share_view.dart';
import 'velo_toast.dart';
import 'watchlist_view.dart';

class HomeShell extends StatefulWidget {
  final AppController controller;

  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  int _lastSeenSharedVersion = 0;
  int _lastSeenDownloadsNavVersion = 0;
  int _lastSeenShareNavVersion = 0;
  int _lastTrayActiveCount = -1;
  bool _showOnboardingTour = false;
  bool _onboardingAutoChecked = false;
  StreamSubscription<DownloadTask>? _completedSub;

  // Spotlight Tour target anchors inside every page
  final TourAnchors _tourAnchors = TourAnchors();
  List<TourStepItem> _activeTourSteps = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastSeenSharedVersion = widget.controller.sharedUrlVersion;
    _lastSeenDownloadsNavVersion = widget.controller.navigateToDownloadsVersion;
    _lastSeenShareNavVersion = widget.controller.navigateToShareVersion;
    widget.controller.addListener(_onControllerChanged);
    _completedSub = widget.controller.completedStream.listen(_onDownloadCompleted);
    _attachGlobalRadarHandlers();
    DesktopTrayService.init(onNavigate: (tab) {
      if (mounted) _selectTab(tab);
    });
    _maybeLaunchFirstTimeGuide();
  }

  void _maybeLaunchFirstTimeGuide() {
    if (_onboardingAutoChecked) return;
    if (!widget.controller.prefsLoaded) return;
    _onboardingAutoChecked = true;
    if (!widget.controller.onboardingCompleted) {
      Future<void>.delayed(const Duration(milliseconds: 550), () {
        if (mounted && !widget.controller.onboardingCompleted) {
          _startFullGuide();
        }
      });
    }
  }

  void _startFullGuide() {
    final steps = VeloSpotlightTour.buildFullSteps(_tourAnchors);
    setState(() {
      _selectedIndex = steps.first.targetTab;
      _activeTourSteps = steps;
      _showOnboardingTour = true;
    });
  }

  void _startPageGuide(int tabIndex) {
    final steps = VeloSpotlightTour.buildPageSteps(_tourAnchors, tabIndex);
    setState(() {
      _selectedIndex = steps.first.targetTab;
      _activeTourSteps = steps;
      _showOnboardingTour = true;
    });
  }

  void _finishGuide() {
    setState(() {
      _showOnboardingTour = false;
      _activeTourSteps = const [];
    });
    unawaited(widget.controller.markOnboardingCompleted());
  }

  void _attachGlobalRadarHandlers() {
    widget.controller.attachRadarUiCallbacks(
      onWifiPairRequest: (req) async {
        if (!mounted) {
          return const QuickRadarPairDecision(accepted: false, reason: 'App not ready');
        }
        final enteredPin = await showReceiverPinEntryDialog(
          context,
          requesterName: req.requesterName,
          requesterPlatform: req.requesterPlatform,
          transport: req.transport,
          verifyPin: (typed) {
            if (req.pinHash.startsWith('PREFIX:')) {
              final prefix = req.pinHash.substring('PREFIX:'.length);
              return QuickRadarLanService.hashPairingPin(typed, req.nonce).startsWith(prefix);
            }
            return QuickRadarLanService.verifyPairingPin(typed, req.nonce, req.pinHash);
          },
        );
        if (enteredPin == null) {
          return const QuickRadarPairDecision(accepted: false, reason: 'Incorrect PIN or declined');
        }
        final secret = QuickRadarLanService.generateSharedSecret();
        final paired = TrustedRadarDevice(
          deviceId: req.requesterId,
          name: req.requesterName,
          platform: req.requesterPlatform,
          sharedSecret: secret,
          btAddress: req.requesterBtAddress,
          pairedAt: DateTime.now(),
        );
        await widget.controller.saveTrustedRadarDevice(paired);
        if (mounted) {
          VeloToast.success(
            context,
            'Paired with ${req.requesterName}',
            subtitle: 'Now visible automatically on Quick Radar',
          );
        }
        return QuickRadarPairDecision(
          accepted: true,
          pairedDevice: paired,
          sharedSecret: secret,
        );
      },
      onIncomingOffer: (offer) async {
        if (!mounted) return false;
        return showIncomingQuickOfferDialog(context, offer: offer);
      },
      onToast: (title, subtitle, {bool isError = false}) {
        if (!mounted) return;
        if (isError) {
          VeloToast.error(context, title, subtitle: subtitle);
        } else {
          VeloToast.success(context, title, subtitle: subtitle);
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      widget.controller.lockVault();
      unawaited(widget.controller.setAppForeground(false));
    } else if (state == AppLifecycleState.resumed) {
      unawaited(widget.controller.setAppForeground(true));
    }
  }

  void _onDownloadCompleted(DownloadTask task) {
    if (!mounted) return;
    final sizeText = task.fileSize > 0 ? ' • ${formatFileSize(task.fileSize)}' : '';
    final isSensitive = AppController.isSensitiveTask(task);
    VeloToast.success(
      context,
      isSensitive ? 'Protected Download Completed' : 'Download Completed',
      subtitle: isSensitive ? '1 protected file saved$sizeText' : '${task.title}$sizeText',
    );
  }

  void _selectTab(int idx) {
    if (_selectedIndex == idx) return;
    setState(() => _selectedIndex = idx);
    widget.controller.onTabChanged(idx);
  }

  void _onControllerChanged() {
    if (widget.controller.sharedUrlVersion != _lastSeenSharedVersion) {
      _lastSeenSharedVersion = widget.controller.sharedUrlVersion;
      if (_selectedIndex != 0 && mounted) {
        _selectTab(0);
      }
    }
    if (widget.controller.navigateToDownloadsVersion != _lastSeenDownloadsNavVersion) {
      _lastSeenDownloadsNavVersion = widget.controller.navigateToDownloadsVersion;
      if (_selectedIndex != 1 && mounted) {
        _selectTab(1);
      }
    }
    if (widget.controller.navigateToShareVersion != _lastSeenShareNavVersion) {
      _lastSeenShareNavVersion = widget.controller.navigateToShareVersion;
      if (_selectedIndex != 2 && mounted) {
        _selectTab(2);
      }
    }
    _maybeLaunchFirstTimeGuide();
    final activeNow = widget.controller.activeDownloads.length;
    if (activeNow != _lastTrayActiveCount) {
      _lastTrayActiveCount = activeNow;
      unawaited(DesktopTrayService.updateTooltip(
        activeNow > 0
            ? 'VeloGrab — $activeNow active download${activeNow == 1 ? '' : 's'}'
            : 'VeloGrab — Running in Background',
      ));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.detachRadarUiCallbacks();
    _completedSub?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final activeCount = widget.controller.activeDownloadCount;
        final shareBadgeCount = widget.controller.stagedShareFiles.length;
        final watchlistNewCount = widget.controller.totalNewWatchlistCount;
        final hasAppUpdate = widget.controller.appUpdateInfo?.hasUpdate == true;
        final isWide = MediaQuery.of(context).size.width >= 760;

        final pages = [
          DownloaderView(
            controller: widget.controller,
            onNavigateToDownloads: () => _selectTab(1),
            extractDockKey: _tourAnchors.extractDockKey,
          ),
          DownloadsView(
            controller: widget.controller,
            tourAnchors: _tourAnchors,
          ),
          ShareView(
            controller: widget.controller,
            tourAnchors: _tourAnchors,
          ),
          WatchlistView(
            controller: widget.controller,
            onNavigateToDownloads: () => _selectTab(1),
            tourAnchors: _tourAnchors,
          ),
          SettingsView(
            controller: widget.controller,
            tourAnchors: _tourAnchors,
            onReplayPageGuide: () => _startPageGuide(4),
            onReplayFullGuide: _startFullGuide,
          ),
          AboutView(controller: widget.controller),
        ];

        final pageBody = IndexedStack(
          index: _selectedIndex,
          children: pages,
        );

        Widget wrapWithTour(Widget scaffold) {
          if (!_showOnboardingTour || _activeTourSteps.isEmpty) return scaffold;
          return Stack(
            fit: StackFit.expand,
            children: [
              scaffold,
              VeloSpotlightTour(
                steps: _activeTourSteps,
                onSwitchTab: _selectTab,
                onFinish: _finishGuide,
              ),
            ],
          );
        }

        if (isWide) {
          return wrapWithTour(Scaffold(
            body: AmbientBackdrop(
              child: Row(
                children: [
                  // Modern translucent frosted desktop sidebar
                  Container(
                    width: 210,
                    decoration: BoxDecoration(
                      color: AppTheme.surface.withValues(alpha: AppTheme.isDark ? 0.72 : 0.94),
                      border: Border(
                        right: BorderSide(color: AppTheme.subtleBorder),
                      ),
                    ),
                    child: SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 22, 14, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Brand lockup
                            Row(
                              children: [
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(13),
                                    boxShadow: [
                                      BoxShadow(
                                        color: AppTheme.primary.withValues(alpha: 0.4),
                                        blurRadius: 16,
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(13),
                                    child: Image.asset('assets/logo.png', fit: BoxFit.cover),
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      ShaderMask(
                                        shaderCallback: (b) => AppTheme.brandTextGradient.createShader(b),
                                        child: const Text(
                                          'VeloGrab',
                                          style: TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w900,
                                            color: Colors.white,
                                            letterSpacing: -0.3,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        'Media Studio',
                                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            InkWell(
                              onTap: () => showProUpgradeDialog(context, controller: widget.controller),
                              borderRadius: BorderRadius.circular(12),
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                decoration: BoxDecoration(
                                  color: (widget.controller.hasPaidPro
                                          ? AppTheme.emerald
                                          : (widget.controller.isTrialActive ? AppTheme.cyan : AppTheme.amber))
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: (widget.controller.hasPaidPro
                                            ? AppTheme.emerald
                                            : (widget.controller.isTrialActive ? AppTheme.cyan : AppTheme.amber))
                                        .withValues(alpha: 0.42),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      widget.controller.hasPaidPro
                                          ? Icons.verified_rounded
                                          : Icons.workspace_premium_rounded,
                                      size: 15,
                                      color: widget.controller.hasPaidPro
                                          ? AppTheme.emerald
                                          : (widget.controller.isTrialActive ? AppTheme.cyan : AppTheme.amber),
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        widget.controller.hasPaidPro
                                            ? 'PRO Active'
                                            : (widget.controller.isTrialActive
                                                ? 'Trial • ${widget.controller.trialRemainingText}'
                                                : 'Upgrade to PRO'),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          color: widget.controller.hasPaidPro
                                              ? AppTheme.emerald
                                              : (widget.controller.isTrialActive ? AppTheme.cyan : AppTheme.amber),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            _SidebarNavItem(
                              icon: Icons.auto_awesome_rounded,
                              label: AppStrings.t('nav_extract'),
                              selected: _selectedIndex == 0,
                              onTap: () => _selectTab(0),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.download_rounded,
                              label: AppStrings.t('nav_downloads'),
                              badgeCount: activeCount,
                              selected: _selectedIndex == 1,
                              onTap: () => _selectTab(1),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.swap_horiz_rounded,
                              label: AppStrings.t('nav_share'),
                              badgeCount: shareBadgeCount,
                              selected: _selectedIndex == 2,
                              onTap: () => _selectTab(2),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.subscriptions_rounded,
                              label: AppStrings.t('nav_watchlist'),
                              badgeCount: watchlistNewCount,
                              selected: _selectedIndex == 3,
                              onTap: () => _selectTab(3),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.tune_rounded,
                              label: AppStrings.t('nav_settings'),
                              selected: _selectedIndex == 4,
                              onTap: () => _selectTab(4),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.info_outline_rounded,
                              label: AppStrings.t('nav_about'),
                              badgeCount: hasAppUpdate ? 1 : 0,
                              selected: _selectedIndex == 5,
                              onTap: () => _selectTab(5),
                            ),
                            const Spacer(),
                            Row(
                              children: [
                                Expanded(
                                  child: InkWell(
                                    onTap: () => _selectTab(5),
                                    borderRadius: BorderRadius.circular(14),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      decoration: BoxDecoration(
                                        color: AppTheme.surfaceLight.withValues(alpha: 0.7),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(color: AppTheme.subtleBorder),
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(Icons.verified_rounded, size: 15, color: AppTheme.cyan),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              'v${AppMeta.appVersion}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                                color: AppTheme.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                PopupMenuButton<String>(
                                  tooltip: 'Interactive App Guide',
                                  onSelected: (choice) {
                                    if (choice == 'page') {
                                      _startPageGuide(_selectedIndex);
                                    } else if (choice == 'settings') {
                                      _startPageGuide(4);
                                    } else {
                                      _startFullGuide();
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(
                                      value: 'page',
                                      child: Row(
                                        children: [
                                          Icon(Icons.center_focus_strong_rounded, size: 17),
                                          SizedBox(width: 9),
                                          Text('Guide for This Page'),
                                        ],
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'settings',
                                      child: Row(
                                        children: [
                                          Icon(Icons.tune_rounded, size: 17),
                                          SizedBox(width: 9),
                                          Text('Settings Guide (yt-dlp & Token)'),
                                        ],
                                      ),
                                    ),
                                    PopupMenuItem(
                                      value: 'full',
                                      child: Row(
                                        children: [
                                          Icon(Icons.auto_awesome_rounded, size: 17),
                                          SizedBox(width: 9),
                                          Text('Full App Walkthrough'),
                                        ],
                                      ),
                                    ),
                                  ],
                                  child: Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: AppTheme.surfaceLight.withValues(alpha: 0.7),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(color: AppTheme.subtleBorder),
                                    ),
                                    child: Icon(
                                      Icons.help_outline_rounded,
                                      size: 17,
                                      color: AppTheme.cyan,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Tooltip(
                                  message: AppTheme.isDark ? 'Switch to Light Mode' : 'Switch to Dark Mode',
                                  child: InkWell(
                                    onTap: () => widget.controller.setThemeMode(
                                      AppTheme.isDark ? ThemeMode.light : ThemeMode.dark,
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: AppTheme.surfaceLight.withValues(alpha: 0.7),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(color: AppTheme.subtleBorder),
                                      ),
                                      child: Icon(
                                        AppTheme.isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
                                        size: 17,
                                        color: AppTheme.amber,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: pageBody),
                ],
              ),
            ),
          ));
        }

        // Liquid Glass Floating Capsule Bottom Nav Bar for Android Mobile
        // (automatically switches to a fast zero-blur bar in Lite Performance Mode)
        final isLite = AppTheme.liteMode;
        final isDark = AppTheme.isDark;
        final navItemsRow = Row(
          children: [
            Expanded(
              child: _FloatingNavPill(
                icon: Icons.auto_awesome_rounded,
                label: AppStrings.t('nav_extract'),
                selected: _selectedIndex == 0,
                onTap: () => _selectTab(0),
              ),
            ),
            Expanded(
              child: _FloatingNavPill(
                icon: Icons.download_rounded,
                label: AppStrings.t('nav_downloads'),
                badgeCount: activeCount,
                selected: _selectedIndex == 1,
                onTap: () => _selectTab(1),
              ),
            ),
            Expanded(
              child: _FloatingNavPill(
                icon: Icons.swap_horiz_rounded,
                label: AppStrings.t('nav_share_short'),
                badgeCount: shareBadgeCount,
                selected: _selectedIndex == 2,
                onTap: () => _selectTab(2),
              ),
            ),
            Expanded(
              child: _FloatingNavPill(
                icon: Icons.subscriptions_rounded,
                label: AppStrings.t('nav_watchlist'),
                badgeCount: watchlistNewCount,
                selected: _selectedIndex == 3,
                onTap: () => _selectTab(3),
              ),
            ),
            Expanded(
              child: _FloatingNavPill(
                icon: Icons.tune_rounded,
                label: AppStrings.t('nav_settings'),
                selected: _selectedIndex == 4,
                onTap: () => _selectTab(4),
              ),
            ),
            Expanded(
              child: _FloatingNavPill(
                icon: Icons.info_outline_rounded,
                label: AppStrings.t('nav_about'),
                badgeCount: hasAppUpdate ? 1 : 0,
                selected: _selectedIndex == 5,
                onTap: () => _selectTab(5),
              ),
            ),
          ],
        );

        final liquidCapsule = Container(
          height: 66,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            gradient: isLite
                ? null
                : LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark
                        ? [
                            Colors.white.withValues(alpha: 0.16),
                            const Color(0xFF141B2E).withValues(alpha: 0.42),
                            const Color(0xFF0A0F1D).withValues(alpha: 0.56),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.78),
                            const Color(0xFFF1F5FF).withValues(alpha: 0.62),
                            Colors.white.withValues(alpha: 0.72),
                          ],
                    stops: const [0.0, 0.35, 1.0],
                  ),
            color: isLite
                ? (isDark ? const Color(0xFF10172B) : const Color(0xFFFFFFFF))
                : null,
            border: Border.all(
              color: isDark
                  ? Colors.white.withValues(alpha: isLite ? 0.14 : 0.32)
                  : Colors.white.withValues(alpha: isLite ? 0.85 : 0.92),
              width: isLite ? 1.0 : 1.25,
            ),
            boxShadow: isLite
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.14),
                      blurRadius: 28,
                      offset: const Offset(0, 10),
                    ),
                    BoxShadow(
                      color: AppTheme.accentPrimary.withValues(alpha: isDark ? 0.12 : 0.08),
                      blurRadius: 20,
                      offset: const Offset(0, 4),
                    ),
                  ],
          ),
          child: navItemsRow,
        );

        return wrapWithTour(Scaffold(
          extendBody: true,
          body: AmbientBackdrop(
            child: SafeArea(
              bottom: false,
              child: pageBody,
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: isLite
                    ? liquidCapsule
                    : BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                        child: liquidCapsule,
                      ),
              ),
            ),
          ),
        ));
      },
    );
  }
}

class _SidebarNavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final int badgeCount;
  final bool selected;
  final VoidCallback onTap;

  const _SidebarNavItem({
    required this.icon,
    required this.label,
    this.badgeCount = 0,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          gradient: selected ? AppTheme.primaryGradient : null,
          color: selected ? null : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          boxShadow: selected
              ? [BoxShadow(color: AppTheme.primary.withValues(alpha: 0.35), blurRadius: 14)]
              : null,
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: selected ? Colors.white : AppTheme.textSecondary),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? Colors.white : AppTheme.textSecondary,
                ),
              ),
            ),
            if (badgeCount > 0)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: selected ? Colors.white.withValues(alpha: 0.25) : AppTheme.emerald,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Text(
                  '$badgeCount',
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FloatingNavPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final int badgeCount;
  final bool selected;
  final VoidCallback onTap;

  const _FloatingNavPill({
    required this.icon,
    required this.label,
    this.badgeCount = 0,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = AppTheme.isDark;
    final isLite = AppTheme.liteMode;
    final activeFg = isDark ? AppTheme.accentHighlight : AppTheme.accentPrimary;
    final inactiveFg = isDark ? Colors.white.withValues(alpha: 0.78) : const Color(0xFF475569);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: Duration(milliseconds: isLite ? 80 : 220),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        decoration: BoxDecoration(
          gradient: selected && !isLite
              ? LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? [
                          Colors.white.withValues(alpha: 0.24),
                          Colors.white.withValues(alpha: 0.10),
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.92),
                          AppTheme.accentPrimary.withValues(alpha: 0.14),
                        ],
                )
              : null,
          color: selected && isLite
              ? AppTheme.accentPrimary.withValues(alpha: isDark ? 0.25 : 0.14)
              : null,
          borderRadius: BorderRadius.circular(999),
          border: selected
              ? Border.all(
                  color: isDark
                      ? Colors.white.withValues(alpha: isLite ? 0.20 : 0.34)
                      : AppTheme.accentPrimary.withValues(alpha: 0.32),
                  width: 1.0,
                )
              : null,
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                badgeCount > 0
                    ? Badge.count(
                        count: badgeCount,
                        backgroundColor: AppTheme.emerald,
                        child: Icon(icon, size: 20, color: selected ? activeFg : inactiveFg),
                      )
                    : Icon(icon, size: 20, color: selected ? activeFg : inactiveFg),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? activeFg : inactiveFg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
