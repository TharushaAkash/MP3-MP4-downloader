import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../services/format_parser.dart';
import '../services/lan_beam_server.dart';
import 'app_theme.dart';

Future<void> showQrLinkDialog(
  BuildContext context, {
  required String url,
  String? title,
}) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      return Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: GlassCard(
            padding: const EdgeInsets.all(22),
            radius: 26,
            borderColor: AppTheme.accentPrimary.withValues(alpha: 0.40),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        gradient: AppTheme.primaryGradient,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: const Icon(Icons.qr_code_2_rounded, size: 20, color: Colors.white),
                    ),
                    const SizedBox(width: 11),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Send to Phone via QR',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            'Auto-extracts on VeloGrab Mobile',
                            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.accentPrimary.withValues(alpha: 0.25),
                        blurRadius: 22,
                      ),
                    ],
                  ),
                  child: QrImageView(
                    data: url,
                    version: QrVersions.auto,
                    size: 220,
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Color(0xFF0A0F1F),
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Color(0xFF0A0F1F),
                    ),
                  ),
                ),
                if (title != null && title.trim().isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    title.trim(),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ],
                const SizedBox(height: 6),
                Text(
                  url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: AppTheme.accentPrimary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.accentPrimary.withValues(alpha: 0.28)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.qr_code_scanner_rounded, size: 17, color: AppTheme.accentHighlight),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text(
                          'Open VeloGrab on Android and tap the QR Scan icon on Home.',
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textPrimary, height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: url));
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(
                              content: Text('Link copied to clipboard'),
                              behavior: SnackBarBehavior.floating,
                              duration: Duration(seconds: 2),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Copy Link'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Spins up a temporary local Wi-Fi HTTP server (`LanBeamServer`) for [filePath] and shows a
/// live QR code dialog so the user's phone can download the file directly over local Wi-Fi
/// with zero internet data and zero USB cable. The server is stopped immediately on close.
Future<void> showLanBeamDialog(
  BuildContext context, {
  required String filePath,
  required String title,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _LanBeamDialog(filePath: filePath, title: title),
  );
}

class _LanBeamDialog extends StatefulWidget {
  final String filePath;
  final String title;

  const _LanBeamDialog({required this.filePath, required this.title});

  @override
  State<_LanBeamDialog> createState() => _LanBeamDialogState();
}

class _LanBeamDialogState extends State<_LanBeamDialog> {
  final LanBeamServer _server = LanBeamServer();
  bool _starting = true;
  String? _error;
  String _beamUrl = '';
  String _lanAddress = '';
  String _fileName = '';
  int _fileSize = 0;

  @override
  void initState() {
    super.initState();
    _startServer();
  }

  Future<void> _startServer() async {
    try {
      final started = await _server.startForFile(widget.filePath);
      if (!mounted) return;
      setState(() {
        _beamUrl = started.beamUrl;
        _lanAddress = '${started.ip}:${started.port}';
        _fileName = started.fileName;
        _fileSize = started.fileSize;
        _starting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _starting = false;
      });
    }
  }

  @override
  void dispose() {
    _server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: GlassCard(
          padding: const EdgeInsets.all(22),
          radius: 26,
          borderColor: AppTheme.cyan.withValues(alpha: 0.45),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [AppTheme.cyan, AppTheme.emerald],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.wifi_tethering_rounded, size: 21, color: Colors.white),
                  ),
                  const SizedBox(width: 11),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Wi-Fi File Beam',
                          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'PC → Phone over local Wi-Fi (Zero data)',
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, color: AppTheme.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 18),

              if (_starting)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 42),
                  child: Column(
                    children: [
                      CircularProgressIndicator(color: AppTheme.cyan),
                      SizedBox(height: 14),
                      Text(
                        'Starting local Wi-Fi beam...',
                        style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.rose.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.rose.withValues(alpha: 0.35)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, color: AppTheme.rose),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(fontSize: 12.5, color: AppTheme.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                // QR Code
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: AppTheme.cyan.withValues(alpha: 0.28),
                        blurRadius: 24,
                      ),
                    ],
                  ),
                  child: QrImageView(
                    data: _beamUrl,
                    version: QrVersions.auto,
                    size: 215,
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Color(0xFF0A0F1F),
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Color(0xFF0A0F1F),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // File info
                Text(
                  widget.title.trim().isNotEmpty ? widget.title.trim() : _fileName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 5),
                Text(
                  '${formatFileSize(_fileSize)}  •  LAN $_lanAddress',
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.cyan, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 14),

                // Live transfer status bar
                StreamBuilder<LanBeamTransferStatus>(
                  stream: _server.statusStream,
                  builder: (context, snap) {
                    final st = snap.data;
                    final bool active = st?.active == true;
                    final bool done = !active && (st?.completedCount ?? 0) > 0;
                    final pct = st?.progress ?? 0.0;

                    final Color accent = done
                        ? AppTheme.emerald
                        : (active ? AppTheme.cyan : AppTheme.accentHighlight);
                    final String statusMsg = active
                        ? 'Beaming to phone... ${pct.round()}% (${formatFileSize(st!.bytesSent)} / ${formatFileSize(st.totalBytes)})'
                        : done
                            ? 'Transfer complete! (${st!.completedCount}× sent)'
                            : 'Waiting for phone on the same Wi-Fi...';

                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.11),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: accent.withValues(alpha: 0.32)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                done
                                    ? Icons.check_circle_rounded
                                    : (active ? Icons.bolt_rounded : Icons.qr_code_scanner_rounded),
                                size: 17,
                                color: accent,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  statusMsg,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: done ? AppTheme.emerald : AppTheme.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (active || done) ...[
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: done ? 1.0 : (pct / 100.0).clamp(0.0, 1.0),
                                minHeight: 6,
                                backgroundColor: Colors.white.withValues(alpha: 0.10),
                                color: accent,
                              ),
                            ),
                          ] else ...[
                            const SizedBox(height: 5),
                            const Text(
                              'Scan with VeloGrab Mobile (Home → QR icon) or any phone camera on the same Wi-Fi.',
                              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary, height: 1.35),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ],

              const SizedBox(height: 15),
              Row(
                children: [
                  if (_beamUrl.isNotEmpty) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _beamUrl));
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Local Wi-Fi Beam link copied'),
                              behavior: SnackBarBehavior.floating,
                              duration: Duration(seconds: 2),
                            ),
                          );
                        },
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Copy URL'),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Stop & Close', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
