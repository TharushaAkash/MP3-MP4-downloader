import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../models/media_info.dart';
import '../services/desktop_sniffer.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';

/// Opens the platform-appropriate HD Stream Sniffer:
/// - Android: Native WebView SnifferActivity
/// - Windows/macOS/Linux: Live Edge/Chrome CDP Network Sniffer dialog
Future<SniffedStream?> openHdStreamSniffer(
  BuildContext context,
  AppController controller,
  String pageUrl,
) async {
  if (Platform.isAndroid) {
    try {
      final streams = await controller.openAndroidSniffer(pageUrl);
      if (streams.isEmpty || !context.mounted) return null;
      if (streams.length == 1) return streams.first;
      return await showModalBottomSheet<SniffedStream>(
        context: context,
        backgroundColor: AppTheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        builder: (ctx) => _StreamPickerSheet(streams: streams),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Browser Sniffer error: $e')),
        );
      }
      return null;
    }
  }

  // Desktop CDP Sniffer Dialog
  return showDialog<SniffedStream>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => _DesktopSnifferDialog(pageUrl: pageUrl),
  );
}

class _StreamPickerSheet extends StatelessWidget {
  final List<SniffedStream> streams;

  const _StreamPickerSheet({required this.streams});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.radar_rounded, color: AppTheme.emerald),
                const SizedBox(width: 8),
                Text(
                  'Detected Streams (${streams.length})',
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Tap a stream below (HLS m3u8 usually contains all 720p/1080p HD qualities):',
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: streams.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (ctx, i) {
                  final s = streams[i];
                  return _SniffedStreamTile(
                    stream: s,
                    onTap: () => Navigator.of(ctx).pop(s),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DesktopSnifferDialog extends StatefulWidget {
  final String pageUrl;

  const _DesktopSnifferDialog({required this.pageUrl});

  @override
  State<_DesktopSnifferDialog> createState() => _DesktopSnifferDialogState();
}

class _DesktopSnifferDialogState extends State<_DesktopSnifferDialog> {
  final _session = DesktopSnifferSession();
  final List<SniffedStream> _streams = [];
  StreamSubscription<SniffedStream>? _sub;
  String? _error;
  bool _starting = true;

  @override
  void initState() {
    super.initState();
    _startSniffing();
  }

  Future<void> _startSniffing() async {
    _sub = _session.stream.listen((item) {
      if (!mounted) return;
      setState(() {
        if (item.isMaster) {
          _streams.insert(0, item);
        } else {
          _streams.add(item);
        }
      });
    });

    try {
      await _session.start(widget.pageUrl);
      if (mounted) setState(() => _starting = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _starting = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _close([SniffedStream? selected]) async {
    await _sub?.cancel();
    await _session.stop();
    if (mounted) Navigator.of(context).pop(selected);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _session.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppTheme.border),
      ),
      title: const Row(
        children: [
          Icon(Icons.radar_rounded, color: AppTheme.emerald),
          SizedBox(width: 10),
          Expanded(
            child: Text('HD Browser Stream Sniffer', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_error != null)
              Text(_error!, style: const TextStyle(color: AppTheme.rose, fontSize: 13))
            else ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.primary.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    if (_starting)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primary),
                      )
                    else
                      const Icon(Icons.play_circle_outline_rounded, color: Color(0xFFA5B4FC), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _starting
                            ? 'Launching browser sniffer window...'
                            : 'Play the video in the browser window that opened. Decrypted HD streams (.m3u8 / .mp4) will appear live below.',
                        style: const TextStyle(fontSize: 12.5, color: Color(0xFFE0E7FF)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              if (_streams.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      'Waiting for video player to load stream...',
                      style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _streams.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (ctx, i) => _SniffedStreamTile(
                      stream: _streams[i],
                      onTap: () => _close(_streams[i]),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => _close(null),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}

class _SniffedStreamTile extends StatelessWidget {
  final SniffedStream stream;
  final VoidCallback onTap;

  const _SniffedStreamTile({required this.stream, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF0B1120),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: stream.isMaster ? AppTheme.emerald.withValues(alpha: 0.45) : AppTheme.border,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: (stream.isMaster ? AppTheme.emerald : AppTheme.primary).withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                stream.kind,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: stream.isMaster ? AppTheme.emerald : const Color(0xFFA5B4FC),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                stream.url,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace', color: AppTheme.textSecondary),
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: AppTheme.textPrimary),
          ],
        ),
      ),
    );
  }
}
