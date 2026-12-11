import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../services/format_parser.dart';
import '../services/quick_radar_service.dart';
import '../services/velo_share_server.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';

bool isPreviewableImagePath(String? filePath) {
  if (filePath == null || filePath.isEmpty) return false;
  final ext = p.extension(filePath).toLowerCase();
  return const {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'}.contains(ext);
}

bool isPreviewableTextPath(String? filePath) {
  if (filePath == null || filePath.isEmpty) return false;
  final ext = p.extension(filePath).toLowerCase();
  return const {
    '.txt',
    '.md',
    '.json',
    '.xml',
    '.csv',
    '.log',
    '.yaml',
    '.yml',
    '.dart',
    '.py',
    '.js',
    '.ts',
    '.html',
    '.css',
    '.ini',
    '.cfg',
    '.sh',
    '.ps1',
  }.contains(ext);
}

IconData fileTypeIconForPath(String? filePath) {
  if (filePath == null || filePath.isEmpty) return Icons.insert_drive_file_rounded;
  final ext = p.extension(filePath).toLowerCase();
  if (isPreviewableImagePath(filePath)) return Icons.image_rounded;
  if (const {'.mp4', '.mkv', '.mov', '.webm', '.avi', '.flv'}.contains(ext)) {
    return Icons.movie_rounded;
  }
  if (const {'.mp3', '.m4a', '.wav', '.flac', '.aac', '.opus', '.ogg'}.contains(ext)) {
    return Icons.music_note_rounded;
  }
  if (ext == '.pdf') return Icons.picture_as_pdf_rounded;
  if (ext == '.apk') return Icons.android_rounded;
  if (const {'.zip', '.rar', '.7z', '.tar', '.gz'}.contains(ext)) {
    return Icons.folder_zip_rounded;
  }
  if (isPreviewableTextPath(filePath)) return Icons.description_rounded;
  return Icons.insert_drive_file_rounded;
}

Color fileTypeColorForPath(String? filePath) {
  if (filePath == null || filePath.isEmpty) return AppTheme.cyan;
  final ext = p.extension(filePath).toLowerCase();
  if (isPreviewableImagePath(filePath)) return AppTheme.emerald;
  if (const {'.mp4', '.mkv', '.mov', '.webm', '.avi'}.contains(ext)) return AppTheme.primary;
  if (const {'.mp3', '.m4a', '.wav', '.flac', '.aac', '.opus'}.contains(ext)) return AppTheme.amber;
  if (ext == '.pdf') return AppTheme.rose;
  if (ext == '.apk') return AppTheme.emerald;
  return AppTheme.cyan;
}

/// Thumbnail or styled file badge for received files in VeloShare.
class VeloShareFileThumb extends StatelessWidget {
  final String? filePath;
  final double size;

  const VeloShareFileThumb({
    super.key,
    required this.filePath,
    this.size = 52,
  });

  @override
  Widget build(BuildContext context) {
    final fp = filePath ?? '';
    if (isPreviewableImagePath(fp) && File(fp).existsSync()) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Image.file(
          File(fp),
          width: size,
          height: size,
          fit: BoxFit.cover,
          cacheWidth: (size * 3).round(),
          errorBuilder: (_, _, _) => _iconBox(),
        ),
      );
    }
    return _iconBox();
  }

  Widget _iconBox() {
    final color = fileTypeColorForPath(filePath);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Icon(fileTypeIconForPath(filePath), color: color, size: size * 0.48),
    );
  }
}

