import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../services/format_parser.dart';
import '../services/lan_beam_server.dart';
import '../state/app_controller.dart';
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
/// live QR code dialog so another device (Phone or PC) can receive the file directly over local
/// Wi-Fi with zero internet data and zero USB cable. On Android, also offers 1-tap "Push to PC"
/// by scanning Desktop's Receive QR.
Future<void> showLanBeamDialog(
  BuildContext context, {
  required String filePath,
  required String title,
  AppController? controller,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _LanBeamDialog(
      filePath: filePath,
      title: title,
      controller: controller,
    ),
  );
}

class _LanBeamDialog extends StatefulWidget {
  final String filePath;
  final String title;
  final AppController? controller;

  const _LanBeamDialog({
    required this.filePath,
    required this.title,
    this.controller,
  });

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

  Future<void> _pushToPcViaQr() async {
    final c = widget.controller;
    if (c == null) return;
    final scanned = await c.scanQrForRawUrl();
    if (!mounted || scanned == null) return;
    if (!AppController.isLanBeamPushUrl(scanned)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Open "Receive" on VeloGrab Desktop first and scan its Receive QR.'),
        ),
      );
      return;
    }
    Navigator.of(context).pop();
    c.pushFileToLanBeamReceiver(
      pushUrl: scanned,
      filePath: widget.filePath,
      title: widget.title,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAndroid = Platform.isAndroid;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 410),
        child: GlassCard(
          padding: const EdgeInsets.all(22),
          radius: 26,
          borderColor: AppTheme.cyan.withValues(alpha: 0.45),
          child: SingleChildScrollView(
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
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Wi-Fi File Beam',
                            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            isAndroid
                                ? 'Phone → PC / Phone over local Wi-Fi (0 data)'
                                : 'PC → Phone over local Wi-Fi (0 data)',
                            style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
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
                if (isAndroid && widget.controller != null) ...[
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _pushToPcViaQr,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.cyan,
                        foregroundColor: const Color(0xFF050814),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 19),
                      label: const Text(
                        'Scan PC Receive QR (Send to PC)',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),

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
      ),
    );
  }
}

/// Opens the Desktop / Receiver side of 2-Way Wi-Fi Beam: starts `LanBeamReceiverServer`
/// and displays a scannable QR code (`velograb_push=1`) so Android VeloGrab (or any phone camera)
/// can push files straight into the PC's download folder over local Wi-Fi with zero internet data.
Future<void> showLanBeamReceiveDialog(
  BuildContext context, {
  required AppController controller,
}) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _LanBeamReceiveDialog(controller: controller),
  );
}

class _LanBeamReceiveDialog extends StatefulWidget {
  final AppController controller;

  const _LanBeamReceiveDialog({required this.controller});

  @override
  State<_LanBeamReceiveDialog> createState() => _LanBeamReceiveDialogState();
}

class _LanBeamReceiveDialogState extends State<_LanBeamReceiveDialog> {
  final LanBeamReceiverServer _receiver = LanBeamReceiverServer();
  final TextEditingController _pullUrlController = TextEditingController();
  bool _starting = true;
  String? _error;
  String _pushUrl = '';
  String _lanAddress = '';
  final List<LanBeamReceivedFile> _receivedFiles = [];

  @override
  void initState() {
    super.initState();
    _startReceiver();
  }

  Future<void> _startReceiver() async {
    try {
      final dir = widget.controller.effectiveDownloadDir;
      if (dir.isEmpty) {
        throw Exception('Download folder is not ready yet.');
      }
      final started = await _receiver.start(
        outputDir: dir,
        onFileReceived: (received) async {
          await widget.controller.recordReceivedBeamFile(received);
          if (mounted) {
            setState(() => _receivedFiles.insert(0, received));
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _pushUrl = started.pushUrl;
        _lanAddress = '${started.ip}:${started.port}';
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

  void _pullFromUrl() {
    final url = _pullUrlController.text.trim();
    if (url.isEmpty || !RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) return;
    Navigator.of(context).pop();
    widget.controller.receiveLanBeamFile(url);
  }

  @override
  void dispose() {
    _pullUrlController.dispose();
    _receiver.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: GlassCard(
          padding: const EdgeInsets.all(22),
          radius: 26,
          borderColor: AppTheme.emerald.withValues(alpha: 0.45),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AppTheme.emerald, AppTheme.cyan],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.download_for_offline_rounded, size: 21, color: Colors.white),
                    ),
                    const SizedBox(width: 11),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Receive from Phone',
                            style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800),
                          ),
                          Text(
                            'Phone → PC over local Wi-Fi (Zero data)',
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
                const SizedBox(height: 16),
                if (_starting)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Column(
                      children: [
                        CircularProgressIndicator(color: AppTheme.emerald),
                        SizedBox(height: 14),
                        Text(
                          'Starting local Wi-Fi receiver...',
                          style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  )
                else if (_error != null)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTheme.rose.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.rose.withValues(alpha: 0.35)),
                    ),
                    child: Text(_error!, style: const TextStyle(fontSize: 12.5)),
                  )
                else ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.emerald.withValues(alpha: 0.25),
                          blurRadius: 24,
                        ),
                      ],
                    ),
                    child: QrImageView(
                      data: _pushUrl,
                      version: QrVersions.auto,
                      size: 205,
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
                  const SizedBox(height: 12),
                  Text(
                    'Receiver LAN $_lanAddress',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppTheme.emerald,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 12),
                  StreamBuilder<LanBeamTransferStatus>(
                    stream: _receiver.statusStream,
                    builder: (context, snap) {
                      final st = snap.data;
                      final active = st?.active == true;
                      final done = !active && (st?.completedCount ?? 0) > 0;
                      final pct = st?.progress ?? 0.0;
                      final accent = done
                          ? AppTheme.emerald
                          : (active ? AppTheme.cyan : AppTheme.accentHighlight);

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
                                    active
                                        ? 'Receiving from phone... ${pct.round()}% (${formatFileSize(st!.bytesSent)})'
                                        : done
                                            ? 'Received ${_receivedFiles.length} file${_receivedFiles.length == 1 ? '' : 's'} into Downloads!'
                                            : 'Waiting for phone on the same Wi-Fi...',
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
                                'On Android: tap "Beam" on any file (or "Beam File") → "Scan PC Receive QR". Or scan with any phone camera!',
                                style: TextStyle(fontSize: 11, color: AppTheme.textSecondary, height: 1.35),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                  if (_receivedFiles.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    for (final f in _receivedFiles.take(3))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle_rounded, size: 15, color: AppTheme.emerald),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                f.fileName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                              ),
                            ),
                            Text(
                              formatFileSize(f.fileSize),
                              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                            ),
                          ],
                        ),
                      ),
                  ],
                  const SizedBox(height: 12),
                  // Optional Pull-by-URL fallback
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _pullUrlController,
                          style: const TextStyle(fontSize: 12),
                          decoration: const InputDecoration(
                            hintText: 'Or paste Phone Beam URL to pull...',
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                          ),
                          onSubmitted: (_) => _pullFromUrl(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _pullFromUrl,
                        child: const Text('Pull', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Stop & Close', style: TextStyle(fontWeight: FontWeight.w800)),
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
