import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/media_info.dart';
import '../services/format_parser.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';

class DownloaderView extends StatefulWidget {
  final AppController controller;
  final VoidCallback onNavigateToDownloads;

  const DownloaderView({
    super.key,
    required this.controller,
    required this.onNavigateToDownloads,
  });

  @override
  State<DownloaderView> createState() => _DownloaderViewState();
}

class _DownloaderViewState extends State<DownloaderView> {
  final _urlController = TextEditingController();
  String _activeTab = 'Video';
  bool _showErrorDetails = false;
  bool _showDescription = false;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _pasteAndExtract() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    _urlController.text = text;
    setState(() {});
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(text)) {
      await _triggerExtract(text);
    }
  }

  Future<void> _triggerExtract([String? overrideUrl, bool forceRefresh = false]) async {
    final url = (overrideUrl ?? _urlController.text).trim();
    if (url.isEmpty) return;
    setState(() {
      _showErrorDetails = false;
      _showDescription = false;
    });
    await widget.controller.extract(url, forceRefresh: forceRefresh);
    final media = widget.controller.currentMedia;
    if (media != null && mounted) {
      setState(() {
        _activeTab = media.videoFormats.isNotEmpty ? 'Video' : 'Audio';
      });
    }
  }

  Future<void> _startDownload(MediaInfo media, MediaFormat format) async {
    widget.controller.startDownload(media, format);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Downloading ${format.label}...'),
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: 'View',
          onPressed: widget.onNavigateToDownloads,
        ),
      ),
    );
  }

  Color _badgeColor(String badge) {
    switch (badge) {
      case '8K':
      case '4K':
      case '2K':
        return AppTheme.amber;
      case 'Full HD':
      case 'Best MP3':
        return AppTheme.primary;
      case 'Recommended':
      case 'Fastest':
        return AppTheme.emerald;
      case 'HD':
      case 'High':
        return const Color(0xFF38BDF8);
      default:
        return AppTheme.textSecondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final status = c.engineStatus;
    final media = c.currentMedia;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 22, 18, 36),
          children: [
            // Header + engine pill
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'MP3 & MP4 Downloader',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                          letterSpacing: -0.4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'On-device YouTube, Facebook, TikTok, Instagram & 1,000+ sites • Direct IP, zero cookies',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppTheme.textSecondary.withValues(alpha: 0.9),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                _EngineStatusPill(initializing: c.initializing, status: status),
              ],
            ),
            const SizedBox(height: 18),

            // Auto-installer banner if desktop tools (yt-dlp / ffmpeg) are missing
            if (!c.initializing && status != null && !status.ready) ...[
              Card(
                color: AppTheme.amber.withValues(alpha: 0.10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: AppTheme.amber.withValues(alpha: 0.35)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.build_circle_outlined, color: AppTheme.amber),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              status.missingTools.isNotEmpty
                                  ? 'Missing required tools: ${status.missingTools.join(', ')}'
                                  : (status.errorMessage ?? 'Engine needs initialization'),
                              style: const TextStyle(
                                color: Color(0xFFFDE68A),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          FilledButton.icon(
                            onPressed: c.installingTools ? null : c.installMissingTools,
                            style: FilledButton.styleFrom(backgroundColor: AppTheme.amber, foregroundColor: Colors.black),
                            icon: c.installingTools
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                                  )
                                : const Icon(Icons.download_rounded, size: 18),
                            label: Text(c.installingTools ? 'Installing...' : 'Auto-Install Tools'),
                          ),
                        ],
                      ),
                      if (c.installingTools && c.installStatusText.isNotEmpty) ...[
                        const SizedBox(height: 10),
                        Text(c.installStatusText, style: const TextStyle(fontSize: 12, color: Color(0xFFFDE68A))),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(value: c.installProgress, color: AppTheme.amber),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],

            // URL Input Card
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 520;
                    final inputField = TextField(
                      controller: _urlController,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _triggerExtract(),
                      keyboardType: TextInputType.url,
                      style: const TextStyle(fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Paste any video or audio link (https://...)',
                        prefixIcon: const Icon(Icons.link_rounded, color: AppTheme.textSecondary),
                        suffixIcon: Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: _urlController.text.isNotEmpty
                              ? TextButton(
                                  onPressed: () {
                                    _urlController.clear();
                                    setState(() {});
                                  },
                                  child: const Text('Clear'),
                                )
                              : TextButton(
                                  onPressed: _pasteAndExtract,
                                  child: const Text('Paste'),
                                ),
                        ),
                      ),
                    );

                    final extractBtn = SizedBox(
                      height: 50,
                      child: FilledButton.icon(
                        onPressed: (c.extracting || _urlController.text.trim().isEmpty)
                            ? null
                            : () => _triggerExtract(),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.primary,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          padding: const EdgeInsets.symmetric(horizontal: 22),
                        ),
                        icon: c.extracting
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
                              )
                            : const Icon(Icons.search_rounded),
                        label: Text(
                          c.extracting ? 'Extracting...' : 'Extract',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    );

                    if (compact) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          inputField,
                          const SizedBox(height: 10),
                          extractBtn,
                        ],
                      );
                    }
                    return Row(
                      children: [
                        Expanded(child: inputField),
                        const SizedBox(width: 10),
                        extractBtn,
                      ],
                    );
                  },
                ),
              ),
            ),

            // Error Card
            if (c.extractError != null) ...[
              const SizedBox(height: 16),
              Card(
                color: AppTheme.rose.withValues(alpha: 0.10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.35)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.error_outline_rounded, color: AppTheme.rose),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              c.extractError!,
                              style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFFECDD3)),
                            ),
                          ),
                          TextButton(
                            onPressed: () => _triggerExtract(null, true),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                      if (c.extractErrorDetails != null && c.extractErrorDetails!.isNotEmpty) ...[
                        TextButton(
                          style: TextButton.styleFrom(padding: EdgeInsets.zero),
                          onPressed: () => setState(() => _showErrorDetails = !_showErrorDetails),
                          child: Text(
                            _showErrorDetails ? 'Hide technical details' : 'Show technical details',
                            style: const TextStyle(fontSize: 12, color: Color(0xFFFDA4AF)),
                          ),
                        ),
                        if (_showErrorDetails)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.45),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: SelectableText(
                              c.extractErrorDetails!,
                              style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: Color(0xFFFECDD3)),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ],

            // Loading placeholder
            if (c.extracting) ...[
              const SizedBox(height: 22),
              const Card(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 42, horizontal: 20),
                  child: Column(
                    children: [
                      CircularProgressIndicator(color: AppTheme.primary),
                      SizedBox(height: 16),
                      Text(
                        'Fetching video details & all available qualities...',
                        style: TextStyle(color: AppTheme.textSecondary, fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
            ],

            // Extracted Media Preview + Formats
            if (!c.extracting && media != null) ...[
              const SizedBox(height: 18),
              _buildMediaPreviewCard(media),
              const SizedBox(height: 16),
              _buildFormatsCard(media),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildMediaPreviewCard(MediaInfo media) {
    final views = formatCompactCount(media.viewCount, 'views');
    final likes = formatCompactCount(media.likeCount, 'likes');
    final comments = formatCompactCount(media.commentCount, 'comments');
    final uploadDate = formatUploadDate(media.uploadDate);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 560;
                final thumb = ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Container(color: AppTheme.surfaceLight),
                        if (media.thumbnail != null)
                          Image.network(
                            media.thumbnail!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const Center(
                              child: Icon(Icons.movie_outlined, size: 42, color: AppTheme.textSecondary),
                            ),
                          )
                        else
                          const Center(
                            child: Icon(Icons.movie_outlined, size: 42, color: AppTheme.textSecondary),
                          ),
                        Positioned(
                          top: 8,
                          left: 8,
                          child: _OverlayPill(text: media.platform),
                        ),
                        if (media.maxResolution != null)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: _OverlayPill(
                              text: media.maxResolution!,
                              color: AppTheme.primary.withValues(alpha: 0.9),
                            ),
                          ),
                        if (media.durationString.isNotEmpty)
                          Positioned(
                            bottom: 8,
                            right: 8,
                            child: _OverlayPill(text: media.durationString),
                          ),
                      ],
                    ),
                  ),
                );

                final infoColumn = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      media.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                        height: 1.3,
                      ),
                    ),
                    if (media.uploader.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        media.uploader,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFA5B4FC),
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (views != null) _MetaChip(icon: Icons.visibility_outlined, label: views),
                        if (likes != null) _MetaChip(icon: Icons.thumb_up_outlined, label: likes),
                        if (comments != null) _MetaChip(icon: Icons.comment_outlined, label: comments),
                        if (media.durationString.isNotEmpty)
                          _MetaChip(icon: Icons.schedule_rounded, label: media.durationString),
                        if (uploadDate != null) _MetaChip(icon: Icons.calendar_today_outlined, label: uploadDate),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (media.cached)
                          const _MetaChip(
                            icon: Icons.bolt_rounded,
                            label: 'Instant cache',
                            highlight: AppTheme.emerald,
                          ),
                        OutlinedButton.icon(
                          onPressed: () => _triggerExtract(media.url, true),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Refresh', style: TextStyle(fontSize: 12)),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final uri = Uri.tryParse(media.webpageUrl);
                            if (uri != null) {
                              await launchUrl(uri, mode: LaunchMode.externalApplication);
                            }
                          },
                          icon: const Icon(Icons.open_in_new_rounded, size: 16),
                          label: const Text('Open Source', style: TextStyle(fontSize: 12)),
                        ),
                        if (media.description != null)
                          OutlinedButton(
                            onPressed: () => setState(() => _showDescription = !_showDescription),
                            child: Text(
                              _showDescription ? 'Hide Description' : 'Description',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ),
                      ],
                    ),
                  ],
                );

                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 260, child: thumb),
                      const SizedBox(width: 18),
                      Expanded(child: infoColumn),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    thumb,
                    const SizedBox(height: 14),
                    infoColumn,
                  ],
                );
              },
            ),
            if (_showDescription && media.description != null) ...[
              const Divider(height: 24, color: AppTheme.border),
              Text(
                media.description!,
                style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.45),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFormatsCard(MediaInfo media) {
    final formats = _activeTab == 'Video' ? media.videoFormats : media.audioFormats;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            color: const Color(0xFF0B1120),
            child: Row(
              children: [
                Expanded(
                  child: _TabButton(
                    selected: _activeTab == 'Video',
                    icon: Icons.videocam_rounded,
                    label: 'Video',
                    count: media.videoFormats.length,
                    activeColor: AppTheme.primary,
                    onTap: () => setState(() => _activeTab = 'Video'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _TabButton(
                    selected: _activeTab == 'Audio',
                    icon: Icons.music_note_rounded,
                    label: 'Audio',
                    count: media.audioFormats.length,
                    activeColor: AppTheme.secondary,
                    onTap: () => setState(() => _activeTab = 'Audio'),
                  ),
                ),
              ],
            ),
          ),
          if (formats.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text(
                'No ${_activeTab.toLowerCase()} formats available for this link.',
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: formats.length,
              separatorBuilder: (_, _) => const Divider(height: 1, color: AppTheme.border),
              itemBuilder: (context, index) {
                final f = formats[index];
                final badgeColor = _badgeColor(f.badge);
                final bitrateText = formatBitrate(f.bitrate);
                final sizeText = formatFileSize(f.filesize, estimated: f.filesizeEstimated);

                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  f.label,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                if (f.badge.isNotEmpty)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: badgeColor.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: badgeColor.withValues(alpha: 0.4)),
                                    ),
                                    child: Text(
                                      f.badge,
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: badgeColor,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surfaceLight,
                                    borderRadius: BorderRadius.circular(5),
                                    border: Border.all(color: AppTheme.border),
                                  ),
                                  child: Text(
                                    f.ext.toUpperCase(),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      fontFamily: 'monospace',
                                    ),
                                  ),
                                ),
                                if (f.resolution.isNotEmpty)
                                  Text(f.resolution, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                                if (f.fps != null && f.fps! > 0)
                                  Text(
                                    '${f.fps} fps',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: f.fps! >= 50 ? AppTheme.amber : AppTheme.textSecondary,
                                      fontWeight: f.fps! >= 50 ? FontWeight.w600 : FontWeight.normal,
                                    ),
                                  ),
                                if (bitrateText != null)
                                  Text('• $bitrateText', style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                                if (f.vcodec.isNotEmpty)
                                  Text('• ${f.vcodec}', style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                                if (f.acodec.isNotEmpty)
                                  Text(
                                    '• ${f.type == 'Video' ? 'Audio: ${f.acodec}' : f.acodec}',
                                    style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0B1120),
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(color: AppTheme.border),
                            ),
                            child: Text(
                              sizeText,
                              style: const TextStyle(
                                fontSize: 12,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          FilledButton.icon(
                            onPressed: () => _startDownload(media, f),
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: const Color(0xFF090D1A),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            icon: const Icon(Icons.download_rounded, size: 17),
                            label: const Text('Download', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _EngineStatusPill extends StatelessWidget {
  final bool initializing;
  final EngineStatus? status;

  const _EngineStatusPill({required this.initializing, required this.status});

  @override
  Widget build(BuildContext context) {
    final ready = status?.ready == true;
    final color = initializing ? AppTheme.amber : (ready ? AppTheme.emerald : AppTheme.rose);
    final label = initializing
        ? 'Starting engine...'
        : (ready ? 'On-Device Ready' : 'Setup Needed');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
    );
  }
}

class _OverlayPill extends StatelessWidget {
  final String text;
  final Color? color;

  const _OverlayPill({required this.text, this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color ?? Colors.black.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? highlight;

  const _MetaChip({required this.icon, required this.label, this.highlight});

  @override
  Widget build(BuildContext context) {
    final fg = highlight ?? AppTheme.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: (highlight ?? AppTheme.surfaceLight).withValues(alpha: highlight != null ? 0.14 : 1.0),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: highlight != null ? highlight!.withValues(alpha: 0.35) : AppTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 11.5, color: fg, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  final bool selected;
  final IconData icon;
  final String label;
  final int count;
  final Color activeColor;
  final VoidCallback onTap;

  const _TabButton({
    required this.selected,
    required this.icon,
    required this.label,
    required this.count,
    required this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          color: selected ? activeColor : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: selected ? Colors.white : AppTheme.textSecondary),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : AppTheme.textSecondary,
              ),
            ),
            const SizedBox(width: 7),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(99),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : AppTheme.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