/// Interactive preview modal for received VeloShare files (supports zoomable images,
/// readable text/code files, and rich metadata + Open/Folder for video/audio/APKs/docs).
Future<void> showVeloShareFilePreviewDialog(
  BuildContext context, {
  required VeloShareTransferItem item,
  required AppController controller,
}) async {
  final fp = item.filePath ?? '';
  final exists = fp.isNotEmpty && File(fp).existsSync();
  final isImage = exists && isPreviewableImagePath(fp);
  final isText = exists && isPreviewableTextPath(fp);
  final isDesktop = !Platform.isAndroid && !Platform.isIOS;

  String? textSnippet;
  if (isText) {
    try {
      final raf = await File(fp).open();
      try {
        final bytes = await raf.read(65536);
        textSnippet = String.fromCharCodes(bytes);
      } finally {
        await raf.close();
      }
    } catch (_) {}
  }

  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 680),
        child: GlassCard(
          padding: const EdgeInsets.all(18),
          radius: 24,
          borderColor: AppTheme.cyan.withValues(alpha: 0.42),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  VeloShareFileThumb(filePath: fp, size: 40),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${formatFileSize(item.sizeBytes)} • ${p.extension(fp).replaceFirst('.', '').toUpperCase().isEmpty ? 'FILE' : p.extension(fp).replaceFirst('.', '').toUpperCase()}',
                          style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (item.isVerified)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppTheme.emerald.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.4)),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.verified_user_rounded, size: 13, color: AppTheme.emerald),
                          SizedBox(width: 4),
                          Text(
                            'Verified',
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.emerald),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Main Preview Area
              Flexible(
                child: isImage
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          width: double.infinity,
                          color: const Color(0xFF060A16),
                          child: InteractiveViewer(
                            minScale: 0.5,
                            maxScale: 4.5,
                            child: Image.file(
                              File(fp),
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      )
                    : (isText && textSnippet != null)
                        ? Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF060A16),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                            ),
                            child: SingleChildScrollView(
                              child: SelectableText(
                                textSnippet,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontFamily: 'monospace',
                                  height: 1.45,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                            ),
                          )
                        : Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(22),
                            decoration: BoxDecoration(
                              color: const Color(0xFF060A16).withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                VeloShareFileThumb(filePath: fp, size: 72),
                                const SizedBox(height: 12),
                                Text(
                                  exists
                                      ? 'Ready to open with your default media or file viewer.'
                                      : 'This file was moved or deleted from disk.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 12.8, color: AppTheme.textSecondary),
                                ),
                              ],
                            ),
                          ),
              ),

              const SizedBox(height: 12),
              if (fp.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Saved to: $fp',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, fontFamily: 'monospace', color: AppTheme.textSecondary),
                      ),
                      if (item.isVerified) ...[
                        const SizedBox(height: 4),
                        Text(
                          'SHA-256: ${item.sha256}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: AppTheme.emerald),
                        ),
                      ],
                    ],
                  ),
                ),

              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (exists)
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        controller.openFile(fp);
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 17),
                      label: const Text('Open File'),
                    ),
                  if (exists && isDesktop)
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        controller.openFile(fp, revealInFolder: true);
                      },
                      icon: const Icon(Icons.folder_open_rounded, size: 17),
                      label: const Text('Show in Folder'),
                    ),
                  if (isText && textSnippet != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: textSnippet!));
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('File text copied'), behavior: SnackBarBehavior.floating),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy Text'),
                    ),
                  if (item.isVerified)
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: item.sha256!));
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(content: Text('SHA-256 hash copied'), behavior: SnackBarBehavior.floating),
                        );
                      },
                      icon: const Icon(Icons.fingerprint_rounded, size: 16),
                      label: const Text('Copy SHA-256'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Consent dialog shown on the receiving device whenever a nearby Quick Radar
/// sender wants to transmit files or clipboard text.
Future<bool> showIncomingQuickOfferDialog(
  BuildContext context, {
  required QuickRadarIncomingOffer offer,
}) async {
  final isFast = offer.transport == RadarTransport.wifiFast;
  final accent = isFast ? AppTheme.cyan : AppTheme.primary;
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: GlassCard(
          padding: const EdgeInsets.all(20),
          radius: 24,
          borderColor: accent.withValues(alpha: 0.55),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [accent, AppTheme.emerald]),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      offer.senderPlatform == 'windows'
                          ? Icons.laptop_windows_rounded
                          : Icons.phone_android_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Incoming Quick Share',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                        ),
                        Text(
                          '${offer.senderName} wants to share with you',
                          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: accent.withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(isFast ? Icons.bolt_rounded : Icons.bluetooth_rounded, size: 14, color: accent),
                        const SizedBox(width: 5),
                        Text(
                          isFast ? 'Fast Wi-Fi / Hotspot' : 'Bluetooth Offline',
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: accent),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppTheme.emerald.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      'PIN: ${offer.pin}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        fontFamily: 'monospace',
                        color: AppTheme.emerald,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF060A16).withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: offer.kind == 'clipboard'
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Clipboard Text',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: AppTheme.emerald),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            offer.clipboardPreview ?? '(Text snippet)',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, color: AppTheme.textPrimary),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${offer.fileNames.length} file${offer.fileNames.length == 1 ? '' : 's'} • ${formatFileSize(offer.totalBytes)}',
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 6),
                          ...offer.fileNames.take(4).map(
                                (fn) => Padding(
                                  padding: const EdgeInsets.only(bottom: 3),
                                  child: Row(
                                    children: [
                                      Icon(fileTypeIconForPath(fn), size: 14, color: AppTheme.cyan),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          fn,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          if (offer.fileNames.length > 4)
                            Text(
                              '+ ${offer.fileNames.length - 4} more file(s)',
                              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                            ),
                        ],
                      ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.rose,
                        side: BorderSide(color: AppTheme.rose.withValues(alpha: 0.45)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(false),
                      icon: const Icon(Icons.close_rounded, size: 18),
                      label: const Text('Decline', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.emerald,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: const Text('Accept', style: TextStyle(fontWeight: FontWeight.w900)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
  return result == true;
}

/// Animated pulsing Quick Share Radar showing nearby Fast Wi-Fi & Bluetooth devices
/// as glowing interactive radar nodes.
class AnimatedQuickRadar extends StatefulWidget {
  final List<RadarDevice> devices;
  final bool scanning;
  final bool busySending;
  final String? sendingDeviceId;
  final ValueChanged<RadarDevice> onDeviceTap;

  const AnimatedQuickRadar({
    super.key,
    required this.devices,
    required this.scanning,
    required this.busySending,
    this.sendingDeviceId,
    required this.onDeviceTap,
  });

  @override
  State<AnimatedQuickRadar> createState() => _AnimatedQuickRadarState();
}

class _AnimatedQuickRadarState extends State<AnimatedQuickRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    );
    if (widget.scanning) {
      _anim.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedQuickRadar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.scanning && !_anim.isAnimating) {
      _anim.repeat();
    } else if (!widget.scanning && _anim.isAnimating) {
      _anim.stop();
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = math.min(constraints.maxWidth, 300.0);
          final center = size / 2;
          final devices = widget.devices;

          return Center(
            child: SizedBox(
              width: size,
              height: size,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Animated Radar Rings & Rotating Sweep Beam (isolated in RepaintBoundary for 120 FPS UI)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: AnimatedBuilder(
                        animation: _anim,
                        builder: (_, _) => CustomPaint(
                          painter: _RadarSweepPainter(
                            progress: _anim.value,
                            active: widget.scanning,
                            accent: AppTheme.cyan,
                          ),
                        ),
                      ),
                    ),
                  ),

                // Center Self Node
                Positioned(
                  left: center - 28,
                  top: center - 28,
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: [AppTheme.cyan, AppTheme.emerald],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.cyan.withValues(alpha: 0.45),
                          blurRadius: 18,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                    child: Icon(
                      Platform.isWindows
                          ? Icons.laptop_windows_rounded
                          : Icons.phone_android_rounded,
                      color: Colors.white,
                      size: 26,
                    ),
                  ),
                ),

                // Discovered Nearby Device Nodes on Radar Orbit
                for (int i = 0; i < devices.length; i++)
                  _buildDeviceOrb(devices[i], i, devices.length, center, size),
              ],
            ),
          ),
        );
      },
    ),
    );
  }

  Widget _buildDeviceOrb(
    RadarDevice device,
    int index,
    int total,
    double center,
    double size,
  ) {
    // Fast Wi-Fi devices orbit closer (inner ring); Bluetooth devices orbit outer ring
    final radius = device.isFastWifi ? size * 0.30 : size * 0.40;
    final angle = -math.pi / 2 + (2 * math.pi * index / math.max(total, 1));
    final dx = center + radius * math.cos(angle);
    final dy = center + radius * math.sin(angle);
    final accent = device.isFastWifi ? AppTheme.emerald : AppTheme.primary;
    final isSendingHere = widget.busySending && widget.sendingDeviceId == device.id;

    return Positioned(
      left: (dx - 44).clamp(0.0, size - 88),
      top: (dy - 36).clamp(0.0, size - 72),
      child: GestureDetector(
        onTap: widget.busySending ? null : () => widget.onDeviceTap(device),
        child: SizedBox(
          width: 88,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF0B1328),
                  border: Border.all(color: accent, width: 2.2),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.5),
                      blurRadius: 14,
                    ),
                  ],
                ),
                child: isSendingHere
                    ? Padding(
                        padding: const EdgeInsets.all(11),
                        child: CircularProgressIndicator(strokeWidth: 2.5, color: accent),
                      )
                    : Stack(
                        alignment: Alignment.center,
                        children: [
                          Icon(
                            device.platform == 'windows'
                                ? Icons.laptop_windows_rounded
                                : Icons.phone_android_rounded,
                            color: Colors.white,
                            size: 21,
                          ),
                          Positioned(
                            right: 2,
                            bottom: 2,
                            child: Container(
                              width: 15,
                              height: 15,
                              decoration: BoxDecoration(
                                color: accent,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                device.isFastWifi ? Icons.bolt_rounded : Icons.bluetooth_rounded,
                                size: 10,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF060B19).withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: accent.withValues(alpha: 0.4)),
                ),
                child: Text(
                  device.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 10.2, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RadarSweepPainter extends CustomPainter {
  final double progress;
  final bool active;
  final Color accent;

  _RadarSweepPainter({
    required this.progress,
    required this.active,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = size.width / 2 - 4;

    // Subtle dark radar backdrop
    final bgPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          accent.withValues(alpha: 0.12),
          const Color(0xFF070E22).withValues(alpha: 0.55),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: center, radius: maxR));
    canvas.drawCircle(center, maxR, bgPaint);

    // 4 Concentric Rings
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    for (int i = 1; i <= 4; i++) {
      ringPaint.color = accent.withValues(alpha: i == 4 ? 0.24 : 0.14);
      canvas.drawCircle(center, maxR * (i / 4.0), ringPaint);
    }

    // Crosshairs
    final crossPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(center.dx - maxR, center.dy), Offset(center.dx + maxR, center.dy), crossPaint);
    canvas.drawLine(Offset(center.dx, center.dy - maxR), Offset(center.dx, center.dy + maxR), crossPaint);

    if (!active) return;

    // Expanding Pulse Ring
    final pulseR = maxR * progress;
    final pulseAlpha = (1.0 - progress).clamp(0.0, 1.0) * 0.45;
    final pulsePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = AppTheme.emerald.withValues(alpha: pulseAlpha);
    canvas.drawCircle(center, pulseR, pulsePaint);

    // Rotating Sweep Sector
    final sweepAngle = progress * 2 * math.pi;
    final rect = Rect.fromCircle(center: center, radius: maxR);
    final sweepPaint = Paint()
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi / 2.2,
        colors: [
          Colors.transparent,
          accent.withValues(alpha: 0.28),
        ],
        transform: GradientRotation(sweepAngle - math.pi / 2.2),
      ).createShader(rect);
    canvas.drawArc(rect, sweepAngle - math.pi / 2.2, math.pi / 2.2, true, sweepPaint);

    // Leading Glow Line
    final tip = Offset(
      center.dx + maxR * math.cos(sweepAngle),
      center.dy + maxR * math.sin(sweepAngle),
    );
    final linePaint = Paint()
      ..color = accent.withValues(alpha: 0.72)
      ..strokeWidth = 1.8;
    canvas.drawLine(center, tip, linePaint);
  }

  @override
  bool shouldRepaint(covariant _RadarSweepPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.active != active;
}

/// Receiver-side 6-digit PIN Entry Dialog for establishing a permanent Trusted Pairing.
/// Returns the verified entered PIN string, or null if cancelled/declined.
Future<String?> showReceiverPinEntryDialog(
  BuildContext context, {
  required String requesterName,
  required String requesterPlatform,
  required RadarTransport transport,
  required bool Function(String enteredPin) verifyPin,
}) async {
  final pinController = TextEditingController();
  String? errorText;
  final isFast = transport == RadarTransport.wifiFast;
  final accent = isFast ? AppTheme.emerald : AppTheme.primary;

  final result = await showDialog<String?>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: GlassCard(
            padding: const EdgeInsets.all(20),
            radius: 24,
            borderColor: accent.withValues(alpha: 0.55),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [accent, AppTheme.cyan]),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        requesterPlatform == 'windows'
                            ? Icons.laptop_windows_rounded
                            : Icons.phone_android_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'New Device Pairing Request',
                            style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w900),
                          ),
                          Text(
                            '$requesterName wants to pair with VeloGrab',
                            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Enter the 6-digit PIN shown on $requesterName to establish a trusted Quick Radar connection:',
                  style: const TextStyle(fontSize: 12.5, height: 1.4, color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pinController,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 8,
                    fontFamily: 'monospace',
                  ),
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: '000000',
                    errorText: errorText,
                    filled: true,
                    fillColor: const Color(0xFF060A16).withValues(alpha: 0.92),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: accent.withValues(alpha: 0.4)),
                    ),
                  ),
                  onChanged: (_) {
                    if (errorText != null) setState(() => errorText = null);
                  },
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(null),
                        child: const Text('Decline'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.emerald,
                          foregroundColor: Colors.black,
                        ),
                        onPressed: () {
                          final entered = pinController.text.trim();
                          if (entered.length != 6) {
                            setState(() => errorText = 'Enter all 6 digits');
                            return;
                          }
                          if (!verifyPin(entered)) {
                            setState(() => errorText = 'Incorrect PIN — check the other device');
                            return;
                          }
                          Navigator.of(ctx).pop(entered);
                        },
                        icon: const Icon(Icons.link_rounded, size: 18),
                        label: const Text('Verify & Pair', style: TextStyle(fontWeight: FontWeight.w900)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  pinController.dispose();
  return result;
}

