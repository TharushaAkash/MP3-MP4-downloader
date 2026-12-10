import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';
import '../services/format_parser.dart';
import '../services/lan_beam_server.dart';
import '../services/velo_share_server.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';

enum _ShareTab { send, receive, history }

class ShareView extends StatefulWidget {
  final AppController controller;

  const ShareView({super.key, required this.controller});

  @override
  State<ShareView> createState() => _ShareViewState();
}

class _ShareViewState extends State<ShareView> {
  _ShareTab _tab = _ShareTab.send;
  final TextEditingController _clipboardController = TextEditingController();
  final TextEditingController _manualQrUrlController = TextEditingController();

  // Active Send session server
  final VeloShareSenderServer _sender = VeloShareSenderServer();
  bool _senderRunning = false;
  bool _senderStarting = false;
  String _senderQrUrl = '';
  String _senderSelectedIp = '';
  int _senderPort = 0;
  String _senderRoute = '';
  String _senderKey = '';
  String _senderMode = 'send';
  List<LanIpCandidate> _senderCandidates = const [];

  // Active Receive session server
  final VeloShareReceiverServer _receiver = VeloShareReceiverServer();
  bool _receiverRunning = false;
  bool _receiverStarting = false;
  String _receiverQrUrl = '';
  String _receiverSelectedIp = '';
  int _receiverPort = 0;
  String _receiverRoute = '';
  String _receiverKey = '';
  List<LanIpCandidate> _receiverCandidates = const [];

  // Windows Firewall helper state
  bool _firewallAllowed = true;
  bool _configuringFirewall = false;

  // Active client pull/push progress
  VeloShareProgress? _clientProgress;
  String? _errorBanner;
  int _lastSeenNavVersion = 0;

  @override
  void initState() {
    super.initState();
    _lastSeenNavVersion = widget.controller.navigateToShareVersion;
    widget.controller.addListener(_onControllerChanged);
    if (Platform.isWindows) {
      _refreshFirewallStatus();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingQrIfAny());
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (widget.controller.navigateToShareVersion != _lastSeenNavVersion) {
      _lastSeenNavVersion = widget.controller.navigateToShareVersion;
      _consumePendingQrIfAny();
      if (widget.controller.stagedShareFiles.isNotEmpty && _tab != _ShareTab.send) {
        setState(() => _tab = _ShareTab.send);
      }
    }
  }

  Future<void> _consumePendingQrIfAny() async {
    final qr = widget.controller.consumePendingVeloShareQr();
    if (qr == null || !mounted) return;
    await _handleScannedShareQr(qr);
  }

  Future<void> _refreshFirewallStatus() async {
    final ok = await LanBeamServer.hasWindowsFirewallRule();
    if (mounted) setState(() => _firewallAllowed = ok);
  }

