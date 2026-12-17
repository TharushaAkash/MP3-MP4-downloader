import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../l10n/app_strings.dart';
import '../models/media_info.dart';
import '../models/watchlist_item.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';
import 'onboarding_tour.dart';
import 'pro_upgrade_dialog.dart';

class WatchlistView extends StatefulWidget {
  final AppController controller;
  final VoidCallback onNavigateToDownloads;
  final TourAnchors? tourAnchors;

  const WatchlistView({
    super.key,
    required this.controller,
    required this.onNavigateToDownloads,
    this.tourAnchors,
  });

  @override
  State<WatchlistView> createState() => _WatchlistViewState();
}

class _WatchlistViewState extends State<WatchlistView> {
  final TextEditingController _urlController = TextEditingController();
  final Set<String> _expandedIds = {};
  int _selectedPresetIndex = 0;

  static const _presets = <MediaFormat>[
    MediaFormat(
      formatId: 'wl_1080',
      formatSelector: 'bestvideo[height<=1080]+bestaudio/best[height<=1080]/best',
      quality: '1080p',
      label: '1080p MP4',
      badge: 'Full HD',
      resolution: '1080p',
      height: 1080,
      fps: null,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: '',
      acodec: '',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: true,
      isHls: false,
      isMp3: false,
    ),
    MediaFormat(
      formatId: 'wl_720',
      formatSelector: 'bestvideo[height<=720]+bestaudio/best[height<=720]/best',
      quality: '720p',
      label: '720p MP4',
      badge: 'HD',
      resolution: '720p',
      height: 720,
      fps: null,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: '',
      acodec: '',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: true,
      isHls: false,
      isMp3: false,
    ),
    MediaFormat(
      formatId: 'wl_mp3_320',
      formatSelector: 'bestaudio/best',
      quality: '320 kbps',
      label: 'MP3 320k',
      badge: 'MP3',
      resolution: '320 kbps',
      height: 0,
      fps: null,
      bitrate: 320,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 320,
    ),
    MediaFormat(
      formatId: 'wl_mp3_192',
      formatSelector: 'bestaudio/best',
      quality: '192 kbps',
      label: 'MP3 192k',
      badge: 'MP3',
      resolution: '192 kbps',
      height: 0,
      fps: null,
      bitrate: 192,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 192,
    ),
  ];

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteUrl() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _urlController.text = text;
    setState(() {});
  }

  Future<void> _handleFollow() async {
    if (!widget.controller.isProActive) {
      await showProUpgradeDialog(
        context,
        controller: widget.controller,
        lockedFeatureName: 'Creator & Playlist Watchlist',
      );
      return;
    }
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    try {
      final item = await widget.controller.addToWatchlist(url);
      if (!mounted) return;
      _urlController.clear();
      setState(() => _expandedIds.add(item.id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Following "${item.title}" (${item.latestVideos.length} recent videos loaded)'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Could not follow: ${e.toString().replaceFirst('Exception: ', '')}'),
        ),
      );
    }
  }

  Future<void> _handleCheckAll() async {
    if (!widget.controller.isProActive) {
      await showProUpgradeDialog(
        context,
        controller: widget.controller,
        lockedFeatureName: 'Creator & Playlist Watchlist',
      );
      return;
    }
    final found = await widget.controller.checkAllWatchlistUpdates();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          found > 0
              ? 'Found $found new upload${found == 1 ? '' : 's'}!'
              : 'All followed creators & playlists are up to date.',
        ),
      ),
    );
  }

  Future<void> _downloadVideos(List<WatchlistVideo> videos, {String? itemId}) async {
    if (videos.isEmpty) return;
    final preset = _presets[_selectedPresetIndex];
    final count = await widget.controller.downloadWatchlistVideos(
      videos,
      preset,
      watchlistItemId: itemId,
    );
    if (!mounted || count == 0) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text('Queued $count video${count == 1 ? '' : 's'} (${preset.label})'),
        action: SnackBarAction(
          label: 'Downloads',
          onPressed: widget.onNavigateToDownloads,
        ),
      ),
    );
  }

  String _formatAgo(DateTime? dt) {
    if (dt == null) return 'Never checked';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final items = c.watchlist;
    final totalNew = c.totalNewWatchlistCount;
    final preset = _presets[_selectedPresetIndex];

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 108),
          children: [
            // Header
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ShaderMask(
                          shaderCallback: (bounds) => AppTheme.brandTextGradient.createShader(bounds),
                          child: Text(
                            AppStrings.t('watchlist_title'),
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.6,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        if (totalNew > 0) ...[
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                            decoration: BoxDecoration(
                              color: AppTheme.emerald.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.5)),
                            ),
                            child: Text(
                              '$totalNew NEW',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.emerald,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Follow YouTube channels & playlists â€” auto-detects new uploads',
                      style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
                if (items.isNotEmpty)
                  FilledButton.icon(
                    onPressed: c.refreshingWatchlist ? null : _handleCheckAll,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.accentPrimary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                    icon: c.refreshingWatchlist
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.refresh_rounded, size: 17),
                    label: Text(
                      c.refreshingWatchlist ? 'Checking...' : 'Check All',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),

            // Follow Input Card
            GlassCard(
              key: widget.tourAnchors?.watchlistFollowCardKey,
              padding: const EdgeInsets.all(16),
              radius: 22,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 520;
                      final input = TextField(
                        controller: _urlController,
                        onChanged: (_) => setState(() {}),
                        onSubmitted: (_) => _handleFollow(),
                        decoration: InputDecoration(
                          hintText: 'Paste YouTube @channel or playlist URL...',
                          prefixIcon: const Icon(Icons.subscriptions_rounded, size: 19),
                          suffixIcon: _urlController.text.isNotEmpty
                              ? IconButton(
                                  onPressed: () {
                                    _urlController.clear();
                                    setState(() {});
                                  },
                                  icon: const Icon(Icons.close_rounded, size: 18),
                                )
                              : TextButton(
                                  onPressed: _pasteUrl,
                                  child: const Text('Paste'),
                                ),
                        ),
                      );
                      final btn = SizedBox(
                        height: 50,
                        child: FilledButton.icon(
                          onPressed: c.refreshingWatchlist || _urlController.text.trim().isEmpty
                              ? null
                              : _handleFollow,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.accentPrimary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            padding: const EdgeInsets.symmetric(horizontal: 18),
                          ),
                          icon: const Icon(Icons.bookmark_add_rounded, size: 18),
                          label: const Text('Follow', style: TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      );

                      if (compact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [input, const SizedBox(height: 10), btn],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(child: input),
                          const SizedBox(width: 10),
                          btn,
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  // 1-Tap Download Quality Selector
                  Wrap(
                    spacing: 7,
                    runSpacing: 7,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        'Quick Grab Quality:',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary),
                      ),
                      ...List.generate(_presets.length, (i) {
                        final p = _presets[i];
                        final selected = i == _selectedPresetIndex;
                        return InkWell(
                          onTap: () => setState(() => _selectedPresetIndex = i),
                          borderRadius: BorderRadius.circular(10),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5.5),
                            decoration: BoxDecoration(
                              gradient: selected ? AppTheme.primaryGradient : null,
                              color: selected ? null : Colors.white.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: selected ? Colors.transparent : Colors.white.withValues(alpha: 0.10),
                              ),
                            ),
                            child: Text(
                              p.label,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                                color: selected ? Colors.white : AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        );
                      }),
                    ],
                  ),
                  if (c.watchlistError != null && c.watchlistError!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      c.watchlistError!,
                      style: TextStyle(fontSize: 12, color: AppTheme.rose),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Empty State
            if (items.isEmpty)
              GlassCard(
                padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
                radius: 24,
                child: Column(
                  children: [
                    Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            AppTheme.accentPrimary.withValues(alpha: 0.22),
                            AppTheme.cyan.withValues(alpha: 0.14),
                          ],
                        ),
                        border: Border.all(color: AppTheme.accentPrimary.withValues(alpha: 0.35)),
                      ),
                      child: Icon(Icons.subscriptions_rounded, size: 28, color: AppTheme.cyan),
                    ),
                    const SizedBox(height: 14),
                    const Text(
                      'No followed creators or playlists yet',
                      style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Paste any YouTube @channel or playlist link above â€” or tap "Follow" after extracting any YouTube video/playlist on Home.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
                    ),
                  ],
                ),
              )
            else
              ...items.map((item) {
                final expanded = _expandedIds.contains(item.id);
                final newVideos = item.newVideos;
                final newIds = newVideos.map((v) => v.id).toSet();

                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: GlassCard(
                    padding: const EdgeInsets.all(15),
                    radius: 22,
                    borderColor: newVideos.isNotEmpty
                        ? AppTheme.emerald.withValues(alpha: 0.45)
                        : Colors.white.withValues(alpha: 0.08),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Creator / Playlist Row
                        InkWell(
                          onTap: () {
                            setState(() {
                              if (!expanded) {
                                _expandedIds.add(item.id);
                              } else {
                                _expandedIds.remove(item.id);
                              }
                            });
                          },
                          borderRadius: BorderRadius.circular(14),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  width: 68,
                                  height: 46,
                                  child: item.thumbnail != null
                                      ? Image.network(
                                          item.thumbnail!,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => Container(
                                            color: AppTheme.surfaceLight,
                                            child: Icon(Icons.subscriptions_rounded, color: AppTheme.cyan),
                                          ),
                                        )
                                      : Container(
                                          color: AppTheme.surfaceLight,
                                          child: Icon(Icons.subscriptions_rounded, color: AppTheme.cyan),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            item.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppTheme.cyan.withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(99),
                                          ),
                                          child: Text(
                                            item.kind,
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.cyan,
                                            ),
                                          ),
                                        ),
                                        if (newVideos.isNotEmpty) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: AppTheme.emerald.withValues(alpha: 0.22),
                                              borderRadius: BorderRadius.circular(99),
                                              border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.5)),
                                            ),
                                            child: Text(
                                              '${newVideos.length} NEW',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w900,
                                                color: AppTheme.emerald,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '${item.latestVideos.length} recent videos  â€¢  Checked ${_formatAgo(item.lastCheckedAt)}',
                                      style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                                color: AppTheme.textSecondary,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Action Chips
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (newVideos.isNotEmpty) ...[
                              FilledButton.icon(
                                onPressed: () => _downloadVideos(newVideos, itemId: item.id),
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppTheme.emerald,
                                  foregroundColor: const Color(0xFF050814),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                ),
                                icon: const Icon(Icons.download_rounded, size: 16),
                                label: Text(
                                  'Grab ${newVideos.length} New (${preset.label})',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => c.markWatchlistItemSeen(item.id),
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                ),
                                icon: const Icon(Icons.done_all_rounded, size: 15),
                                label: const Text('Mark Seen', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                              ),
                            ],
                            OutlinedButton.icon(
                              onPressed: c.refreshingWatchlist
                                  ? null
                                  : () async {
                                      final found = await c.checkSingleWatchlistItem(item.id);
                                      if (!context.mounted) return;
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          behavior: SnackBarBehavior.floating,
                                          content: Text(
                                            found > 0
                                                ? '$found new upload${found == 1 ? '' : 's'} from ${item.title}!'
                                                : '${item.title} is up to date.',
                                          ),
                                        ),
                                      );
                                    },
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              ),
                              icon: const Icon(Icons.refresh_rounded, size: 15),
                              label: const Text('Check Now', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                            OutlinedButton.icon(
                              onPressed: () {
                                setState(() {
                                  if (!expanded) {
                                    _expandedIds.add(item.id);
                                  } else {
                                    _expandedIds.remove(item.id);
                                  }
                                });
                              },
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              ),
                              icon: Icon(
                                expanded ? Icons.visibility_off_outlined : Icons.video_library_outlined,
                                size: 15,
                              ),
                              label: Text(
                                expanded ? 'Hide Videos' : 'View Videos (${item.latestVideos.length})',
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: () => c.removeWatchlistItem(item.id),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppTheme.rose,
                                side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.35)),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              ),
                              icon: const Icon(Icons.delete_outline_rounded, size: 15),
                              label: const Text('Unfollow', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),

                        // Expandable Recent Uploads Feed
                        if (expanded && item.latestVideos.isNotEmpty) ...[
                          Divider(height: 22, color: Colors.white.withValues(alpha: 0.08)),
                          ...item.latestVideos.map((v) {
                            final isNew = newIds.contains(v.id);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Container(
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: isNew
                                      ? AppTheme.emerald.withValues(alpha: 0.08)
                                      : Colors.white.withValues(alpha: 0.03),
                                  borderRadius: BorderRadius.circular(13),
                                  border: Border.all(
                                    color: isNew
                                        ? AppTheme.emerald.withValues(alpha: 0.35)
                                        : Colors.white.withValues(alpha: 0.06),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SizedBox(
                                        width: 82,
                                        height: 48,
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            if (v.thumbnail != null)
                                              Image.network(
                                                v.thumbnail!,
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, _, _) => Container(color: AppTheme.surfaceLight),
                                              )
                                            else
                                              Container(color: AppTheme.surfaceLight),
                                            if (v.durationString.isNotEmpty)
                                              Positioned(
                                                right: 4,
                                                bottom: 4,
                                                child: Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1.5),
                                                  decoration: BoxDecoration(
                                                    color: Colors.black.withValues(alpha: 0.8),
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: Text(
                                                    v.durationString,
                                                    style: const TextStyle(
                                                      fontSize: 9.5,
                                                      fontWeight: FontWeight.w800,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          if (isNew)
                                            Container(
                                              margin: const EdgeInsets.only(bottom: 3),
                                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                              decoration: BoxDecoration(
                                                color: AppTheme.emerald.withValues(alpha: 0.22),
                                                borderRadius: BorderRadius.circular(5),
                                              ),
                                              child: Text(
                                                'NEW',
                                                style: TextStyle(
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.w900,
                                                  color: AppTheme.emerald,
                                                ),
                                              ),
                                            ),
                                          Text(
                                            v.title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w700,
                                              height: 1.25,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    FilledButton.icon(
                                      onPressed: () => _downloadVideos([v], itemId: item.id),
                                      style: FilledButton.styleFrom(
                                        backgroundColor: Colors.white,
                                        foregroundColor: const Color(0xFF050814),
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                      icon: const Icon(Icons.download_rounded, size: 15),
                                      label: const Text('Grab', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