/// Sender-side PIN display dialog shown while the target device enters the 6-digit PIN.
Widget buildSenderPinWaitingDialog({
  required BuildContext context,
  required String targetName,
  required String pin,
  required RadarTransport transport,
  required VoidCallback onCancel,
}) {
  final formattedPin = pin.length == 6 ? '${pin.substring(0, 3)} ${pin.substring(3)}' : pin;
  final isFast = transport == RadarTransport.wifiFast;
  return Dialog(
    backgroundColor: Colors.transparent,
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 390),
      child: GlassCard(
        padding: const EdgeInsets.all(22),
        radius: 24,
        borderColor: AppTheme.cyan.withValues(alpha: 0.5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.phonelink_lock_rounded, size: 36, color: AppTheme.cyan),
            const SizedBox(height: 10),
            Text(
              'Pairing with $targetName',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 6),
            Text(
              'Enter this 6-digit PIN on $targetName (${isFast ? "Fast Wi-Fi" : "Bluetooth"}) to connect:',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: const Color(0xFF060A16).withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.45)),
              ),
              child: Text(
                formattedPin,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 6,
                  fontFamily: 'monospace',
                  color: AppTheme.emerald,
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyan),
                ),
                SizedBox(width: 9),
                Text(
                  'Waiting for PIN verification...',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                ),
              ],
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: onCancel,
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Modal picker to discover & pair a new VeloGrab device LIVE (updates in real time as
/// nearby devices turn on Receive Mode; supports Fast Wi-Fi/Hotspot, direct IP lookup,
/// and optional Bluetooth-only pairing so random BT accessories never clutter Radar).
Future<RadarDevice?> showPairNewDeviceDialog(
  BuildContext context, {
  required Stream<List<RadarDevice>> wifiDevicesStream,
  required List<RadarDevice> initialWifiDevices,
  required bool Function(String deviceId) isAlreadyPaired,
  required Future<RadarDevice?> Function(String ip) probeDirectIp,
  required VoidCallback onRescan,
  required Future<List<RadarDevice>> Function() loadBtCandidates,
}) async {
  List<RadarDevice> btCandidates = const [];
  bool loadingBt = false;
  bool btLoaded = false;
  String? btErr;
  bool probingIp = false;
  String? ipErr;
  final ipController = TextEditingController();

  final chosen = await showDialog<RadarDevice?>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 470, maxHeight: 650),
          child: GlassCard(
            padding: const EdgeInsets.all(20),
            radius: 24,
            borderColor: AppTheme.cyan.withValues(alpha: 0.45),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.add_link_rounded, size: 22, color: AppTheme.cyan),
                    const SizedBox(width: 9),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Pair New VeloGrab Device',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                          ),
                          Text(
                            'Keep VeloShare → Receive → Quick Radar ON on the other device',
                            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(null),
                      icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'FAST WI-FI / HOTSPOT (LIVE SCAN)',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                  color: AppTheme.emerald,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: onRescan,
                              icon: const Icon(Icons.refresh_rounded, size: 15),
                              label: const Text('Rescan', style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        StreamBuilder<List<RadarDevice>>(
                          stream: wifiDevicesStream,
                          initialData: initialWifiDevices,
                          builder: (ctx, snap) {
                            final allWifi = snap.data ?? const <RadarDevice>[];
                            final unpaired = allWifi
                                .where((d) => d.allowPairing && !isAlreadyPaired(d.deviceId))
                                .toList();
                            if (unpaired.isEmpty) {
                              return Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(13),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF060A16).withValues(alpha: 0.8),
                                  borderRadius: BorderRadius.circular(13),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                                ),
                                child: const Row(
                                  children: [
                                    SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.emerald),
                                    ),
                                    SizedBox(width: 11),
                                    Expanded(
                                      child: Text(
                                        'Scanning Wi-Fi / Hotspot live... Turn ON Quick Radar Receive on your other device and it will appear here automatically.',
                                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }
                            return Column(
                              children: unpaired
                                  .map((dev) => _pairCandidateTile(
                                        dev: dev,
                                        onTap: () => Navigator.of(ctx).pop(dev),
                                      ))
                                  .toList(),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        // Direct IP Fallback (works even on strict routers / hotspots!)
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: ipController,
                                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace'),
                                decoration: InputDecoration(
                                  isDense: true,
                                  hintText: 'Or enter device IP (e.g. 10.211.178.68)',
                                  errorText: ipErr,
                                  filled: true,
                                  fillColor: const Color(0xFF060A16).withValues(alpha: 0.9),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                                  ),
                                ),
                                onChanged: (_) {
                                  if (ipErr != null) setState(() => ipErr = null);
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: AppTheme.cyan,
                                foregroundColor: Colors.black,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              ),
                              onPressed: probingIp
                                  ? null
                                  : () async {
                                      final ip = ipController.text.trim();
                                      if (ip.isEmpty) return;
                                      setState(() {
                                        probingIp = true;
                                        ipErr = null;
                                      });
                                      final found = await probeDirectIp(ip);
                                      if (!ctx.mounted) return;
                                      if (found != null) {
                                        Navigator.of(ctx).pop(found);
                                      } else {
                                        setState(() {
                                          probingIp = false;
                                          ipErr = 'No VeloGrab Receiver found at $ip (check Receive Mode is ON)';
                                        });
                                      }
                                    },
                              child: probingIp
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                                    )
                                  : const Text('Find', style: TextStyle(fontWeight: FontWeight.w800)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'OFFLINE BLUETOOTH PAIRING (NO WI-FI)',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                  color: AppTheme.primary,
                                ),
                              ),
                            ),
                            TextButton.icon(
                              onPressed: loadingBt
                                  ? null
                                  : () async {
                                      setState(() {
                                        loadingBt = true;
                                        btErr = null;
                                      });
                                      try {
                                        final list = await loadBtCandidates();
                                        if (ctx.mounted) {
                                          setState(() {
                                            btCandidates = list;
                                            btLoaded = true;
                                            loadingBt = false;
                                          });
                                        }
                                      } catch (e) {
                                        if (ctx.mounted) {
                                          setState(() {
                                            btErr = e.toString().replaceFirst('Exception: ', '');
                                            btLoaded = true;
                                            loadingBt = false;
                                          });
                                        }
                                      }
                                    },
                              icon: loadingBt
                                  ? const SizedBox(
                                      width: 13,
                                      height: 13,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.bluetooth_searching_rounded, size: 16),
                              label: Text(btLoaded ? 'Refresh' : 'Scan Bluetooth'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        if (btErr != null)
                          Text(btErr!, style: const TextStyle(fontSize: 12, color: AppTheme.rose))
                        else if (!btLoaded)
                          const Text(
                            'Only needed if your PC and phone cannot share Wi-Fi or Hotspot. Pair your phone once in Windows/Android Bluetooth settings, then tap "Scan Bluetooth".',
                            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
                          )
                        else if (btCandidates.isEmpty)
                          const Text(
                            'No OS-paired phones/PCs found in Bluetooth settings.',
                            style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                          )
                        else
                          ...btCandidates.map((dev) => _pairCandidateTile(
                                dev: dev,
                                onTap: () => Navigator.of(ctx).pop(dev),
                              )),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  ipController.dispose();
  return chosen;
}

Widget _pairCandidateTile({
  required RadarDevice dev,
  required VoidCallback onTap,
}) {
  final accent = dev.isFastWifi ? AppTheme.emerald : AppTheme.primary;
  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: const Color(0xFF060B18).withValues(alpha: 0.9),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: accent.withValues(alpha: 0.38)),
    ),
    child: Row(
      children: [
        Icon(
          dev.platform == 'windows' ? Icons.laptop_windows_rounded : Icons.phone_android_rounded,
          color: accent,
          size: 22,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dev.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
              ),
              Text(
                dev.isFastWifi ? 'Fast Wi-Fi • ${dev.ip}' : 'Bluetooth • ${dev.btAddress}',
                style: TextStyle(fontSize: 11.2, color: accent),
              ),
            ],
          ),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: dev.isFastWifi ? Colors.black : Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          ),
          onPressed: onTap,
          child: const Text('Pair PIN', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
        ),
      ],
    ),
  );
}
