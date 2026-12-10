import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../models/media_info.dart';
import '../services/format_parser.dart';
import '../state/app_controller.dart';
import 'about_view.dart';
import 'app_theme.dart';
import 'downloader_view.dart';
import 'downloads_view.dart';
import 'settings_view.dart';
import 'share_view.dart';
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
  StreamSubscription<DownloadTask>? _completedSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lastSeenSharedVersion = widget.controller.sharedUrlVersion;
    _lastSeenDownloadsNavVersion = widget.controller.navigateToDownloadsVersion;
    _lastSeenShareNavVersion = widget.controller.navigateToShareVersion;
    widget.controller.addListener(_onControllerChanged);
    _completedSub = widget.controller.completedStream.listen(_onDownloadCompleted);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      widget.controller.lockVault();
    }
  }

  void _onDownloadCompleted(DownloadTask task) {
    if (!mounted) return;
    final sizeText = task.fileSize > 0 ? ' • ${formatFileSize(task.fileSize)}' : '';
    final isPrivate = task.isPrivate;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isPrivate ? const Color(0xFF19102B) : const Color(0xFF0B1F1C),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: (isPrivate ? const Color(0xFFA855F7) : AppTheme.emerald).withValues(alpha: 0.45),
          ),
        ),
        duration: const Duration(seconds: 5),
        content: Row(
          children: [
            Icon(
              isPrivate ? Icons.shield_rounded : Icons.check_circle_rounded,
              color: isPrivate ? const Color(0xFFA855F7) : AppTheme.emerald,
              size: 22,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isPrivate ? 'Private Download Completed' : 'Download Completed',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                      color: isPrivate ? const Color(0xFFD8B4FE) : AppTheme.emerald,
                    ),
                  ),
                  Text(
                    isPrivate ? '1 private file saved to Vault$sizeText' : '${task.title}$sizeText',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Colors.white),
                  ),
                ],
              ),
            ),
          ],
        ),
        action: SnackBarAction(
          label: 'Downloads',
          textColor: AppTheme.cyan,
          onPressed: () {
            if (mounted) setState(() => _selectedIndex = 1);
          },
        ),
      ),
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
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
          ),
          DownloadsView(controller: widget.controller),
          ShareView(controller: widget.controller),
          WatchlistView(
            controller: widget.controller,
            onNavigateToDownloads: () => _selectTab(1),
          ),
          SettingsView(controller: widget.controller),
          AboutView(controller: widget.controller),
        ];

        final pageBody = IndexedStack(
          index: _selectedIndex,
          children: pages,
        );

        if (isWide) {
          return Scaffold(
            body: AmbientBackdrop(
              child: Row(
                children: [
                  // Modern translucent frosted desktop sidebar
                  Container(
                    width: 210,
                    decoration: BoxDecoration(
                      color: AppTheme.surface.withValues(alpha: 0.72),
                      border: Border(
                        right: BorderSide(color: Colors.white.withValues(alpha: 0.07)),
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
                                      const Text(
                                        'Media Studio',
                                        style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 28),
                            _SidebarNavItem(
                              icon: Icons.auto_awesome_rounded,
                              label: 'Extract',
                              selected: _selectedIndex == 0,
                              onTap: () => _selectTab(0),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.download_rounded,
                              label: 'Downloads',
                              badgeCount: activeCount,
                              selected: _selectedIndex == 1,
                              onTap: () => _selectTab(1),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.swap_horiz_rounded,
                              label: 'VeloShare',
                              badgeCount: shareBadgeCount,
                              selected: _selectedIndex == 2,
                              onTap: () => _selectTab(2),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.subscriptions_rounded,
                              label: 'Watchlist',
                              badgeCount: watchlistNewCount,
                              selected: _selectedIndex == 3,
                              onTap: () => _selectTab(3),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.tune_rounded,
                              label: 'Settings',
                              selected: _selectedIndex == 4,
                              onTap: () => _selectTab(4),
                            ),
                            const SizedBox(height: 6),
                            _SidebarNavItem(
                              icon: Icons.info_outline_rounded,
                              label: 'About',
                              badgeCount: hasAppUpdate ? 1 : 0,
                              selected: _selectedIndex == 5,
                              onTap: () => _selectTab(5),
                            ),
                            const Spacer(),
                            InkWell(
                              onTap: () => _selectTab(5),
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.04),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                                ),
                                child: const Row(
                                  children: [
                                    Icon(Icons.verified_rounded, size: 16, color: AppTheme.cyan),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        '${AppMeta.appName} v${AppMeta.appVersion}',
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
                          ],
                        ),
                      ),
                    ),
                  ),
                  Expanded(child: pageBody),
                ],
              ),
            ),
          );
        }

        // Modern floating frosted glass pill bottom bar for Mobile
        return Scaffold(
          extendBody: true,
          body: AmbientBackdrop(
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 78),
                child: pageBody,
              ),
            ),
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(26),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: Container(
                    height: 64,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppTheme.surface.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.45),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _FloatingNavPill(
                            icon: Icons.auto_awesome_rounded,
                            label: 'Extract',
                            selected: _selectedIndex == 0,
                            onTap: () => _selectTab(0),
                          ),
                        ),
                        Expanded(
                          child: _FloatingNavPill(
                            icon: Icons.download_rounded,
                            label: 'Down',
                            badgeCount: activeCount,
                            selected: _selectedIndex == 1,
                            onTap: () => _selectTab(1),
                          ),
                        ),
                        Expanded(
                          child: _FloatingNavPill(
                            icon: Icons.swap_horiz_rounded,
                            label: 'Share',
                            badgeCount: shareBadgeCount,
                            selected: _selectedIndex == 2,
                            onTap: () => _selectTab(2),
                          ),
                        ),
                        Expanded(
                          child: _FloatingNavPill(
                            icon: Icons.subscriptions_rounded,
                            label: 'Watch',
                            badgeCount: watchlistNewCount,
                            selected: _selectedIndex == 3,
                            onTap: () => _selectTab(3),
                          ),
                        ),
                        Expanded(
                          child: _FloatingNavPill(
                            icon: Icons.tune_rounded,
                            label: 'Settings',
                            selected: _selectedIndex == 4,
                            onTap: () => _selectTab(4),
                          ),
                        ),
                        Expanded(
                          child: _FloatingNavPill(
                            icon: Icons.info_outline_rounded,
                            label: 'About',
                            badgeCount: hasAppUpdate ? 1 : 0,
                            selected: _selectedIndex == 5,
                            onTap: () => _selectTab(5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
        decoration: BoxDecoration(
          gradient: selected ? AppTheme.primaryGradient : null,
          borderRadius: BorderRadius.circular(20),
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
                        child: Icon(icon, size: 20, color: selected ? Colors.white : AppTheme.textSecondary),
                      )
                    : Icon(icon, size: 20, color: selected ? Colors.white : AppTheme.textSecondary),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? Colors.white : AppTheme.textSecondary,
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
