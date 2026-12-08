import 'package:flutter/material.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';
import 'downloader_view.dart';
import 'downloads_view.dart';
import 'settings_view.dart';

class HomeShell extends StatefulWidget {
  final AppController controller;

  const HomeShell({super.key, required this.controller});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final activeCount = widget.controller.activeDownloadCount;
        final isWide = MediaQuery.of(context).size.width >= 760;

        final pages = [
          DownloaderView(
            controller: widget.controller,
            onNavigateToDownloads: () => setState(() => _selectedIndex = 1),
          ),
          DownloadsView(controller: widget.controller),
          SettingsView(controller: widget.controller),
        ];

        Widget downloadsIcon({bool selected = false}) {
          final icon = Icon(selected ? Icons.download_done_rounded : Icons.download_rounded);
          if (activeCount == 0) return icon;
          return Badge.count(
            count: activeCount,
            backgroundColor: AppTheme.emerald,
            child: icon,
          );
        }

        final pageBody = AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          child: KeyedSubtree(
            key: ValueKey(_selectedIndex),
            child: pages[_selectedIndex],
          ),
        );

        if (isWide) {
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                  labelType: NavigationRailLabelType.all,
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 18),
                    child: Column(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: AppTheme.primary.withValues(alpha: 0.35),
                                blurRadius: 14,
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.asset('assets/logo.png', fit: BoxFit.cover),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'VeloGrab',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFA5B4FC),
                            letterSpacing: 0.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  destinations: [
                    const NavigationRailDestination(
                      icon: Icon(Icons.explore_outlined),
                      selectedIcon: Icon(Icons.explore_rounded),
                      label: Text('Extract'),
                    ),
                    NavigationRailDestination(
                      icon: downloadsIcon(),
                      selectedIcon: downloadsIcon(selected: true),
                      label: const Text('Downloads'),
                    ),
                    const NavigationRailDestination(
                      icon: Icon(Icons.tune_outlined),
                      selectedIcon: Icon(Icons.tune_rounded),
                      label: Text('Settings'),
                    ),
                  ],
                ),
                const VerticalDivider(width: 1, color: AppTheme.border),
                Expanded(child: pageBody),
              ],
            ),
          );
        }

        return Scaffold(
          body: SafeArea(child: pageBody),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (i) => setState(() => _selectedIndex = i),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.explore_outlined),
                selectedIcon: Icon(Icons.explore_rounded),
                label: 'Extract',
              ),
              NavigationDestination(
                icon: downloadsIcon(),
                selectedIcon: downloadsIcon(selected: true),
                label: 'Downloads',
              ),
              const NavigationDestination(
                icon: Icon(Icons.tune_outlined),
                selectedIcon: Icon(Icons.tune_rounded),
                label: 'Settings',
              ),
            ],
          ),
        );
      },
    );
  }
}
