import 'dart:async';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:qr_flutter/qr_flutter.dart';
import '../l10n/app_strings.dart';
import '../services/format_parser.dart';
import '../services/lan_beam_server.dart';
import '../services/quick_radar_service.dart';
import '../services/velo_share_server.dart';
import '../state/app_controller.dart';
import 'app_theme.dart';
import 'error_prompt.dart';
import 'onboarding_tour.dart';
import 'pro_upgrade_dialog.dart';
import 'quick_radar_widget.dart';
import 'velo_toast.dart';

enum _ShareTab { send, receive, history }

enum _TransferMethod { qrShare, quickRadar }

class ShareView extends StatefulWidget {
  final AppController controller;
  final TourAnchors? tourAnchors;

  const ShareView({super.key, required this.controller, this.tourAnchors});

  @override
  State<ShareView> createState() => _ShareViewState();
}

class _ShareViewState extends State<ShareView> {
  _ShareTab _tab = _ShareTab.send;
  _TransferMethod _method = _TransferMethod.qrShare;
  final TextEditingController _clipboardController = TextEditingController();
  final TextEditingController _manualQrUrlController = TextEditingController();
  final TextEditingController _deviceNameController = TextEditingController();

  // Quick Radar state (backed by AppController's global auto-active radarService)
  bool _radarTogglingVisible = false;
  bool _radarSending = false;
  String? _radarSendingDeviceId;
  bool _radarSendClipboardMode = false;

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
    _initQuickRadar();
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumePendingQrIfAny());
  }

  Future<void> _initQuickRadar() async {
    if (_deviceNameController.text.isEmpty) {
      _deviceNameController.text = widget.controller.effectiveRadarDeviceName;
    }
    if (!widget.controller.radarVisible && !widget.controller.radarUserDisabled) {
      unawaited(widget.controller.startGlobalQuickRadar());
    }
  }

  String get _effectiveDeviceName {
    final v = _deviceNameController.text.trim();
    if (v.isNotEmpty) return v;
    return widget.controller.effectiveRadarDeviceName;
  }

  /// Radar devices STRICTLY filtered to Paired / Trusted VeloGrab devices only:
  /// 1. Paired devices currently open in VeloGrab on Fast Wi-Fi / Hotspot.
  /// 2. Paired devices with a saved Bluetooth address (offline fallback when BT is ON & not already on Wi-Fi).
  List<RadarDevice> get _pairedRadarDevices {
    final c = widget.controller;
    final onlineWifiById = <String, RadarDevice>{
      for (final d in c.discoveredWifiRadarDevices) d.deviceId: d,
    };

    final result = <RadarDevice>[];
    for (final trusted in c.trustedRadarDevices) {
      final online = onlineWifiById[trusted.deviceId];
      if (online != null) {
        result.add(online);
      } else if (c.btSupported && c.btEnabled && (trusted.btAddress ?? '').isNotEmpty) {
        result.add(RadarDevice(
          id: 'bt_${trusted.deviceId}',
          deviceId: trusted.deviceId,
          name: trusted.name,
          platform: trusted.platform,
          transport: RadarTransport.bluetooth,
          btAddress: trusted.btAddress,
          btPaired: true,
          lastSeen: DateTime.now(),
        ));
      }
    }
    return result;
  }

  /// Nearby VeloGrab apps currently open on Wi-Fi/Hotspot that are NOT paired yet
  /// (shown ONLY inside the "Pair New Device" sheet, never cluttering the main Radar).
  List<RadarDevice> get _nearbyUnpairedWifiDevices {
    final c = widget.controller;
    return c.discoveredWifiRadarDevices
        .where((d) => d.allowPairing && c.findTrustedRadarDevice(d.deviceId) == null)
        .toList();
  }

  Future<void> _selectTransferMethod(_TransferMethod method) async {
    if (_method == method) return;
    setState(() {
      _method = method;
      _errorBanner = null;
    });
  }

  Future<void> _toggleRadarVisible(bool enable) async {
    if (_radarTogglingVisible) return;
    setState(() {
      _radarTogglingVisible = true;
      _errorBanner = null;
    });
    await widget.controller.setRadarDeviceName(_effectiveDeviceName);
    await widget.controller.setRadarVisibleManual(enable);
    if (Platform.isWindows) {
      _firewallAllowed = await LanBeamServer.hasWindowsFirewallRule();
    }
    if (mounted) {
      setState(() => _radarTogglingVisible = false);
    }
  }

  Future<void> _openPairNewDeviceFlow() async {
    final c = widget.controller;
    if (!c.radarService.isScanning) {
      unawaited(c.startGlobalQuickRadar());
    }
    if (!mounted) return;

    final chosen = await showPairNewDeviceDialog(
      context,
      wifiDevicesStream: c.radarService.devicesStream,
      initialWifiDevices: c.discoveredWifiRadarDevices,
      isAlreadyPaired: (id) => c.findTrustedRadarDevice(id) != null,
      probeDirectIp: (ip) => c.radarService.probeDirectIp(
        ip,
        connectTimeout: const Duration(milliseconds: 1500),
      ),
      onRescan: () => unawaited(c.startGlobalQuickRadar()),
      loadBtCandidates: BluetoothQuickShareChannel.scanOsBluetoothCandidates,
    );
    if (chosen == null || !mounted) return;

    final pin = QuickRadarLanService.generatePairingPin();
    bool cancelled = false;
    BuildContext? dialogCtx;

    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        dialogCtx = ctx;
        return buildSenderPinWaitingDialog(
          context: ctx,
          targetName: chosen.name,
          pin: pin,
          transport: chosen.transport,
          onCancel: () {
            cancelled = true;
            Navigator.of(ctx).pop();
          },
        );
      },
    ));

    try {
      TrustedRadarDevice paired;
      if (chosen.isFastWifi) {
        paired = await QuickRadarLanService.requestPairingOverWifi(
          target: chosen,
          localDeviceId: c.radarService.localDeviceId,
          localDeviceName: _effectiveDeviceName,
          pin: pin,
        );
      } else {
        final nonce = QuickRadarLanService.generateDeviceId().substring(3, 19);
        final hashPrefix = QuickRadarLanService.hashPairingPin(pin, nonce).substring(0, 16);
        await BluetoothQuickShareChannel.sendClipboard(
          target: chosen,
          senderName: _effectiveDeviceName,
          pin: 'PAIR:$hashPrefix:$nonce',
          text: '__VELOGRAB_PAIR_REQ__:${c.radarService.localDeviceId}',
        );
        paired = TrustedRadarDevice(
          deviceId: chosen.deviceId,
          name: chosen.name,
          platform: chosen.platform,
          sharedSecret: QuickRadarLanService.generateSharedSecret(),
          btAddress: chosen.btAddress,
          pairedAt: DateTime.now(),
        );
      }

      if (dialogCtx != null && dialogCtx!.mounted) {
        Navigator.of(dialogCtx!).pop();
      }
      if (cancelled || !mounted) return;

      await c.saveTrustedRadarDevice(paired);
      if (!mounted) return;
      VeloToast.success(
        context,
        'Paired with ${paired.name}',
        subtitle: 'It will appear automatically on Radar whenever VeloGrab is open',
      );
    } catch (e) {
      if (dialogCtx != null && dialogCtx!.mounted) {
        Navigator.of(dialogCtx!).pop();
      }
      if (!cancelled && mounted) {
        setState(() => _errorBanner = e.toString());
        unawaited(showDualErrorDialog(context, e, contextHint: 'Device Pairing'));
      }
    }
  }

  Future<void> _sendToRadarDevice(RadarDevice device, {List<String>? overrideFiles}) async {
    if (_radarSending) return;
    final c = widget.controller;
    final trusted = c.findTrustedRadarDevice(device.deviceId);
    if (trusted == null) {
      setState(() => _errorBanner = 'Device is not paired â€” tap "Pair New Device" first.');
      return;
    }

    final hasClip = _clipboardController.text.trim().isNotEmpty;
    final files = overrideFiles ?? List<String>.from(c.stagedShareFiles);

    final sendClip = overrideFiles == null && (_radarSendClipboardMode || (files.isEmpty && hasClip));
    if (!sendClip && files.isEmpty) {
      setState(() => _errorBanner = 'Select at least one file (or switch to Clipboard) before tapping a device on the radar.');
      return;
    }

    if (!sendClip && !c.canShareFilesToday(files.length)) {
      await showProUpgradeDialog(
        context,
        controller: c,
        lockedFeatureName: 'Unlimited VeloShare (Free limit: 3 files/day)',
      );
      return;
    }

    final pin = QuickRadarLanService.generatePin();
    setState(() {
      _radarSending = true;
      _radarSendingDeviceId = device.id;
      _errorBanner = null;
    });

    try {
      if (sendClip) {
        final text = _clipboardController.text.trim();
        final item = device.isFastWifi
            ? await QuickRadarLanService.sendClipboardOverWifi(
                target: device,
                localDeviceId: c.radarService.localDeviceId,
                senderName: _effectiveDeviceName,
                sharedSecret: trusted.sharedSecret,
                pin: pin,
                text: text,
              )
            : await BluetoothQuickShareChannel.sendClipboard(
                target: device,
                senderName: _effectiveDeviceName,
                pin: pin,
                text: text,
              );
        await c.recordVeloShareItem(item);
        await c.recordDailySharesUsed(files.length);
        if (!mounted) return;
        VeloToast.success(
          context,
          'Clipboard Sent to ${device.name}',
          subtitle: device.speedBadge,
        );
      } else {
        final items = device.isFastWifi
            ? await QuickRadarLanService.sendFilesOverWifi(
                target: device,
                localDeviceId: c.radarService.localDeviceId,
                senderName: _effectiveDeviceName,
                sharedSecret: trusted.sharedSecret,
                pin: pin,
                filePaths: files,
                onProgress: (prog) {
                  if (mounted) setState(() => _clientProgress = prog);
                },
              )
            : await BluetoothQuickShareChannel.sendFiles(
                target: device,
                senderName: _effectiveDeviceName,
                pin: pin,
                filePaths: files,
              );
        for (final item in items) {
          await c.recordVeloShareItem(item);
        await c.recordDailySharesUsed(files.length);
        }
        c.setPendingResumableShare(null);
        if (!mounted) return;
        VeloToast.success(
          context,
          'Sent ${items.length} file${items.length == 1 ? '' : 's'} to ${device.name}',
          subtitle: '${device.speedBadge} â€¢ SHA-256 Verified',
        );
      }
    } catch (e) {
      if (!sendClip && files.isNotEmpty) {
        c.setPendingResumableShare(ResumableShareJob(
          kind: 'radar_send',
          label: '${files.length} file(s) â†’ ${device.name}',
          targetDevice: device,
          filePaths: files,
          errorReason: e.toString().replaceFirst('Exception: ', ''),
          timestamp: DateTime.now(),
        ));
      }
      if (mounted) {
        setState(() => _errorBanner = e.toString());
        unawaited(showDualErrorDialog(context, e, contextHint: 'Quick Radar Transfer'));
      }
    } finally {
      if (mounted) {
        setState(() {
          _radarSending = false;
          _radarSendingDeviceId = null;
          _clientProgress = null;
        });
      }
    }
  }

  Future<void> _resumePendingShareJob() async {
    final job = widget.controller.pendingResumableShare;
    if (job == null) return;
    setState(() => _errorBanner = null);

    if (job.kind == 'radar_send' && job.targetDevice != null && job.filePaths.isNotEmpty) {
      // Prefer the freshest online IP for the paired device if available
      final fresh = widget.controller.discoveredWifiRadarDevices
          .where((d) => d.deviceId == job.targetDevice!.deviceId)
          .firstOrNull;
      await _sendToRadarDevice(fresh ?? job.targetDevice!, overrideFiles: job.filePaths);
      return;
    }
    if (job.kind == 'qr_pull' && job.qrUrl != null) {
      await _handleScannedShareQr(job.qrUrl!);
      return;
    }
    if (job.kind == 'qr_push' && job.qrUrl != null && job.filePaths.isNotEmpty) {
      widget.controller.stageShareFiles(job.filePaths, navigateToTab: false);
      await _handleScannedShareQr(job.qrUrl!, preferPushFiles: true);
    }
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
    final c = widget.controller;
    if (filesOnly && !c.canShareFilesToday(c.stagedShareFiles.length)) {
      await showProUpgradeDialog(
        context,
        controller: c,
        lockedFeatureName: 'Unlimited VeloShare (Free limit: 3 files/day)',
      );
      return;
    }
    setState(() {
      _senderStarting = true;
      _errorBanner = null;
    });
    try {
      final started = await _sender.start(
        filePaths: filesOnly ? widget.controller.stagedShareFiles : const [],
        clipboardText: filesOnly ? null : _clipboardController.text,
      );
      if (filesOnly && c.stagedShareFiles.isNotEmpty) {
        await c.recordDailySharesUsed(c.stagedShareFiles.length);
      }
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
              content: Text('Clipboard text pushed directly to PC âœ“'),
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
        widget.controller.setPendingResumableShare(null);
        if (!mounted) return;
        setState(() => _clientProgress = null);
        VeloToast.success(
          context,
          'Sent ${sentItems.length} file${sentItems.length == 1 ? '' : 's'} at Wi-Fi speed',
          subtitle: 'SHA-256 Verified',
        );
      } catch (e) {
        widget.controller.setPendingResumableShare(ResumableShareJob(
          kind: 'qr_push',
          label: '${filesToSend.length} file(s) via QR Push',
          qrUrl: qrUrl,
          filePaths: filesToSend,
          errorReason: e.toString().replaceFirst('Exception: ', ''),
          timestamp: DateTime.now(),
        ));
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
      widget.controller.setPendingResumableShare(null);
      if (!mounted) return;
      setState(() => _clientProgress = null);
      final hasClip = received.any((r) => r.kind == 'clipboard');
      final fileCount = received.where((r) => r.kind == 'file').length;
      VeloToast.success(
        context,
        hasClip && fileCount == 0
            ? 'Clipboard Received & Auto-Copied'
            : 'Received $fileCount Verified File${fileCount == 1 ? '' : 's'}',
        subtitle: 'Saved to /VeloShare',
      );
    } catch (e) {
      widget.controller.setPendingResumableShare(ResumableShareJob(
        kind: 'qr_pull',
        label: 'QR File Pull',
        qrUrl: qrUrl,
        errorReason: e.toString().replaceFirst('Exception: ', ''),
        timestamp: DateTime.now(),
      ));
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
    _deviceNameController.dispose();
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
                          child: Text(
                            'LAN â€¢ 0 DATA',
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
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          AppStrings.t('share_subtitle'),
                          style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                        ),
                        if (!c.isProActive)
                          InkWell(
                            onTap: () => showProUpgradeDialog(
                              context,
                              controller: c,
                              lockedFeatureName: 'Unlimited VeloShare',
                            ),
                            borderRadius: BorderRadius.circular(99),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppTheme.amber.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(99),
                                border: Border.all(color: AppTheme.amber.withValues(alpha: 0.42)),
                              ),
                              child: Text(
                                'Free: ${c.freeSharesRemainingToday}/3 files left today',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.amber,
                                ),
                              ),
                            ),
                          ),
                      ],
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
                    label: Text(AppStrings.t('share_folder'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
            const SizedBox(height: 14),

            // Mode Switcher Pills (Send | Receive | History)
            Container(
              key: widget.tourAnchors?.shareModeTabsKey,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: AppTheme.surface.withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTheme.subtleBorder),
              ),
              child: Row(
                children: [
                  _ModeTabButton(
                    icon: Icons.upload_rounded,
                    label: AppStrings.t('tab_send'),
                    badge: staged.length,
                    selected: _tab == _ShareTab.send,
                    onTap: () => setState(() => _tab = _ShareTab.send),
                  ),
                  const SizedBox(width: 4),
                  _ModeTabButton(
                    icon: Icons.download_rounded,
                    label: AppStrings.t('tab_receive'),
                    badge: c.recentReceivedFiles.length,
                    selected: _tab == _ShareTab.receive,
                    onTap: () => setState(() => _tab = _ShareTab.receive),
                  ),
                  const SizedBox(width: 4),
                  _ModeTabButton(
                    icon: Icons.history_rounded,
                    label: AppStrings.t('tab_history'),
                    badge: history.length,
                    selected: _tab == _ShareTab.history,
                    onTap: () => setState(() => _tab = _ShareTab.history),
                  ),
                ],
              ),
            ),

            // Optional Transfer Method Selector (QR Share vs Quick Radar)
            if (_tab != _ShareTab.history) ...[
              const SizedBox(height: 10),
              GlassCard(
                key: widget.tourAnchors?.shareMethodCardKey,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                radius: 16,
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.tune_rounded, size: 16, color: AppTheme.cyan),
                        const SizedBox(width: 7),
                        Text(
                          AppStrings.t('transfer_method'),
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        ChoiceChip(
                          avatar: Icon(
                            Icons.qr_code_2_rounded,
                            size: 16,
                            color: _method == _TransferMethod.qrShare ? Colors.black : AppTheme.cyan,
                          ),
                          label: Text(
                            AppStrings.t('method_qr'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: _method == _TransferMethod.qrShare ? Colors.black : AppTheme.textPrimary,
                            ),
                          ),
                          selected: _method == _TransferMethod.qrShare,
                          selectedColor: AppTheme.cyan,
                          onSelected: (_) => _selectTransferMethod(_TransferMethod.qrShare),
                        ),
                        ChoiceChip(
                          avatar: Icon(
                            Icons.radar_rounded,
                            size: 16,
                            color: _method == _TransferMethod.quickRadar ? Colors.black : AppTheme.emerald,
                          ),
                          label: Text(
                            AppStrings.t('method_radar'),
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: _method == _TransferMethod.quickRadar ? Colors.black : AppTheme.textPrimary,
                            ),
                          ),
                          selected: _method == _TransferMethod.quickRadar,
                          selectedColor: AppTheme.emerald,
                          onSelected: (_) => _selectTransferMethod(_TransferMethod.quickRadar),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],

            // Interrupted / Corrupted Resumable Transfer Card (1-Tap Resume!)
            if (c.pendingResumableShare != null) ...[
              const SizedBox(height: 12),
              GlassCard(
                padding: const EdgeInsets.all(14),
                radius: 18,
                borderColor: AppTheme.amber.withValues(alpha: 0.55),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: AppTheme.amber.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.replay_circle_filled_rounded, size: 22, color: AppTheme.amber),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${AppStrings.t('interrupted_transfer')}: ${c.pendingResumableShare!.label}',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppTheme.amber),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            c.pendingResumableShare!.errorReason,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.8, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.amber,
                        foregroundColor: Colors.black,
                      ),
                      onPressed: _resumePendingShareJob,
                      icon: const Icon(Icons.play_arrow_rounded, size: 17),
                      label: Text(AppStrings.t('resume_transfer'), style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                    IconButton(
                      tooltip: 'Dismiss',
                      onPressed: () => c.setPendingResumableShare(null),
                      icon: Icon(Icons.close_rounded, size: 17, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            ],

            // Dual-Mode User-Friendly + Technical Error Banner
            if (_errorBanner != null) ...[
              const SizedBox(height: 12),
              DualErrorCard(
                error: _errorBanner!,
                contextHint: _method == _TransferMethod.quickRadar ? 'Quick Radar' : 'VeloShare',
                onDismiss: () => setState(() => _errorBanner = null),
              ),
            ],

            // Active Client / Global Radar Progress Banner
            if ((_clientProgress ?? c.globalRadarProgress) != null &&
                (_clientProgress ?? c.globalRadarProgress)!.active) ...[
              const SizedBox(height: 12),
              _TransferProgressCard(
                progress: (_clientProgress ?? c.globalRadarProgress)!,
                accent: AppTheme.cyan,
              ),
            ],

            // Instant Received Files Preview Card (Mobile & Desktop)
            if (c.recentReceivedFiles.isNotEmpty) ...[
              const SizedBox(height: 12),
              _buildReceivedFilesPreviewCard(context, c, isDesktop),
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
                        Icon(Icons.content_paste_go_rounded, size: 17, color: AppTheme.emerald),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Received Clipboard (Auto-Copied âœ“)',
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

            if (_tab == _ShareTab.send)
              (_method == _TransferMethod.quickRadar
                  ? _buildQuickRadarSendTab(context, c, isDesktop, staged)
                  : _buildSendTab(context, c, isDesktop, staged)),
            if (_tab == _ShareTab.receive)
              (_method == _TransferMethod.quickRadar
                  ? _buildQuickRadarReceiveTab(context, isDesktop)
                  : _buildReceiveTab(context, isDesktop)),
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
                  Icon(Icons.drive_folder_upload_rounded, size: 20, color: AppTheme.cyan),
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
                      child: Text('Clear All', style: TextStyle(color: AppTheme.rose)),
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
                      Icon(Icons.cloud_upload_outlined, size: 32, color: AppTheme.cyan),
                      const SizedBox(height: 8),
                      Text(
                        isDesktop
                            ? 'Drag & Drop Files Anywhere on This Window â€” or Click to Browse'
                            : 'Tap to Pick Any Files (Photos, Videos, PDFs, APKs)',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isDesktop
                            ? 'Tip: Right-click any file in Windows Explorer â†’ "Send with VeloGrab Share"'
                            : 'Supports selecting multiple files at once â€¢ 512 KB high-speed Wi-Fi streaming',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),

              if (staged.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '${staged.length} file${staged.length == 1 ? '' : 's'} ready â€¢ ${formatFileSize(totalBytes)} total',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.cyan),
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
                          Icon(Icons.insert_drive_file_outlined, size: 17, color: AppTheme.cyan),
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
                            style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                            padding: EdgeInsets.zero,
                            onPressed: () => c.removeStagedShareFile(fp),
                            icon: Icon(Icons.close_rounded, size: 16, color: AppTheme.textSecondary),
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
                    Icon(Icons.wifi_tethering_rounded, size: 20, color: AppTheme.cyan),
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
                  'LAN $_senderSelectedIp:$_senderPort  â€¢  Session Key Protected',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.cyan, fontWeight: FontWeight.w700),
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
                      return Text(
                        'Scan this QR with VeloGrab Mobile (Share â†’ Receive â†’ Scan QR) or any phone camera.',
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
                  Icon(Icons.download_for_offline_rounded, size: 21, color: AppTheme.emerald),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isDesktop ? 'Receive Files & Clipboard from Phone' : 'Receive from Another Device',
                          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'Token-protected local Wi-Fi receiver â€¢ SHA-256 verified',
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
                  'Receiver LAN $_receiverSelectedIp:$_receiverPort  â€¢  Auto-expires in 10m',
                  style: TextStyle(fontSize: 11.5, color: AppTheme.emerald, fontWeight: FontWeight.w700),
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
                      return Text(
                        'On Android: pick files or text in Share â†’ Send â†’ tap "Scan PC Receive QR". Or scan with any phone camera!',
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

  Widget _buildReceivedFilesPreviewCard(
    BuildContext context,
    AppController c,
    bool isDesktop,
  ) {
    final items = c.recentReceivedFiles;
    return GlassCard(
      padding: const EdgeInsets.all(14),
      radius: 20,
      borderColor: AppTheme.cyan.withValues(alpha: 0.45),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.mark_email_read_rounded, size: 18, color: AppTheme.cyan),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Received Files (${items.length})',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.cyan,
                  ),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: AppTheme.textSecondary,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: c.clearReceivedFilePreviews,
                icon: const Icon(Icons.close_rounded, size: 15),
                label: const Text('Clear'),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ...items.take(5).map((item) {
            final fp = item.filePath ?? '';
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.tileBg.withValues(alpha: 0.85),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Row(
                children: [
                  GestureDetector(
                    onTap: () => showVeloShareFilePreviewDialog(
                      context,
                      item: item,
                      controller: c,
                    ),
                    child: VeloShareFileThumb(filePath: fp, size: 52),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: InkWell(
                      onTap: () => showVeloShareFilePreviewDialog(
                        context,
                        item: item,
                        controller: c,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 3),
                          Wrap(
                            spacing: 8,
                            runSpacing: 2,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                formatFileSize(item.sizeBytes),
                                style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                              ),
                              if (item.isVerified)
                                Row(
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
                              if (isPreviewableImagePath(fp))
                                Text(
                                  'Tap to preview',
                                  style: TextStyle(fontSize: 11, color: AppTheme.cyan),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Preview',
                    onPressed: () => showVeloShareFilePreviewDialog(
                      context,
                      item: item,
                      controller: c,
                    ),
                    icon: Icon(Icons.visibility_rounded, size: 19, color: AppTheme.cyan),
                  ),
                  if (fp.isNotEmpty)
                    IconButton(
                      tooltip: 'Open',
                      onPressed: () => c.openFile(fp),
                      icon: Icon(Icons.open_in_new_rounded, size: 19, color: AppTheme.emerald),
                    ),
                  if (isDesktop && fp.isNotEmpty)
                    IconButton(
                      tooltip: 'Show in folder',
                      onPressed: () => c.openFile(fp, revealInFolder: true),
                      icon: Icon(Icons.folder_open_rounded, size: 19, color: AppTheme.textSecondary),
                    ),
                  IconButton(
                    tooltip: 'Dismiss',
                    onPressed: () => c.dismissReceivedFilePreview(item.id),
                    icon: Icon(Icons.close_rounded, size: 17, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            );
          }),
          if (items.length > 5)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => _tab = _ShareTab.history),
                child: Text('View all ${items.length} received files in History â†’'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQuickRadarSendTab(
    BuildContext context,
    AppController c,
    bool isDesktop,
    List<String> staged,
  ) {
    final devices = _pairedRadarDevices;
    final unpairedNearby = _nearbyUnpairedWifiDevices;
    final trustedList = c.trustedRadarDevices;
    int totalBytes = 0;
    for (final fp in staged) {
      try {
        totalBytes += File(fp).lengthSync();
      } catch (_) {}
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Step 1: Choose what to send (Files or Clipboard)
        GlassCard(
          padding: const EdgeInsets.all(16),
          radius: 22,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.inventory_2_rounded, size: 18, color: AppTheme.cyan),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '1. Select Files or Clipboard to Send',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
                    ),
                  ),
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('Files', style: TextStyle(fontSize: 12))),
                      ButtonSegment(value: true, label: Text('Clipboard', style: TextStyle(fontSize: 12))),
                    ],
                    selected: {_radarSendClipboardMode},
                    onSelectionChanged: (sel) => setState(() => _radarSendClipboardMode = sel.first),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (!_radarSendClipboardMode) ...[
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: _pickFiles,
                      icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                      label: Text(staged.isEmpty ? 'Select Files' : 'Add More Files'),
                    ),
                    if (staged.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: c.clearStagedShareFiles,
                        icon: const Icon(Icons.clear_all_rounded, size: 17),
                        label: const Text('Clear'),
                      ),
                    if (isDesktop)
                      Text(
                        'Drag & drop or right-click any file in Explorer',
                        style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                      ),
                  ],
                ),
                if (staged.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '${staged.length} file${staged.length == 1 ? '' : 's'} ready (${formatFileSize(totalBytes)})',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.emerald),
                  ),
                  const SizedBox(height: 6),
                  ...staged.take(5).map((fp) {
                    final name = p.basename(fp);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Icon(fileTypeIconForPath(fp), size: 15, color: AppTheme.cyan),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.2),
                            ),
                          ),
                          IconButton(
                            constraints: const BoxConstraints(),
                            padding: const EdgeInsets.all(2),
                            onPressed: () => c.removeStagedShareFile(fp),
                            icon: Icon(Icons.close_rounded, size: 15, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    );
                  }),
                  if (staged.length > 5)
                    Text(
                      '+ ${staged.length - 5} more file(s)',
                      style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                    ),
                ],
              ] else ...[
                TextField(
                  controller: _clipboardController,
                  maxLines: 3,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Paste or type text to beam to a nearby radar device...',
                    filled: true,
                    fillColor: AppTheme.inputFill.withValues(alpha: 0.9),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _pasteFromClipboard,
                  icon: const Icon(Icons.content_paste_rounded, size: 16),
                  label: const Text('Paste Current Clipboard'),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Step 2: Animated Nearby Radar
        GlassCard(
          padding: const EdgeInsets.all(18),
          radius: 24,
          borderColor: AppTheme.emerald.withValues(alpha: 0.42),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.radar_rounded, size: 20, color: AppTheme.emerald),
                      SizedBox(width: 8),
                      Text(
                        '2. Tap a Nearby Device on Radar',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: AppTheme.emerald.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(99),
                          border: Border.all(color: AppTheme.emerald.withValues(alpha: 0.4)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle, size: 8, color: AppTheme.emerald),
                            const SizedBox(width: 5),
                            Text(
                              'Auto-Live',
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: AppTheme.emerald),
                            ),
                          ],
                        ),
                      ),
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.cyan,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        ),
                        onPressed: _openPairNewDeviceFlow,
                        icon: const Icon(Icons.add_link_rounded, size: 16),
                        label: Text(
                          AppStrings.t('pair_new_device'),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                AppStrings.t('radar_auto_hint'),
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.4),
              ),
              if (unpairedNearby.isNotEmpty) ...[
                const SizedBox(height: 10),
                InkWell(
                  onTap: _openPairNewDeviceFlow,
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                    decoration: BoxDecoration(
                      color: AppTheme.cyan.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppTheme.cyan.withValues(alpha: 0.45)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.devices_other_rounded, size: 18, color: AppTheme.cyan),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            '${unpairedNearby.length} new VeloGrab device${unpairedNearby.length == 1 ? '' : 's'} nearby (${unpairedNearby.map((d) => d.name).take(2).join(', ')}) â€” Tap to pair with PIN',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.cyan),
                          ),
                        ),
                        Icon(Icons.arrow_forward_ios_rounded, size: 13, color: AppTheme.cyan),
                      ],
                    ),
                  ),
                ),
              ],
              if (Platform.isWindows && !_firewallAllowed) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: AppTheme.amber.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.amber.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.shield_outlined, size: 18, color: AppTheme.amber),
                      const SizedBox(width: 9),
                      const Expanded(
                        child: Text(
                          'Allow Windows Firewall once so nearby devices appear instantly on Fast Wi-Fi Radar.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.amber,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        ),
                        onPressed: _configuringFirewall ? null : _allowFirewall,
                        child: Text(_configuringFirewall ? 'Allowing...' : 'Allow'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),

              // Pulsing Radar Canvas (always auto-updating while Quick Radar Send is open!)
              AnimatedQuickRadar(
                devices: devices,
                scanning: c.radarService.isScanning,
                busySending: _radarSending,
                sendingDeviceId: _radarSendingDeviceId,
                onDeviceTap: _sendToRadarDevice,
              ),

              const SizedBox(height: 14),

              // Device List Below Radar for Easy 1-Tap Access
              if (devices.isEmpty)
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.tileBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.subtleBorder),
                  ),
                  child: Column(
                    children: [
                      Text(
                        trustedList.isEmpty
                            ? AppStrings.t('no_paired_devices')
                            : AppStrings.t('waiting_paired_devices'),
                        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        trustedList.isEmpty
                            ? 'Tap "Pair New Device" above and enter the 6-digit PIN on your other phone/PC once. After pairing, it appears here automatically whenever VeloGrab is open.'
                            : 'As soon as VeloGrab is opened on your paired device, it appears here automatically â€” and disappears when closed.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 11.8, color: AppTheme.textSecondary, height: 1.4),
                      ),
                    ],
                  ),
                )
              else
                Column(
                  children: devices.map((dev) {
                    final accent = dev.isFastWifi ? AppTheme.emerald : AppTheme.primary;
                    final sendingHere = _radarSending && _radarSendingDeviceId == dev.id;
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppTheme.tileBg.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: accent.withValues(alpha: 0.38)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              dev.platform == 'windows'
                                  ? Icons.laptop_windows_rounded
                                  : Icons.phone_android_rounded,
                              color: accent,
                              size: 21,
                            ),
                          ),
                          const SizedBox(width: 11),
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
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    Icon(
                                      dev.isFastWifi ? Icons.bolt_rounded : Icons.bluetooth_rounded,
                                      size: 13,
                                      color: accent,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      dev.isFastWifi
                                          ? 'Fast Wi-Fi / Hotspot (${dev.ip})'
                                          : 'Bluetooth Offline (${dev.btAddress})',
                                      style: TextStyle(fontSize: 11.5, color: accent, fontWeight: FontWeight.w700),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: accent,
                              foregroundColor: dev.isFastWifi ? Colors.black : Colors.white,
                            ),
                            onPressed: _radarSending ? null : () => _sendToRadarDevice(dev),
                            icon: sendingHere
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                                  )
                                : const Icon(Icons.send_rounded, size: 15),
                            label: Text(sendingHere ? 'Sending...' : 'Send'),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              if (trustedList.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Divider(height: 1),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Icon(Icons.verified_user_rounded, size: 15, color: AppTheme.emerald),
                    const SizedBox(width: 6),
                    Text(
                      'Paired VeloGrab Devices (${trustedList.length})',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: trustedList.map((td) {
                    final isOnline = c.discoveredWifiRadarDevices.any((w) => w.deviceId == td.deviceId);
                    return Chip(
                      backgroundColor: AppTheme.tileBg,
                      side: BorderSide(
                        color: isOnline
                            ? AppTheme.emerald.withValues(alpha: 0.5)
                            : AppTheme.subtleBorder,
                      ),
                      avatar: Icon(
                        td.platform == 'windows'
                            ? Icons.laptop_windows_rounded
                            : Icons.phone_android_rounded,
                        size: 16,
                        color: isOnline ? AppTheme.emerald : AppTheme.textSecondary,
                      ),
                      label: Text(
                        '${td.name}${isOnline ? ' â€¢ Online' : ''}',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                      deleteIcon: const Icon(Icons.link_off_rounded, size: 15),
                      deleteButtonTooltipMessage: 'Unpair device',
                      onDeleted: () => c.removeTrustedRadarDevice(td.deviceId),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildQuickRadarReceiveTab(BuildContext context, bool isDesktop) {
    final c = widget.controller;
    final visible = c.radarVisible;
    return GlassCard(
      padding: const EdgeInsets.all(20),
      radius: 24,
      borderColor: visible
          ? AppTheme.emerald.withValues(alpha: 0.55)
          : AppTheme.subtleBorder,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: visible
                        ? [AppTheme.emerald, AppTheme.cyan]
                        : [AppTheme.surfaceLight, AppTheme.surfaceLight],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: visible
                        ? AppTheme.emerald.withValues(alpha: 0.6)
                        : AppTheme.subtleBorder,
                  ),
                ),
                child: Icon(
                  Icons.radar_rounded,
                  color: visible ? Colors.black : AppTheme.textSecondary,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppStrings.t('quick_radar_receive'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900),
                    ),
                    Text(
                      visible ? AppStrings.t('radar_auto_active') : AppStrings.t('radar_standby'),
                      style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              Switch(
                value: visible,
                activeThumbColor: AppTheme.emerald,
                onChanged: _radarTogglingVisible ? null : _toggleRadarVisible,
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Device Display Name
          TextField(
            controller: _deviceNameController,
            onSubmitted: (v) => c.setRadarDeviceName(v),
            decoration: InputDecoration(
              labelText: 'Your Radar Device Name',
              prefixIcon: Icon(
                isDesktop ? Icons.laptop_windows_rounded : Icons.phone_android_rounded,
                size: 19,
              ),
              filled: true,
              fillColor: AppTheme.inputFill,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: AppTheme.subtleBorder),
              ),
            ),
          ),

          const SizedBox(height: 12),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              AppStrings.t('allow_new_pairing'),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              AppStrings.t('allow_new_pairing_desc'),
              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
            ),
            value: c.radarAllowNewPairing,
            activeThumbColor: AppTheme.cyan,
            onChanged: (val) => c.setRadarAllowNewPairing(val),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              AppStrings.t('auto_accept_trusted'),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              AppStrings.t('auto_accept_trusted_desc'),
              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
            ),
            value: c.radarAutoAcceptTrusted,
            activeThumbColor: AppTheme.emerald,
            onChanged: (val) => c.setRadarAutoAcceptTrusted(val),
          ),

          const SizedBox(height: 10),

          // Channel Status Pills
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _statusPill(
                icon: Icons.bolt_rounded,
                label: c.radarWifiListening
                    ? 'Fast Wi-Fi / Hotspot: Active${c.radarLocalIp.isNotEmpty ? ' (${c.radarLocalIp})' : ''}'
                    : 'Fast Wi-Fi / Hotspot Radar: Standby',
                color: c.radarWifiListening ? AppTheme.emerald : AppTheme.textSecondary,
              ),
              _statusPill(
                icon: Icons.bluetooth_rounded,
                label: c.radarBtListening
                    ? 'Bluetooth Offline Link: Listening'
                    : (c.btSupported
                        ? (c.btEnabled ? 'Bluetooth Offline Link: Standby' : 'Bluetooth Turned Off')
                        : 'Bluetooth Unavailable'),
                color: c.radarBtListening ? AppTheme.cyan : AppTheme.textSecondary,
              ),
            ],
          ),

          if (Platform.isWindows && !_firewallAllowed) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: AppTheme.amber.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.amber.withValues(alpha: 0.45)),
              ),
              child: Row(
                children: [
                  Icon(Icons.shield_outlined, size: 18, color: AppTheme.amber),
                  const SizedBox(width: 9),
                  const Expanded(
                    child: Text(
                      'Click Allow once so your phone can discover this PC on Fast Wi-Fi / Hotspot Radar.',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.amber,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: _configuringFirewall ? null : _allowFirewall,
                    child: Text(_configuringFirewall ? 'Allowing...' : 'Allow'),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: AppTheme.inputFill.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Security & File Preview',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AppTheme.emerald),
                ),
                const SizedBox(height: 4),
                Text(
                  'â€¢ Every incoming transfer requires your 1-tap Accept confirmation with a matching 4-digit PIN.\n'
                  'â€¢ Received files are saved into your /VeloShare folder, verified with SHA-256, and displayed immediately above with live previews.\n'
                  'â€¢ For maximum offline speed without router Wi-Fi, turn on Phone Hotspot (Mobile Data can stay OFF) or use paired Bluetooth.',
                  style: TextStyle(fontSize: 12, color: AppTheme.textSecondary, height: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusPill({required IconData icon, required String label, required Color color}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: color),
          ),
        ],
      ),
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
        child: Column(
          children: [
            Icon(Icons.swap_horiz_rounded, size: 36, color: AppTheme.cyan),
            SizedBox(height: 12),
            Text('No VeloShare transfers yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            SizedBox(height: 5),
            Text(
              'Files and clipboard snippets shared via VeloShare appear here â€” completely separate from your Download Center.',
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
            icon: Icon(Icons.delete_sweep_rounded, size: 17, color: AppTheme.textSecondary),
            label: Text('Clear Share History', style: TextStyle(color: AppTheme.textSecondary)),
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
                  if (!isClip && item.filePath != null)
                    GestureDetector(
                      onTap: () => showVeloShareFilePreviewDialog(
                        context,
                        item: item,
                        controller: c,
                      ),
                      child: VeloShareFileThumb(filePath: item.filePath, size: 46),
                    )
                  else
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: (isRx ? AppTheme.emerald : AppTheme.cyan).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.content_paste_rounded,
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
                              '${isRx ? 'Received' : 'Sent'} â€¢ ${isClip ? 'Clipboard' : formatFileSize(item.sizeBytes)}',
                              style: TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                            ),
                            if (item.isVerified)
                              Row(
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
                  else if (item.filePath != null) ...[
                    IconButton(
                      tooltip: 'Preview file',
                      onPressed: () => showVeloShareFilePreviewDialog(
                        context,
                        item: item,
                        controller: c,
                      ),
                      icon: Icon(Icons.visibility_rounded, size: 18, color: AppTheme.cyan),
                    ),
                    IconButton(
                      tooltip: 'Open file',
                      onPressed: () => c.openFile(item.filePath!),
                      icon: Icon(Icons.open_in_new_rounded, size: 18, color: AppTheme.emerald),
                    ),
                    if (isDesktop)
                      IconButton(
                        tooltip: 'Show in folder',
                        onPressed: () => c.openFile(item.filePath!, revealInFolder: true),
                        icon: Icon(Icons.folder_open_rounded, size: 18, color: AppTheme.textSecondary),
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
                      : (progress.label.isNotEmpty ? progress.label : 'Transfer complete âœ“'),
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
              '${pct.round()}%  â€¢  ${formatFileSize(progress.bytesTransferred)} / ${formatFileSize(progress.totalBytes)}'
              '${progress.etaText.isNotEmpty ? '  â€¢  ${progress.etaText} left' : ''}',
              style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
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
          Icon(Icons.security_rounded, size: 17, color: AppTheme.amber),
          const SizedBox(width: 8),
          Expanded(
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