  Future<void> _allowFirewall() async {
    setState(() => _configuringFirewall = true);
    final ok = await LanBeamServer.allowWindowsFirewall();
    if (!mounted) return;
    setState(() {
      _configuringFirewall = false;
      _firewallAllowed = ok;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          ok
              ? 'Windows Firewall allowed for VeloShare & Wi-Fi Beam!'
              : 'Firewall permission was cancelled.',
        ),
      ),
    );
  }

  Future<void> _pickFiles() async {
    final picked = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      dialogTitle: 'Select files to share via VeloShare',
    );
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final paths = picked.files
        .map((f) => f.path)
        .whereType<String>()
        .where((s) => s.trim().isNotEmpty)
        .toList();
    if (paths.isNotEmpty) {
      widget.controller.stageShareFiles(paths, navigateToTab: false);
      if (_senderRunning) {
        await _startSenderSession(filesOnly: true);
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (text.trim().isEmpty) return;
    _clipboardController.text = text;
    if (mounted) setState(() {});
  }

  Future<void> _startSenderSession({required bool filesOnly}) async {
    setState(() {
      _senderStarting = true;
      _errorBanner = null;
    });
    try {
      final started = await _sender.start(
        filePaths: filesOnly ? widget.controller.stagedShareFiles : const [],
        clipboardText: filesOnly ? null : _clipboardController.text,
      );
      if (Platform.isWindows) {
        _firewallAllowed = await LanBeamServer.hasWindowsFirewallRule();
      }
      if (!mounted) return;
      setState(() {
        _senderRunning = true;
        _senderStarting = false;
        _senderQrUrl = started.qrUrl;
        _senderSelectedIp = started.ip;
        _senderPort = started.port;
        _senderRoute = started.route;
        _senderKey = started.sessionKey;
        _senderMode = started.mode;
        _senderCandidates = started.candidates;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _senderStarting = false;
        _errorBanner = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _stopSenderSession() async {
    await _sender.stop();
    if (mounted) {
      setState(() {
        _senderRunning = false;
        _senderQrUrl = '';
      });
    }
  }

  void _selectSenderIp(String ip) {
    if (ip == _senderSelectedIp || _senderPort <= 0) return;
    setState(() {
      _senderSelectedIp = ip;
      _senderQrUrl = VeloShareSenderServer.buildQrUrl(
        ip: ip,
        port: _senderPort,
        route: _senderRoute,
        mode: _senderMode,
        sessionKey: _senderKey,
      );
    });
  }

  Future<void> _startReceiverSession() async {
    final outDir = widget.controller.veloShareOutputDir;
    if (outDir.isEmpty) {
      setState(() => _errorBanner = 'Storage folder is not ready yet.');
      return;
    }
    setState(() {
      _receiverStarting = true;
      _errorBanner = null;
    });
    try {
      final started = await _receiver.start(
        outputDir: outDir,
        onItemReceived: (item) async {
          await widget.controller.recordVeloShareItem(item);
        },
      );
      if (Platform.isWindows) {
        _firewallAllowed = await LanBeamServer.hasWindowsFirewallRule();
      }
      if (!mounted) return;
      setState(() {
        _receiverRunning = true;
        _receiverStarting = false;
        _receiverQrUrl = started.qrUrl;
        _receiverSelectedIp = started.ip;
        _receiverPort = started.port;
        _receiverRoute = started.route;
        _receiverKey = started.sessionKey;
        _receiverCandidates = started.candidates;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _receiverStarting = false;
        _errorBanner = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _stopReceiverSession() async {
    await _receiver.stop();
    if (mounted) {
      setState(() {
        _receiverRunning = false;
        _receiverQrUrl = '';
      });
    }
  }

  void _selectReceiverIp(String ip) {
    if (ip == _receiverSelectedIp || _receiverPort <= 0) return;
    setState(() {
      _receiverSelectedIp = ip;
      _receiverQrUrl = VeloShareReceiverServer.buildQrUrl(
        ip: ip,
        port: _receiverPort,
        route: _receiverRoute,
        sessionKey: _receiverKey,
      );
    });
  }

  Future<void> _scanQrAndHandle({bool preferPushFiles = false, bool preferPushClipboard = false}) async {
    final scanned = await widget.controller.scanQrForRawUrl();
    if (!mounted || scanned == null) return;
    await _handleScannedShareQr(
      scanned,
      preferPushFiles: preferPushFiles,
      preferPushClipboard: preferPushClipboard,
    );
  }

  Future<void> _handleScannedShareQr(
    String qrUrl, {
    bool preferPushFiles = false,
    bool preferPushClipboard = false,
  }) async {
    final mode = VeloShareClient.getVeloShareMode(qrUrl);
    if (mode == null) {
      setState(() => _errorBanner = 'Not a VeloShare QR code. Open VeloShare on the other device first.');
      return;
    }

    setState(() => _errorBanner = null);

    // 1. Scanned a Receiver QR (`veloshare=recv`) -> push staged files or clipboard!
    if (mode == 'recv') {
      if (preferPushClipboard && _clipboardController.text.trim().isNotEmpty) {
        try {
          final item = await VeloShareClient.pushClipboardToReceiver(
            qrUrl: qrUrl,
            text: _clipboardController.text,
          );
          await widget.controller.recordVeloShareItem(item);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              behavior: SnackBarBehavior.floating,
              content: Text('Clipboard text pushed directly to PC ✓'),
            ),
          );
        } catch (e) {
          if (mounted) setState(() => _errorBanner = e.toString().replaceFirst('Exception: ', ''));
        }
        return;
      }

      List<String> filesToSend = List<String>.from(widget.controller.stagedShareFiles);
      if (filesToSend.isEmpty && !preferPushClipboard) {
        final picked = await FilePicker.platform.pickFiles(
          allowMultiple: true,
          dialogTitle: 'Select file(s) to send',
        );
        filesToSend = picked?.files.map((f) => f.path).whereType<String>().toList() ?? [];
      }
      if (filesToSend.isEmpty) {
        if (_clipboardController.text.trim().isNotEmpty) {
          await _handleScannedShareQr(qrUrl, preferPushClipboard: true);
        }
        return;
      }

      try {
        final sentItems = await VeloShareClient.pushFilesToReceiver(
          qrUrl: qrUrl,
          filePaths: filesToSend,
          onProgress: (prog) {
            if (mounted) setState(() => _clientProgress = prog);
          },
        );
        for (final item in sentItems) {
          await widget.controller.recordVeloShareItem(item);
        }
        if (!mounted) return;
        setState(() => _clientProgress = null);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            content: Text('Sent ${sentItems.length} file${sentItems.length == 1 ? '' : 's'} at Wi-Fi speed ✓'),
          ),
        );
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _clientProgress = null;
          _errorBanner = e.toString().replaceFirst('Exception: ', '');
        });
      }
      return;
    }

    // 2. Scanned a Sender QR (`veloshare=send` or `veloshare=clip`) -> pull files or clipboard!
    setState(() => _tab = _ShareTab.receive);
    try {
      final outDir = widget.controller.veloShareOutputDir;
      final received = await VeloShareClient.pullFromSender(
        qrUrl: qrUrl,
        outputDir: outDir,
        onProgress: (prog) {
          if (mounted) setState(() => _clientProgress = prog);
        },
      );
      for (final item in received) {
        await widget.controller.recordVeloShareItem(item);
      }
      if (!mounted) return;
      setState(() => _clientProgress = null);
      final hasClip = received.any((r) => r.kind == 'clipboard');
      final fileCount = received.where((r) => r.kind == 'file').length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            hasClip && fileCount == 0
                ? 'Clipboard received & copied automatically ✓'
                : 'Received $fileCount verified file${fileCount == 1 ? '' : 's'} ✓',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _clientProgress = null;
        _errorBanner = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    _clipboardController.dispose();
    _manualQrUrlController.dispose();
    _sender.dispose();
    _receiver.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final isDesktop = !Platform.isAndroid && !Platform.isIOS;
    final staged = c.stagedShareFiles;
    final history = c.shareHistory;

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
                          shaderCallback: (b) => AppTheme.brandTextGradient.createShader(b),
                          child: const Text(
                            'VeloShare',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -0.6,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 9),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.cyan.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.42)),
                          ),
                          child: const Text(
                            'LAN • 0 DATA',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.cyan,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'High-speed local Wi-Fi File & Clipboard transfer • PC ↔ Phone',
                      style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
                if (isDesktop && c.veloShareOutputDir.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () async {
                      final dir = Directory(c.veloShareOutputDir);
                      if (!await dir.exists()) await dir.create(recursive: true);
                      await c.openFile(dir.path);
                    },
                    icon: const Icon(Icons.folder_open_rounded, size: 17),
                    label: const Text('Shared Folder', style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
            const SizedBox(height: 14),

            // Mode Switcher Pills
            Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: AppTheme.surface.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
              ),
              child: Row(
                children: [
                  _ModeTabButton(
                    icon: Icons.upload_rounded,
                    label: 'Send',
                    badge: staged.length,
                    selected: _tab == _ShareTab.send,
                    onTap: () => setState(() => _tab = _ShareTab.send),
                  ),
                  const SizedBox(width: 4),
                  _ModeTabButton(
                    icon: Icons.download_rounded,
                    label: 'Receive',
                    selected: _tab == _ShareTab.receive,
                    onTap: () => setState(() => _tab = _ShareTab.receive),
                  ),
                  const SizedBox(width: 4),
                  _ModeTabButton(
                    icon: Icons.history_rounded,
                    label: 'History',
                    badge: history.length,
                    selected: _tab == _ShareTab.history,
                    onTap: () => setState(() => _tab = _ShareTab.history),
                  ),
                ],
              ),
            ),

            // Error Banner
            if (_errorBanner != null) ...[
              const SizedBox(height: 12),
              GlassCard(
                padding: const EdgeInsets.all(12),
                radius: 16,
                borderColor: AppTheme.rose.withValues(alpha: 0.45),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded, size: 18, color: AppTheme.rose),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(_errorBanner!, style: const TextStyle(fontSize: 12.5)),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _errorBanner = null),
                      icon: const Icon(Icons.close_rounded, size: 17),
                    ),
                  ],
                ),
              ),
            ],

            // Active Client Pull/Push Progress Banner
            if (_clientProgress != null && _clientProgress!.active) ...[
              const SizedBox(height: 12),
              _TransferProgressCard(progress: _clientProgress!, accent: AppTheme.cyan),
            ],

            // Latest Received Clipboard Card
            if (c.latestReceivedClipboard != null && c.latestReceivedClipboard!.isNotEmpty) ...[
              const SizedBox(height: 12),
              GlassCard(
                padding: const EdgeInsets.all(14),
                radius: 18,
                borderColor: AppTheme.emerald.withValues(alpha: 0.42),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.content_paste_go_rounded, size: 17, color: AppTheme.emerald),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Received Clipboard (Auto-Copied ✓)',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.emerald,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: c.latestReceivedClipboard!));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Copied to clipboard'), behavior: SnackBarBehavior.floating),
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 15),
                          label: const Text('Copy'),
                        ),
                        const SizedBox(width: 4),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: AppTheme.textSecondary,
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: c.clearReceivedClipboard,
                          icon: const Icon(Icons.close_rounded, size: 15),
                          label: const Text('Clear'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SelectableText(
                      c.latestReceivedClipboard!,
                      maxLines: 4,
                      style: const TextStyle(fontSize: 12.5, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 14),

            if (_tab == _ShareTab.send) _buildSendTab(context, c, isDesktop, staged),
            if (_tab == _ShareTab.receive) _buildReceiveTab(context, isDesktop),
            if (_tab == _ShareTab.history) _buildHistoryTab(context, c, isDesktop, history),
          ],
        ),
      ),
    );
  }

  Widget _buildSendTab(BuildContext context, AppController c, bool isDesktop, List<String> staged) {
    int totalBytes = 0;
    for (final fp in staged) {
      try {
        totalBytes += File(fp).lengthSync();
      } catch (_) {}
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Device Files Picker / Drag & Drop Card
        GlassCard(
          padding: const EdgeInsets.all(18),
          radius: 22,
          borderColor: staged.isNotEmpty
              ? AppTheme.cyan.withValues(alpha: 0.42)
              : Colors.white.withValues(alpha: 0.09),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.drive_folder_upload_rounded, size: 20, color: AppTheme.cyan),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Text(
                      'Send Any Device Files',
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (staged.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        c.clearStagedShareFiles();
                        if (_senderRunning && _senderMode == 'send') await _stopSenderSession();
                      },
                      child: const Text('Clear All', style: TextStyle(color: AppTheme.rose)),
                    ),
                ],
              ),
              const SizedBox(height: 10),

              // Drop Zone (Desktop) / File Picker Box (Mobile)
              InkWell(
                onTap: _pickFiles,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
                  decoration: BoxDecoration(
                    color: AppTheme.cyan.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: AppTheme.cyan.withValues(alpha: 0.35),
                      width: 1.3,
                    ),
                  ),
                  child: Column(
                    children: [
                      const Icon(Icons.cloud_upload_outlined, size: 32, color: AppTheme.cyan),
                      const SizedBox(height: 8),
                      Text(
                        isDesktop
                            ? 'Drag & Drop Files Anywhere on This Window — or Click to Browse'
                            : 'Tap to Pick Any Files (Photos, Videos, PDFs, APKs)',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isDesktop
                            ? 'Tip: Right-click any file in Windows Explorer → "Send with VeloGrab Share"'
                            : 'Supports selecting multiple files at once • 512 KB high-speed Wi-Fi streaming',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),

              if (staged.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '${staged.length} file${staged.length == 1 ? '' : 's'} ready • ${formatFileSize(totalBytes)} total',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.cyan),
                ),
                const SizedBox(height: 8),
                ...staged.map((fp) {
                  int sz = 0;
                  try {
                    sz = File(fp).lengthSync();
                  } catch (_) {}
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.04),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.insert_drive_file_outlined, size: 17, color: AppTheme.cyan),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              p.basename(fp),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            formatFileSize(sz),
                            style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            padding: EdgeInsets.zero,
                            onPressed: () => c.removeStagedShareFile(fp),
                            icon: const Icon(Icons.close_rounded, size: 16, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _senderStarting ? null : () => _startSenderSession(filesOnly: true),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.cyan,
                        foregroundColor: const Color(0xFF050814),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                      ),
                      icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                      label: Text(
                        _senderStarting ? 'Starting...' : 'Generate Share QR (${staged.length})',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                    if (Platform.isAndroid)
                      FilledButton.icon(
                        onPressed: () => _scanQrAndHandle(preferPushFiles: true),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.emerald,
                          foregroundColor: const Color(0xFF050814),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        ),
                        icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                        label: const Text('Scan PC Receive QR (Send to PC)', style: TextStyle(fontWeight: FontWeight.w900)),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. Instant Clipboard / Text Share Card
        GlassCard(
          padding: const EdgeInsets.all(18),
          radius: 22,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.content_paste_rounded, size: 19, color: AppTheme.accentHighlight),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Text(
                      'Share Clipboard / Text',
                      style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _pasteFromClipboard,
                    icon: const Icon(Icons.content_paste_go_rounded, size: 16),
                    label: const Text('Paste Clipboard'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _clipboardController,
                maxLines: 3,
                minLines: 2,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'Paste text, notes, links, or codes to beam instantly to your other device...',
                ),
              ),
              const SizedBox(height: 11),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _clipboardController.text.trim().isEmpty || _senderStarting
                        ? null
                        : () => _startSenderSession(filesOnly: false),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.accentPrimary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                    ),
                    icon: const Icon(Icons.qr_code_rounded, size: 17),
                    label: const Text('Share Text via QR', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  if (Platform.isAndroid)
                    OutlinedButton.icon(
                      onPressed: _clipboardController.text.trim().isEmpty
                          ? null
                          : () => _scanQrAndHandle(preferPushClipboard: true),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.emerald,
                        side: BorderSide(color: AppTheme.emerald.withValues(alpha: 0.45)),
                      ),
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 17),
                      label: const Text('Scan PC QR & Push Text', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                ],
              ),
            ],
          ),
        ),

        // 3. Active Sender QR Code Panel
        if (_senderRunning) ...[
          const SizedBox(height: 14),
          GlassCard(
            padding: const EdgeInsets.all(20),
            radius: 24,
            borderColor: AppTheme.cyan.withValues(alpha: 0.45),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.wifi_tethering_rounded, size: 20, color: AppTheme.cyan),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        _senderMode == 'clip'
                            ? 'Clipboard Share Active (Auto-expires in 10m)'
                            : 'High-Speed File Share Active (Auto-expires in 10m)',
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _stopSenderSession,
                      style: OutlinedButton.styleFrom(foregroundColor: AppTheme.rose),
                      icon: const Icon(Icons.stop_circle_outlined, size: 16),
                      label: const Text('Stop'),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [BoxShadow(color: AppTheme.cyan.withValues(alpha: 0.25), blurRadius: 22)],
                  ),
                  child: QrImageView(
                    data: _senderQrUrl,
                    version: QrVersions.auto,
                    size: 215,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'LAN $_senderSelectedIp:$_senderPort  •  Session Key Protected',
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.cyan, fontWeight: FontWeight.w700),
                ),
                if (_senderCandidates.length > 1) ...[
                  const SizedBox(height: 8),
                  _AdapterIpChips(
                    candidates: _senderCandidates,
                    selectedIp: _senderSelectedIp,
                    accent: AppTheme.cyan,
                    onSelect: _selectSenderIp,
                  ),
                ],
                if (Platform.isWindows && !_firewallAllowed) ...[
                  const SizedBox(height: 10),
                  _FirewallBanner(busy: _configuringFirewall, onAllow: _allowFirewall),
                ],
                const SizedBox(height: 12),
                StreamBuilder<VeloShareProgress>(
                  stream: _sender.progressStream,
                  builder: (context, snap) {
                    final prog = snap.data;
                    if (prog == null) {
                      return const Text(
                        'Scan this QR with VeloGrab Mobile (Share → Receive → Scan QR) or any phone camera.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      );
                    }
                    return _TransferProgressCard(progress: prog, accent: AppTheme.cyan);
                  },
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildReceiveTab(BuildContext context, bool isDesktop) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (Platform.isAndroid) ...[
          FilledButton.icon(
            onPressed: () => _scanQrAndHandle(),
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.cyan,
              foregroundColor: const Color(0xFF050814),
              padding: const EdgeInsets.symmetric(vertical: 15),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            ),
            icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
            label: const Text(
              'Scan PC Share QR to Receive Files / Clipboard',
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900),
            ),
          ),
          const SizedBox(height: 14),
        ],

        // Receiver Server Card (PC receives from Phone, or Phone receives from another device)
        GlassCard(
          padding: const EdgeInsets.all(20),
          radius: 24,
          borderColor: AppTheme.emerald.withValues(alpha: 0.42),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.download_for_offline_rounded, size: 21, color: AppTheme.emerald),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isDesktop ? 'Receive Files & Clipboard from Phone' : 'Receive from Another Device',
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                        const Text(
                          'Token-protected local Wi-Fi receiver • SHA-256 verified',
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (_receiverRunning)
                    OutlinedButton.icon(
                      onPressed: _stopReceiverSession,
                      style: OutlinedButton.styleFrom(foregroundColor: AppTheme.rose),
                      icon: const Icon(Icons.stop_circle_outlined, size: 16),
                      label: const Text('Stop'),
                    )
                  else
                    FilledButton.icon(
                      onPressed: _receiverStarting ? null : _startReceiverSession,
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.emerald,
                        foregroundColor: const Color(0xFF050814),
                      ),
                      icon: const Icon(Icons.wifi_tethering_rounded, size: 17),
                      label: Text(
                        _receiverStarting ? 'Starting...' : 'Show Receive QR',
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                ],
              ),
              if (_receiverRunning) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [BoxShadow(color: AppTheme.emerald.withValues(alpha: 0.25), blurRadius: 22)],
                  ),
                  child: QrImageView(
                    data: _receiverQrUrl,
                    version: QrVersions.auto,
                    size: 215,
                    backgroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Receiver LAN $_receiverSelectedIp:$_receiverPort  •  Auto-expires in 10m',
                  style: const TextStyle(fontSize: 11.5, color: AppTheme.emerald, fontWeight: FontWeight.w700),
                ),
                if (_receiverCandidates.length > 1) ...[
                  const SizedBox(height: 8),
                  _AdapterIpChips(
                    candidates: _receiverCandidates,
                    selectedIp: _receiverSelectedIp,
                    accent: AppTheme.emerald,
                    onSelect: _selectReceiverIp,
                  ),
                ],
                if (Platform.isWindows && !_firewallAllowed) ...[
                  const SizedBox(height: 10),
                  _FirewallBanner(busy: _configuringFirewall, onAllow: _allowFirewall),
                ],
                const SizedBox(height: 12),
                StreamBuilder<VeloShareProgress>(
                  stream: _receiver.progressStream,
                  builder: (context, snap) {
                    final prog = snap.data;
                    if (prog == null) {
                      return const Text(
                        'On Android: pick files or text in Share → Send → tap "Scan PC Receive QR". Or scan with any phone camera!',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      );
                    }
                    return _TransferProgressCard(progress: prog, accent: AppTheme.emerald);
                  },
                ),
              ],
              const SizedBox(height: 14),
              // Manual Share URL pull fallback (helpful on Desktop without camera)
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _manualQrUrlController,
                      style: const TextStyle(fontSize: 12),
                      decoration: const InputDecoration(
                        hintText: 'Or paste a VeloShare URL to pull files / clipboard...',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () {
                      final u = _manualQrUrlController.text.trim();
                      if (u.isEmpty) return;
                      _manualQrUrlController.clear();
                      _handleScannedShareQr(u);
                    },
                    child: const Text('Pull', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildHistoryTab(
    BuildContext context,
    AppController c,
    bool isDesktop,
    List<VeloShareTransferItem> history,
  ) {
    if (history.isEmpty) {
      return GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 34),
        radius: 22,
        child: const Column(
          children: [
            Icon(Icons.swap_horiz_rounded, size: 36, color: AppTheme.cyan),
            SizedBox(height: 12),
            Text('No VeloShare transfers yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            SizedBox(height: 5),
            Text(
              'Files and clipboard snippets shared via VeloShare appear here — completely separate from your Download Center.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary, height: 1.4),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: c.clearShareHistory,
            icon: const Icon(Icons.delete_sweep_rounded, size: 17, color: AppTheme.textSecondary),
            label: const Text('Clear Share History', style: TextStyle(color: AppTheme.textSecondary)),
          ),
        ),
        ...history.map((item) {
          final isRx = item.direction == 'received';
          final isClip = item.kind == 'clipboard';
          return Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: GlassCard(
              padding: const EdgeInsets.all(14),
              radius: 18,
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: (isRx ? AppTheme.emerald : AppTheme.cyan).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      isClip
                          ? Icons.content_paste_rounded
                          : (isRx ? Icons.download_done_rounded : Icons.upload_rounded),
                      size: 20,
                      color: isRx ? AppTheme.emerald : AppTheme.cyan,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 8,
                          children: [
                            Text(
                              '${isRx ? 'Received' : 'Sent'} • ${isClip ? 'Clipboard' : formatFileSize(item.sizeBytes)}',
                              style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                            ),
                            if (item.isVerified)
                              const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.verified_rounded, size: 13, color: AppTheme.emerald),
                                  SizedBox(width: 3),
                                  Text(
                                    'Verified',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.emerald,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (isClip && item.textContent != null)
                    OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: item.textContent!));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Copied text'), behavior: SnackBarBehavior.floating),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 15),
                      label: const Text('Copy'),
                    )
                  else if (isDesktop && item.filePath != null) ...[
                    IconButton(
                      tooltip: 'Open file',
                      onPressed: () => c.openFile(item.filePath!),
                      icon: const Icon(Icons.open_in_new_rounded, size: 18, color: AppTheme.emerald),
                    ),
                    IconButton(
                      tooltip: 'Show in folder',
                      onPressed: () => c.openFile(item.filePath!, revealInFolder: true),
                      icon: const Icon(Icons.folder_open_rounded, size: 18, color: AppTheme.textSecondary),
                    ),
                  ],
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final int badge;
  final bool selected;
  final VoidCallback onTap;

  const _ModeTabButton({
    required this.icon,
    required this.label,
    this.badge = 0,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 170),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            gradient: selected ? AppTheme.primaryGradient : null,
            borderRadius: BorderRadius.circular(13),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 17, color: selected ? Colors.white : AppTheme.textSecondary),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                  color: selected ? Colors.white : AppTheme.textSecondary,
                ),
              ),
              if (badge > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: selected ? Colors.black.withValues(alpha: 0.25) : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    '$badge',
                    style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _TransferProgressCard extends StatelessWidget {
  final VeloShareProgress progress;
  final Color accent;

  const _TransferProgressCard({required this.progress, required this.accent});

  @override
  Widget build(BuildContext context) {
    final pct = progress.progress;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                progress.active ? Icons.bolt_rounded : Icons.check_circle_rounded,
                size: 17,
                color: progress.active ? accent : AppTheme.emerald,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  progress.active
                      ? '${progress.totalFiles > 1 ? '[${progress.currentFileIndex}/${progress.totalFiles}] ' : ''}${progress.label}'
                      : (progress.label.isNotEmpty ? progress.label : 'Transfer complete ✓'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                ),
              ),
              if (progress.speedText.isNotEmpty)
                Text(
                  progress.speedText,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: accent),
                ),
            ],
          ),
          if (progress.active) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: (pct / 100.0).clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: Colors.white.withValues(alpha: 0.10),
                color: accent,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              '${pct.round()}%  •  ${formatFileSize(progress.bytesTransferred)} / ${formatFileSize(progress.totalBytes)}'
              '${progress.etaText.isNotEmpty ? '  •  ${progress.etaText} left' : ''}',
              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
            ),
          ],
        ],
      ),
    );
  }
}

class _AdapterIpChips extends StatelessWidget {
  final List<LanIpCandidate> candidates;
  final String selectedIp;
  final Color accent;
  final ValueChanged<String> onSelect;

  const _AdapterIpChips({
    required this.candidates,
    required this.selectedIp,
    required this.accent,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.center,
      children: candidates.take(4).map((cand) {
        final active = cand.ip == selectedIp;
        return InkWell(
          onTap: () => onSelect(cand.ip),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: active ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: active ? accent : Colors.white.withValues(alpha: 0.12)),
            ),
            child: Text(
              '${cand.interfaceName}: ${cand.ip}',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: active ? Colors.white : AppTheme.textSecondary,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

class _FirewallBanner extends StatelessWidget {
  final bool busy;
  final VoidCallback onAllow;

  const _FirewallBanner({required this.busy, required this.onAllow});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: AppTheme.amber.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.amber.withValues(alpha: 0.40)),
      ),
      child: Row(
        children: [
          const Icon(Icons.security_rounded, size: 17, color: AppTheme.amber),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Allow Windows Firewall once so phones on Wi-Fi / Hotspot can connect.',
              style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: busy ? null : onAllow,
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.amber,
              foregroundColor: const Color(0xFF050814),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              minimumSize: Size.zero,
            ),
            child: Text(busy ? '...' : 'Allow', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900)),
          ),
        ],
      ),
    );
  }
}
