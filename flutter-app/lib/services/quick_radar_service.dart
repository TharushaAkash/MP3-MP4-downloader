import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'lan_beam_server.dart';
import 'sha256_hasher.dart';
import 'velo_share_server.dart';

enum RadarTransport { wifiFast, bluetooth }

/// Persisted trusted VeloGrab device that has completed one-time PIN pairing.
class TrustedRadarDevice {
  final String deviceId;
  final String name;
  final String platform; // 'windows' | 'android' | 'other'
  final String sharedSecret;
  final String? btAddress;
  final String? lastIp;
  final DateTime pairedAt;

  const TrustedRadarDevice({
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.sharedSecret,
    this.btAddress,
    this.lastIp,
    required this.pairedAt,
  });

  TrustedRadarDevice copyWith({
    String? name,
    String? platform,
    String? sharedSecret,
    String? btAddress,
    String? lastIp,
    DateTime? pairedAt,
  }) =>
      TrustedRadarDevice(
        deviceId: deviceId,
        name: name ?? this.name,
        platform: platform ?? this.platform,
        sharedSecret: sharedSecret ?? this.sharedSecret,
        btAddress: btAddress ?? this.btAddress,
        lastIp: lastIp ?? this.lastIp,
        pairedAt: pairedAt ?? this.pairedAt,
      );

  Map<String, dynamic> toJson() => {
        'deviceId': deviceId,
        'name': name,
        'platform': platform,
        'sharedSecret': sharedSecret,
        'btAddress': btAddress,
        'lastIp': lastIp,
        'pairedAt': pairedAt.toIso8601String(),
      };

  factory TrustedRadarDevice.fromJson(Map<String, dynamic> json) => TrustedRadarDevice(
        deviceId: json['deviceId']?.toString() ?? '',
        name: json['name']?.toString() ?? 'VeloGrab Device',
        platform: json['platform']?.toString() ?? 'other',
        sharedSecret: json['sharedSecret']?.toString() ?? '',
        btAddress: json['btAddress']?.toString(),
        lastIp: json['lastIp']?.toString(),
        pairedAt: DateTime.tryParse(json['pairedAt']?.toString() ?? '') ?? DateTime.now(),
      );
}

class RadarDevice {
  final String id;
  final String deviceId;
  final String name;
  final String platform; // 'windows' | 'android' | 'other'
  final RadarTransport transport;
  final String? ip;
  final int? port;
  final String? btAddress;
  final bool btPaired;
  final bool allowPairing;
  final DateTime lastSeen;

  const RadarDevice({
    required this.id,
    required this.deviceId,
    required this.name,
    required this.platform,
    required this.transport,
    this.ip,
    this.port,
    this.btAddress,
    this.btPaired = false,
    this.allowPairing = true,
    required this.lastSeen,
  });

  bool get isFastWifi => transport == RadarTransport.wifiFast;
  bool get isBluetooth => transport == RadarTransport.bluetooth;

  String get speedBadge => isFastWifi ? 'Fast Wi-Fi' : 'Bluetooth Offline';
}

class QuickRadarPairRequest {
  final String requestId;
  final String requesterId;
  final String requesterName;
  final String requesterPlatform;
  final RadarTransport transport;
  final String nonce;
  final String pinHash;
  final String? requesterBtAddress;

  const QuickRadarPairRequest({
    required this.requestId,
    required this.requesterId,
    required this.requesterName,
    required this.requesterPlatform,
    required this.transport,
    required this.nonce,
    required this.pinHash,
    this.requesterBtAddress,
  });
}

class QuickRadarPairDecision {
  final bool accepted;
  final String? reason;
  final TrustedRadarDevice? pairedDevice;
  final String? sharedSecret;

  const QuickRadarPairDecision({
    required this.accepted,
    this.reason,
    this.pairedDevice,
    this.sharedSecret,
  });
}

class QuickRadarIncomingOffer {
  final String requestId;
  final String senderId;
  final String senderName;
  final String senderPlatform;
  final RadarTransport transport;
  final String kind; // 'files' | 'clipboard'
  final String pin;
  final List<String> fileNames;
  final int totalBytes;
  final String? clipboardPreview;
  final bool isTrusted;

  const QuickRadarIncomingOffer({
    required this.requestId,
    this.senderId = '',
    required this.senderName,
    required this.senderPlatform,
    required this.transport,
    required this.kind,
    required this.pin,
    required this.fileNames,
    required this.totalBytes,
    this.clipboardPreview,
    this.isTrusted = false,
  });
}

class _ApprovedRadarSession {
  final String sessionKey;
  final DateTime expiresAt;
  final String senderName;

  _ApprovedRadarSession({
    required this.sessionKey,
    required this.expiresAt,
    required this.senderName,
  });
}

/// High-speed LAN / Hotspot Quick Radar Discovery (UDP 47396) + Trusted PIN Pairing +
/// Consent-Gated 512 KB Zero-Buffer Direct Transfer Server/Client (TCP 47397).
class QuickRadarLanService {
  static const int discoveryPort = 47396;
  static const int preferredTransferPort = 47397;
  static const int _chunkSize = 512 * 1024;
  static const int _maxOfferBytes = 32 * 1024;
  static const int _maxClipboardBytes = 256 * 1024;

  String _localDeviceId;
  RawDatagramSocket? _udpSocket;
  HttpServer? _tcpServer;
  Timer? _beaconTimer;
  Timer? _probeTimer;
  Timer? _pruneTimer;

  bool _visibleReceiverActive = false;
  bool _allowNewPairing = true;
  bool _scanningActive = false;
  bool _tcpSweepInProgress = false;
  List<String> _knownPeerIps = const [];
  String _deviceName = _defaultDeviceName();
  String _outputDir = '';
  int _boundTcpPort = 0;

  final Map<String, RadarDevice> _discovered = {};
  final Map<String, _ApprovedRadarSession> _approvedSessions = {};
  final Map<String, Completer<bool>> _pendingOffers = {};

  final _devicesController = StreamController<List<RadarDevice>>.broadcast();
  final _progressController = StreamController<VeloShareProgress>.broadcast();

  QuickRadarLanService({String? localDeviceId})
      : _localDeviceId = (localDeviceId != null && localDeviceId.trim().isNotEmpty)
            ? localDeviceId.trim()
            : 'vg_${_randomHex(12)}';

  String get localDeviceId => _localDeviceId;
  void setLocalDeviceId(String id) {
    if (id.trim().isNotEmpty) _localDeviceId = id.trim();
  }

  Stream<List<RadarDevice>> get devicesStream => _devicesController.stream;
  Stream<VeloShareProgress> get progressStream => _progressController.stream;
  List<RadarDevice> get currentDevices => _discovered.values.toList(growable: false);
  bool get isVisibleReceiverActive => _visibleReceiverActive;
  bool get allowNewPairing => _allowNewPairing;
  bool get isScanning => _scanningActive;
  int get boundTcpPort => _boundTcpPort;

  Future<bool> Function(QuickRadarIncomingOffer offer)? _onIncomingOffer;
  Future<QuickRadarPairDecision> Function(QuickRadarPairRequest req)? _onPairRequest;
  TrustedRadarDevice? Function(String deviceId)? _trustedLookup;
  bool Function()? _autoAcceptTrustedProvider;
  Future<void> Function(VeloShareTransferItem item)? _onItemReceived;

  static String _defaultDeviceName() {
    try {
      final host = Platform.localHostname.trim();
      if (host.isNotEmpty && host.toLowerCase() != 'localhost') {
        return host;
      }
    } catch (_) {}
    return Platform.isWindows ? 'Windows PC' : 'Android Device';
  }

  static String get currentPlatformTag =>
      Platform.isWindows ? 'windows' : (Platform.isAndroid ? 'android' : 'other');

  static String generateDeviceId() => 'vg_${_randomHex(12)}';

  static String generateSharedSecret() => _randomHex(32);

  /// Generates a 6-digit numeric Pairing PIN (100000..999999).
  static String generatePairingPin() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  /// Generates a 4-digit transfer verification PIN (1000..9999).
  static String generatePin() {
    final rng = Random.secure();
    return (1000 + rng.nextInt(9000)).toString();
  }

  static String hashPairingPin(String pin, String nonce) {
    final cleanPin = pin.replaceAll(RegExp(r'\s+'), '');
    return Sha256Hasher.hashBytes(utf8.encode('velograb_pair_v1:$cleanPin:$nonce'));
  }

  static bool verifyPairingPin(String enteredPin, String nonce, String expectedHash) {
    final actual = hashPairingPin(enteredPin, nonce);
    return _constantTimeEquals(actual, expectedHash.trim().toLowerCase());
  }

  static String computeAuthProof(String sharedSecret, String pin) {
    return Sha256Hasher.hashBytes(utf8.encode('velograb_auth_v1:$sharedSecret:$pin'));
  }

  static String _randomHex(int bytes) {
    final rng = Random.secure();
    return List<int>.generate(bytes, (_) => rng.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length || a.isEmpty) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static String _formatSpeedText(double bytesPerSec) {
    if (bytesPerSec >= 1024 * 1024) {
      return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bytesPerSec >= 1024) {
      return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
    }
    if (bytesPerSec <= 0) return '';
    return '${bytesPerSec.toStringAsFixed(0)} B/s';
  }

  static String _safeName(String raw) {
    var clean = p.basename(raw.trim());
    clean = clean.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
    if (clean.isEmpty || clean == '.' || clean == '..') {
      return 'VeloShare_${DateTime.now().millisecondsSinceEpoch}.bin';
    }
    return clean;
  }

  static File _resolveUniqueFile(String outputDir, String safeFileName) {
    var candidate = File(p.join(outputDir, safeFileName));
    if (!candidate.existsSync()) return candidate;
    final stem = p.basenameWithoutExtension(safeFileName);
    final ext = p.extension(safeFileName);
    for (int i = 1; i <= 999; i++) {
      candidate = File(p.join(outputDir, '$stem ($i)$ext'));
      if (!candidate.existsSync()) return candidate;
    }
    return File(p.join(outputDir, '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext'));
  }

  Future<void> _ensureUdpSocket() async {
    if (_udpSocket != null) return;
    RawDatagramSocket sock;
    try {
      sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        discoveryPort,
        reuseAddress: true,
      );
    } catch (_) {
      sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        0,
        reuseAddress: true,
      );
    }
    sock.broadcastEnabled = true;
    _udpSocket = sock;
    sock.listen(_handleUdpEvent, onError: (_) {});
  }

  void _handleUdpEvent(RawSocketEvent event) {
    if (event != RawSocketEvent.read) return;
    final sock = _udpSocket;
    if (sock == null) return;
    Datagram? dg;
    while ((dg = sock.receive()) != null) {
      try {
        final raw = utf8.decode(dg!.data);
        final decoded = jsonDecode(raw);
        if (decoded is! Map<String, dynamic>) continue;
        if (decoded['app'] != 'VeloGrabQuickRadar') continue;
        final senderId = decoded['id']?.toString() ?? '';
        if (senderId.isEmpty || senderId == _localDeviceId) continue;

        final type = decoded['type']?.toString() ?? '';
        if (type == 'bye') {
          if (_discovered.remove(senderId) != null) {
            _emitDevices();
          }
          continue;
        }
        if (type == 'probe' && _visibleReceiverActive && _boundTcpPort > 0) {
          _sendBeaconTo(dg.address, dg.port);
        } else if (type == 'beacon' && _scanningActive) {
          final tcpPort = (decoded['port'] as num?)?.toInt() ?? 0;
          if (tcpPort <= 0 || tcpPort > 65535) continue;
          final ip = dg.address.address;
          final name = (decoded['name']?.toString() ?? '').trim();
          final plat = (decoded['platform']?.toString() ?? 'other').trim();
          final allowPair = decoded['allowPairing'] != false;
          final dev = RadarDevice(
            id: 'wifi_$senderId',
            deviceId: senderId,
            name: name.isNotEmpty ? name : ip,
            platform: plat,
            transport: RadarTransport.wifiFast,
            ip: ip,
            port: tcpPort,
            allowPairing: allowPair,
            lastSeen: DateTime.now(),
          );
          _discovered[dev.deviceId] = dev;
          _emitDevices();
        }
      } catch (_) {}
    }
  }

  Future<List<InternetAddress>> _broadcastTargets() async {
    final targets = <String, InternetAddress>{
      '255.255.255.255': InternetAddress('255.255.255.255'),
    };
    try {
      final gw = await LanBeamServer.detectWindowsDefaultGatewayIp();
      if (gw != null && gw.isNotEmpty) {
        targets[gw] = InternetAddress(gw);
      }
      final candidates = await LanBeamServer.detectAllLocalLanIps();
      for (final c in candidates) {
        final parts = c.ip.split('.');
        if (parts.length == 4) {
          final subnetBroadcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
          targets[subnetBroadcast] = InternetAddress(subnetBroadcast);
        }
      }
      for (final known in _knownPeerIps) {
        final clean = known.trim();
        if (clean.isNotEmpty && InternetAddress.tryParse(clean) != null) {
          targets[clean] = InternetAddress(clean);
        }
      }
    } catch (_) {}
    return targets.values.toList(growable: false);
  }

  /// Collects priority LAN neighbor IPs (Default Gateway on Phone Hotspot, saved paired IPs,
  /// and dynamic ARP neighbors on Windows/Linux) for instant unicast TCP/UDP discovery.
  Future<Set<String>> _collectPriorityNeighborIps(Set<String> ownIps) async {
    final ips = <String>{};
    for (final k in _knownPeerIps) {
      final clean = k.trim();
      if (clean.isNotEmpty && !ownIps.contains(clean)) ips.add(clean);
    }
    try {
      final gw = await LanBeamServer.detectWindowsDefaultGatewayIp();
      if (gw != null && gw.isNotEmpty && !ownIps.contains(gw)) {
        ips.add(gw);
      }
    } catch (_) {}

    if (Platform.isWindows) {
      try {
        final res = await Process.run('arp', ['-a']).timeout(const Duration(seconds: 2));
        if (res.exitCode == 0) {
          final regex = RegExp(r'^\s*(\d+\.\d+\.\d+\.\d+)\s+[0-9a-f-]+\s+dynamic',
              caseSensitive: false, multiLine: true);
          for (final m in regex.allMatches(res.stdout.toString())) {
            final ip = m.group(1)!;
            if (!ip.startsWith('127.') &&
                !ip.startsWith('169.254.') &&
                !ip.startsWith('224.') &&
                !ip.startsWith('239.') &&
                !ip.endsWith('.255') &&
                !ownIps.contains(ip)) {
              ips.add(ip);
            }
          }
        }
      } catch (_) {}
    } else if (Platform.isAndroid) {
      try {
        final f = File('/proc/net/arp');
        if (await f.exists()) {
          final lines = await f.readAsLines();
          for (final line in lines.skip(1)) {
            final parts = line.trim().split(RegExp(r'\s+'));
            if (parts.isNotEmpty) {
              final ip = parts.first;
              if (InternetAddress.tryParse(ip) != null &&
                  !ip.startsWith('127.') &&
                  !ownIps.contains(ip)) {
                ips.add(ip);
              }
            }
          }
        }
      } catch (_) {}
    }
    return ips;
  }

  /// Directly queries a single IPv4 host on TCP port [port] (`/radar/info`) —
  /// bypasses Android Hotspot & Router UDP broadcast isolation 100%!
  Future<RadarDevice?> probeDirectIp(
    String ip, {
    int port = preferredTransferPort,
    Duration connectTimeout = const Duration(milliseconds: 420),
  }) async {
    final cleanIp = ip.trim();
    if (cleanIp.isEmpty || InternetAddress.tryParse(cleanIp) == null) return null;

    // Fast TCP connect pre-check so closed hosts bail out immediately
    Socket? probeSock;
    try {
      probeSock = await Socket.connect(cleanIp, port, timeout: connectTimeout);
    } catch (_) {
      return null;
    } finally {
      try {
        probeSock?.destroy();
      } catch (_) {}
    }

    final client = HttpClient()..connectionTimeout = const Duration(milliseconds: 900);
    try {
      final uri = Uri.parse('http://$cleanIp:$port/radar/info');
      final req = await client.getUrl(uri).timeout(const Duration(milliseconds: 900));
      final resp = await req.close().timeout(const Duration(milliseconds: 900));
      if (resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return null;
      }
      final body = await utf8.decoder.bind(resp).join();
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['app'] != 'VeloGrabQuickRadar') return null;
      final remoteId = (decoded['id']?.toString() ?? '').trim();
      if (remoteId.isEmpty || remoteId == _localDeviceId) return null;
      final remotePort = (decoded['port'] as num?)?.toInt() ?? port;
      final name = (decoded['name']?.toString() ?? '').trim();
      final plat = (decoded['platform']?.toString() ?? 'other').trim();
      final allowPair = decoded['allowPairing'] != false;

      final dev = RadarDevice(
        id: 'wifi_$remoteId',
        deviceId: remoteId,
        name: name.isNotEmpty ? name : cleanIp,
        platform: plat,
        transport: RadarTransport.wifiFast,
        ip: cleanIp,
        port: remotePort,
        allowPairing: allowPair,
        lastSeen: DateTime.now(),
      );
      _discovered[dev.deviceId] = dev;
      _emitDevices();
      return dev;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Active TCP `/radar/info` sweep:
  /// 1. Priority targets (paired `lastIp`, Phone Hotspot Default Gateway, ARP neighbors) in <50ms.
  /// 2. Fast parallel `/24` subnet sweep on the active Wi-Fi/Hotspot subnet so Phone Hotspot
  ///    always finds PC (and vice versa) even when Android drops all UDP broadcasts!
  Future<void> _runActiveTcpDiscovery({bool includeFullSubnet = true}) async {
    if (!_scanningActive || _tcpSweepInProgress) return;
    _tcpSweepInProgress = true;
    try {
      final localCandidates = await LanBeamServer.detectAllLocalLanIps();
      final ownIps = localCandidates.map((c) => c.ip).toSet();

      // Phase 1: Instant probe of priority targets (Gateway + ARP + Paired lastIps)
      final priority = await _collectPriorityNeighborIps(ownIps);
      if (priority.isNotEmpty && _scanningActive) {
        await Future.wait(
          priority.map((ip) => probeDirectIp(ip, connectTimeout: const Duration(milliseconds: 550))),
        );
      }

      if (!includeFullSubnet || !_scanningActive || localCandidates.isEmpty) return;

      // Phase 2: Fast batched /24 sweep on primary active Wi-Fi / Hotspot interface
      final primaryIp = localCandidates.first.ip;
      final parts = primaryIp.split('.');
      if (parts.length != 4) return;
      final prefix = '${parts[0]}.${parts[1]}.${parts[2]}';
      final subnetIps = <String>[];
      for (int host = 1; host <= 254; host++) {
        final ip = '$prefix.$host';
        if (ownIps.contains(ip) || priority.contains(ip)) continue;
        subnetIps.add(ip);
      }

      const batchSize = 36;
      for (int i = 0; i < subnetIps.length && _scanningActive; i += batchSize) {
        final end = min(i + batchSize, subnetIps.length);
        final batch = subnetIps.sublist(i, end);
        await Future.wait(
          batch.map((ip) => probeDirectIp(ip, connectTimeout: const Duration(milliseconds: 280))),
        );
      }
    } catch (_) {
    } finally {
      _tcpSweepInProgress = false;
    }
  }

  void _sendBeaconTo(InternetAddress target, int port) {
    final sock = _udpSocket;
    if (sock == null || !_visibleReceiverActive || _boundTcpPort <= 0) return;
    final payload = utf8.encode(jsonEncode({
      'app': 'VeloGrabQuickRadar',
      'type': 'beacon',
      'v': 2,
      'id': _localDeviceId,
      'name': _deviceName,
      'platform': currentPlatformTag,
      'port': _boundTcpPort,
      'allowPairing': _allowNewPairing,
    }));
    try {
      sock.send(payload, target, port);
    } catch (_) {}
  }

  Future<void> _broadcastBeacon() async {
    if (!_visibleReceiverActive || _boundTcpPort <= 0) return;
    final targets = await _broadcastTargets();
    for (final t in targets) {
      _sendBeaconTo(t, discoveryPort);
    }
  }

  Future<void> _broadcastProbe() async {
    final sock = _udpSocket;
    if (sock == null || !_scanningActive) return;
    final payload = utf8.encode(jsonEncode({
      'app': 'VeloGrabQuickRadar',
      'type': 'probe',
      'v': 2,
      'id': _localDeviceId,
    }));
    final targets = await _broadcastTargets();
    for (final t in targets) {
      try {
        sock.send(payload, t, discoveryPort);
      } catch (_) {}
    }
  }

  void _emitDevices() {
    if (_devicesController.isClosed) return;
    final list = _discovered.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _devicesController.add(list);
  }

  void setAllowNewPairing(bool allow) {
    _allowNewPairing = allow;
    if (_visibleReceiverActive) {
      unawaited(_broadcastBeacon());
    }
  }

  /// Starts advertising this device on the local Wi-Fi / Hotspot Radar and
  /// listening for PIN pairing & authenticated incoming transfers from paired devices.
  Future<int> startVisibleReceiver({
    required String outputDir,
    required String deviceName,
    bool allowNewPairing = true,
    TrustedRadarDevice? Function(String deviceId)? trustedLookup,
    bool Function()? autoAcceptTrusted,
    Future<QuickRadarPairDecision> Function(QuickRadarPairRequest req)? onPairRequest,
    required Future<bool> Function(QuickRadarIncomingOffer offer) onIncomingOffer,
    required Future<void> Function(VeloShareTransferItem item) onItemReceived,
  }) async {
    await stopVisibleReceiver();
    final dir = Directory(outputDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    _outputDir = outputDir;
    _deviceName = deviceName.trim().isNotEmpty ? deviceName.trim() : _defaultDeviceName();
    _allowNewPairing = allowNewPairing;
    _trustedLookup = trustedLookup;
    _autoAcceptTrustedProvider = autoAcceptTrusted;
    _onPairRequest = onPairRequest;
    _onIncomingOffer = onIncomingOffer;
    _onItemReceived = onItemReceived;

    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, preferredTransferPort);
    } catch (_) {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _tcpServer = server;
    _boundTcpPort = server.port;
    _visibleReceiverActive = true;

    server.listen(_handleTcpRequest, onError: (_) {});

    await _ensureUdpSocket();
    await _broadcastBeacon();
    _beaconTimer?.cancel();
    _beaconTimer = Timer.periodic(const Duration(milliseconds: 1800), (_) {
      unawaited(_broadcastBeacon());
    });
    return _boundTcpPort;
  }

  Future<void> _broadcastBye() async {
    final sock = _udpSocket;
    if (sock == null) return;
    final payload = utf8.encode(jsonEncode({
      'app': 'VeloGrabQuickRadar',
      'type': 'bye',
      'v': 2,
      'id': _localDeviceId,
    }));
    final targets = await _broadcastTargets();
    for (final t in targets) {
      try {
        sock.send(payload, t, discoveryPort);
      } catch (_) {}
    }
  }

  Future<void> stopVisibleReceiver() async {
    final wasActive = _visibleReceiverActive;
    _visibleReceiverActive = false;
    _beaconTimer?.cancel();
    _beaconTimer = null;
    if (wasActive) {
      await _broadcastBye();
    }
    for (final c in _pendingOffers.values) {
      if (!c.isCompleted) c.complete(false);
    }
    _pendingOffers.clear();
    _approvedSessions.clear();
    final srv = _tcpServer;
    _tcpServer = null;
    _boundTcpPort = 0;
    if (srv != null) {
      try {
        await srv.close(force: true);
      } catch (_) {}
    }
    if (!_scanningActive) {
      _closeUdpSocket();
    }
  }

  Future<void> startScanning({List<String> knownPeerIps = const []}) async {
    _knownPeerIps = List<String>.from(knownPeerIps);
    _scanningActive = true;
    await _ensureUdpSocket();
    await _broadcastProbe();
    unawaited(_runActiveTcpDiscovery(includeFullSubnet: true));

    int tick = 0;
    _probeTimer?.cancel();
    _probeTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      tick++;
      unawaited(_broadcastProbe());
      // Priority Gateway/ARP/Paired probe every 2s; full /24 subnet refresh every 6s
      unawaited(_runActiveTcpDiscovery(includeFullSubnet: tick % 3 == 0));
    });
    _pruneTimer?.cancel();
    _pruneTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      final now = DateTime.now();
      final before = _discovered.length;
      _discovered.removeWhere((_, d) => now.difference(d.lastSeen).inSeconds > 7);
      if (_discovered.length != before) _emitDevices();
    });
  }

  Future<void> stopScanning() async {
    _scanningActive = false;
    _probeTimer?.cancel();
    _probeTimer = null;
    _pruneTimer?.cancel();
    _pruneTimer = null;
    _discovered.clear();
    _emitDevices();
    if (!_visibleReceiverActive) {
      _closeUdpSocket();
    }
  }

  void _closeUdpSocket() {
    final sock = _udpSocket;
    _udpSocket = null;
    try {
      sock?.close();
    } catch (_) {}
  }

  Future<void> _handleTcpRequest(HttpRequest req) async {
    req.response.headers.set('Cache-Control', 'no-store');
    try {
      final path = req.uri.path;
      if (req.method == 'GET' && path == '/radar/info') {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'app': 'VeloGrabQuickRadar',
            'v': 2,
            'id': _localDeviceId,
            'name': _deviceName,
            'platform': currentPlatformTag,
            'port': _boundTcpPort,
            'allowPairing': _allowNewPairing,
          }));
        await req.response.close();
        return;
      }
      if (req.method == 'POST' && path == '/radar/pair/request') {
        await _handlePairRequest(req);
        return;
      }
      if (req.method == 'POST' && path == '/radar/offer') {
        await _handleOfferRequest(req);
        return;
      }
      if (req.method == 'GET' && path == '/radar/resume') {
        await _handleResumeCheck(req);
        return;
      }
      if (req.method == 'POST' && path == '/radar/upload') {
        await _handleUploadRequest(req);
        return;
      }
      if (req.method == 'POST' && path == '/radar/clipboard') {
        await _handleClipboardRequest(req);
        return;
      }
      req.response
        ..statusCode = HttpStatus.notFound
        ..write('Not found');
      await req.response.close();
    } catch (_) {
      try {
        req.response
          ..statusCode = HttpStatus.internalServerError
          ..write('Transfer error');
        await req.response.close();
      } catch (_) {}
    }
  }

  Future<void> _handlePairRequest(HttpRequest req) async {
    if (!_allowNewPairing) {
      req.response
        ..statusCode = HttpStatus.forbidden
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'paired': false, 'reason': 'Pairing mode is disabled on receiver'}));
      await req.response.close();
      return;
    }

    final chunks = <int>[];
    int total = 0;
    await for (final c in req) {
      total += c.length;
      if (total > _maxOfferBytes) {
        req.response
          ..statusCode = HttpStatus.requestEntityTooLarge
          ..write('Pairing request too large');
        await req.response.close();
        return;
      }
      chunks.addAll(c);
    }

    final decoded = jsonDecode(utf8.decode(chunks));
    if (decoded is! Map<String, dynamic>) {
      req.response
        ..statusCode = HttpStatus.badRequest
        ..write('Invalid pairing request');
      await req.response.close();
      return;
    }

    final requesterId = (decoded['requesterId']?.toString() ?? '').trim();
    final requesterName = (decoded['requesterName']?.toString() ?? 'VeloGrab Device').trim();
    final requesterPlatform = (decoded['requesterPlatform']?.toString() ?? 'other').trim();
    final nonce = (decoded['nonce']?.toString() ?? '').trim();
    final pinHash = (decoded['pinHash']?.toString() ?? '').trim();
    final reqBt = decoded['requesterBtAddress']?.toString();

    if (requesterId.isEmpty || nonce.isEmpty || pinHash.isEmpty) {
      req.response
        ..statusCode = HttpStatus.badRequest
        ..write('Missing pairing fields');
      await req.response.close();
      return;
    }

    final pairReq = QuickRadarPairRequest(
      requestId: 'pair_${DateTime.now().millisecondsSinceEpoch}_${_randomHex(4)}',
      requesterId: requesterId,
      requesterName: requesterName,
      requesterPlatform: requesterPlatform,
      transport: RadarTransport.wifiFast,
      nonce: nonce,
      pinHash: pinHash,
      requesterBtAddress: reqBt,
    );

    final handler = _onPairRequest;
    if (handler == null) {
      req.response
        ..statusCode = HttpStatus.forbidden
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'paired': false, 'reason': 'Receiver cannot pair right now'}));
      await req.response.close();
      return;
    }

    final decision = await handler(pairReq).timeout(
      const Duration(seconds: 75),
      onTimeout: () => const QuickRadarPairDecision(accepted: false, reason: 'Pairing timed out'),
    );

    if (!decision.accepted || decision.sharedSecret == null || decision.sharedSecret!.isEmpty) {
      req.response
        ..statusCode = HttpStatus.forbidden
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'paired': false,
          'reason': decision.reason ?? 'Incorrect PIN or declined',
        }));
      await req.response.close();
      return;
    }

    req.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({
        'paired': true,
        'deviceId': _localDeviceId,
        'deviceName': _deviceName,
        'platform': currentPlatformTag,
        'sharedSecret': decision.sharedSecret,
      }));
    await req.response.close();
  }

  Future<void> _handleOfferRequest(HttpRequest req) async {
    final chunks = <int>[];
    int total = 0;
    await for (final c in req) {
      total += c.length;
      if (total > _maxOfferBytes) {
        req.response
          ..statusCode = HttpStatus.requestEntityTooLarge
          ..write('Offer payload too large');
        await req.response.close();
        return;
      }
      chunks.addAll(c);
    }

    final decoded = jsonDecode(utf8.decode(chunks));
    if (decoded is! Map<String, dynamic>) {
      req.response
        ..statusCode = HttpStatus.badRequest
        ..write('Invalid offer');
      await req.response.close();
      return;
    }

    final senderId = (decoded['senderId']?.toString() ?? '').trim();
    final pin = (decoded['pin']?.toString() ?? '0000').trim();
    final authProof = (decoded['authProof']?.toString() ?? '').trim();

    bool isTrusted = false;
    final lookup = _trustedLookup;
    if (lookup != null) {
      final trusted = senderId.isNotEmpty ? lookup(senderId) : null;
      if (trusted == null) {
        req.response
          ..statusCode = HttpStatus.unauthorized
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'accepted': false,
            'reason': 'Device is not paired — pair with a PIN first.',
          }));
        await req.response.close();
        return;
      }
      final expectedProof = computeAuthProof(trusted.sharedSecret, pin);
      if (!_constantTimeEquals(authProof, expectedProof)) {
        req.response
          ..statusCode = HttpStatus.unauthorized
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'accepted': false,
            'reason': 'Pairing authentication failed. Please re-pair devices.',
          }));
        await req.response.close();
        return;
      }
      isTrusted = true;
    }

    final reqId = 'radar_${DateTime.now().millisecondsSinceEpoch}_${_randomHex(4)}';
    final filesRaw = (decoded['files'] as List<dynamic>?) ?? const [];
    final fileNames = filesRaw
        .whereType<Map<String, dynamic>>()
        .map((m) => m['name']?.toString() ?? 'file')
        .toList();
    int totalBytes = 0;
    for (final m in filesRaw.whereType<Map<String, dynamic>>()) {
      totalBytes += (m['size'] as num?)?.toInt() ?? 0;
    }

    final offer = QuickRadarIncomingOffer(
      requestId: reqId,
      senderId: senderId,
      senderName: (decoded['senderName']?.toString() ?? 'Paired Device').trim(),
      senderPlatform: (decoded['senderPlatform']?.toString() ?? 'other').trim(),
      transport: RadarTransport.wifiFast,
      kind: (decoded['kind']?.toString() ?? 'files') == 'clipboard' ? 'clipboard' : 'files',
      pin: pin,
      fileNames: fileNames,
      totalBytes: totalBytes,
      clipboardPreview: decoded['clipboardPreview']?.toString(),
      isTrusted: isTrusted,
    );

    bool accepted = false;
    final autoAccept = isTrusted && (_autoAcceptTrustedProvider?.call() == true);
    if (autoAccept) {
      accepted = true;
    } else if (_onIncomingOffer != null) {
      final completer = Completer<bool>();
      _pendingOffers[reqId] = completer;
      unawaited(_onIncomingOffer!(offer).then((ok) {
        if (!completer.isCompleted) completer.complete(ok);
      }).catchError((_) {
        if (!completer.isCompleted) completer.complete(false);
      }));
      accepted = await completer.future.timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          _pendingOffers.remove(reqId);
          return false;
        },
      );
    }

    if (!accepted) {
      req.response
        ..statusCode = HttpStatus.forbidden
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'accepted': false, 'reason': 'Declined by user'}));
      await req.response.close();
      return;
    }

    final sessionId = _randomHex(16);
    final sessionKey = _randomHex(8);
    _approvedSessions[sessionId] = _ApprovedRadarSession(
      sessionKey: sessionKey,
      expiresAt: DateTime.now().add(const Duration(minutes: 15)),
      senderName: offer.senderName,
    );

    req.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({
        'accepted': true,
        'sessionId': sessionId,
        'sessionKey': sessionKey,
      }));
    await req.response.close();
  }

  _ApprovedRadarSession? _validateSession(HttpRequest req) {
    final sessionId = req.uri.queryParameters['session'] ?? '';
    final key = req.headers.value('x-veloradar-key') ?? '';
    final session = _approvedSessions[sessionId];
    if (session == null) return null;
    if (DateTime.now().isAfter(session.expiresAt)) {
      _approvedSessions.remove(sessionId);
      return null;
    }
    if (!_constantTimeEquals(key, session.sessionKey)) return null;
    return session;
  }

  Future<void> _handleClipboardRequest(HttpRequest req) async {
    if (_validateSession(req) == null) {
      req.response
        ..statusCode = HttpStatus.unauthorized
        ..write('Unauthorized');
      await req.response.close();
      return;
    }
    final chunks = <int>[];
    int total = 0;
    await for (final c in req) {
      total += c.length;
      if (total > _maxClipboardBytes) {
        req.response
          ..statusCode = HttpStatus.requestEntityTooLarge
          ..write('Clipboard exceeds 256 KB');
        await req.response.close();
        return;
      }
      chunks.addAll(c);
    }
    final decoded = jsonDecode(utf8.decode(chunks));
    final text = decoded is Map ? (decoded['text']?.toString() ?? '') : '';
    if (text.trim().isEmpty) {
      req.response
        ..statusCode = HttpStatus.badRequest
        ..write('Empty clipboard');
      await req.response.close();
      return;
    }

    final item = VeloShareTransferItem(
      id: 'radar_clip_${DateTime.now().millisecondsSinceEpoch}',
      title: text.length > 60 ? '${text.substring(0, 60)}...' : text,
      kind: 'clipboard',
      direction: 'received',
      sizeBytes: utf8.encode(text).length,
      textContent: text,
      timestamp: DateTime.now(),
    );
    if (_onItemReceived != null) {
      await _onItemReceived!(item);
    }
    req.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'ok': true}));
    await req.response.close();
  }

  static String computeTransferId(String fileName, int fileSize) {
    return Sha256Hasher.hashBytes(utf8.encode('${_safeName(fileName)}:$fileSize')).substring(0, 16);
  }

  File _partFileFor(String tid) {
    final safeTid = tid.replaceAll(RegExp(r'[^a-fA-F0-9]'), '');
    return File(p.join(_outputDir, '.veloshare_${safeTid.isEmpty ? 'part' : safeTid}.part'));
  }

  Future<void> _handleResumeCheck(HttpRequest req) async {
    if (_validateSession(req) == null) {
      req.response
        ..statusCode = HttpStatus.unauthorized
        ..write('Unauthorized');
      await req.response.close();
      return;
    }
    final tid = (req.uri.queryParameters['tid'] ?? '').trim();
    int offset = 0;
    if (tid.isNotEmpty) {
      final part = _partFileFor(tid);
      if (await part.exists()) {
        offset = await part.length();
      }
    }
    req.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.json
      ..write(jsonEncode({'offset': offset}));
    await req.response.close();
  }

  Future<void> _handleUploadRequest(HttpRequest req) async {
    if (_validateSession(req) == null) {
      req.response
        ..statusCode = HttpStatus.unauthorized
        ..write('Unauthorized');
      await req.response.close();
      return;
    }

    final rawName = req.uri.queryParameters['name']?.trim() ?? '';
    final safeFileName = _safeName(rawName);
    final expectedSize = int.tryParse(req.uri.queryParameters['size'] ?? '') ??
        (req.contentLength > 0 ? req.contentLength : 0);
    final tid = (req.uri.queryParameters['tid']?.trim().isNotEmpty == true)
        ? req.uri.queryParameters['tid']!.trim()
        : computeTransferId(safeFileName, expectedSize);
    final requestedOffset = int.tryParse(req.headers.value('x-veloshare-offset') ?? '0') ?? 0;
    final expectedSha = (req.headers.value('x-veloshare-sha256') ?? '').trim().toLowerCase();

    final dir = Directory(_outputDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final partFile = _partFileFor(tid);
    int existingLen = await partFile.exists() ? await partFile.length() : 0;
    final bool canAppend = requestedOffset > 0 && existingLen == requestedOffset;
    final sink = partFile.openWrite(mode: canAppend ? FileMode.append : FileMode.write);
    int received = canAppend ? requestedOffset : 0;
    final sw = Stopwatch()..start();
    int lastEmitMs = 0;

    try {
      await for (final chunk in req) {
        sink.add(chunk);
        received += chunk.length;
        final now = sw.elapsedMilliseconds;
        if (now - lastEmitMs >= 140) {
          lastEmitMs = now;
          final sec = now / 1000.0;
          final transferredThisLeg = received - (canAppend ? requestedOffset : 0);
          _emitProgress(VeloShareProgress(
            active: true,
            label: canAppend
                ? 'Resuming $safeFileName (Fast Wi-Fi)...'
                : 'Receiving $safeFileName (Fast Wi-Fi)...',
            bytesTransferred: received,
            totalBytes: expectedSize > 0 ? expectedSize : received,
            speedText: _formatSpeedText(sec > 0.05 ? transferredThisLeg / sec : 0),
            currentFileIndex: 1,
            totalFiles: 1,
          ));
        }
      }
      await sink.flush();
      await sink.close();

      // Verify completeness before finalizing (keep .part on disk if dropped mid-way for Resume!)
      if (expectedSize > 0 && received < expectedSize) {
        _emitProgress(VeloShareProgress(
          active: false,
          label: 'Transfer paused at $received/$expectedSize bytes (resumable)',
          bytesTransferred: received,
          totalBytes: expectedSize,
        ));
        req.response
          ..statusCode = HttpStatus.conflict
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'ok': false,
            'resumable': true,
            'offset': received,
            'reason': 'Incomplete transfer — tap Resume to continue from $received bytes',
          }));
        await req.response.close();
        return;
      }

      String? sha;
      try {
        sha = await Sha256Hasher.hashFileAsync(partFile.path);
      } catch (_) {}

      // Integrity check: if SHA-256 mismatches, delete corrupted part so clean Resume re-transfers it!
      if (expectedSha.isNotEmpty && (sha == null || !_constantTimeEquals(sha, expectedSha))) {
        try {
          if (await partFile.exists()) await partFile.delete();
        } catch (_) {}
        _emitProgress(VeloShareProgress(
          active: false,
          label: 'Corrupted transfer detected — ready to resume cleanly',
          bytesTransferred: 0,
          totalBytes: expectedSize,
        ));
        req.response
          ..statusCode = HttpStatus.conflict
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({
            'ok': false,
            'corrupted': true,
            'reason': 'SHA-256 integrity mismatch — file corrupted during transfer',
          }));
        await req.response.close();
        return;
      }

      final outFile = _resolveUniqueFile(_outputDir, safeFileName);
      await partFile.rename(outFile.path);

      final sec = sw.elapsedMilliseconds / 1000.0;
      _emitProgress(VeloShareProgress(
        active: false,
        label: 'Received $safeFileName',
        bytesTransferred: received,
        totalBytes: received,
        speedText: _formatSpeedText(sec > 0.05 ? received / sec : 0),
        currentFileIndex: 1,
        totalFiles: 1,
      ));

      final item = VeloShareTransferItem(
        id: 'radar_rx_${DateTime.now().millisecondsSinceEpoch}',
        title: p.basename(outFile.path),
        kind: 'file',
        direction: 'received',
        sizeBytes: received,
        filePath: outFile.path,
        sha256: sha,
        timestamp: DateTime.now(),
      );
      if (_onItemReceived != null) {
        await _onItemReceived!(item);
      }

      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'ok': true, 'size': received, 'sha256': sha}));
      await req.response.close();
    } catch (e) {
      try {
        await sink.flush();
        await sink.close();
      } catch (_) {}
      // Keep .part file intact on network drop so user can Resume right from where it stopped!
      rethrow;
    }
  }

  void _emitProgress(VeloShareProgress p) {
    if (!_progressController.isClosed) _progressController.add(p);
  }

  /// Sends a PIN-verified pairing request to an unpaired nearby VeloGrab device over Wi-Fi/Hotspot.
  static Future<TrustedRadarDevice> requestPairingOverWifi({
    required RadarDevice target,
    required String localDeviceId,
    required String localDeviceName,
    required String pin,
    String? localBtAddress,
  }) async {
    if (target.ip == null || target.port == null) {
      throw Exception('Target device IP address is unavailable.');
    }
    final nonce = _randomHex(16);
    final pinHash = hashPairingPin(pin, nonce);

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final uri = Uri.parse('http://${target.ip}:${target.port}/radar/pair/request');
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode({
        'requesterId': localDeviceId,
        'requesterName': localDeviceName,
        'requesterPlatform': currentPlatformTag,
        'requesterBtAddress': localBtAddress,
        'nonce': nonce,
        'pinHash': pinHash,
      })));
      final resp = await req.close().timeout(const Duration(seconds: 80));
      final body = await utf8.decoder.bind(resp).join();
      final json = body.trim().isNotEmpty ? jsonDecode(body) as Map<String, dynamic> : const <String, dynamic>{};

      if (resp.statusCode != HttpStatus.ok || json['paired'] != true) {
        final reason = json['reason']?.toString() ?? 'Pairing failed (HTTP ${resp.statusCode})';
        throw Exception(reason);
      }

      final remoteId = (json['deviceId']?.toString() ?? target.deviceId).trim();
      final remoteName = (json['deviceName']?.toString() ?? target.name).trim();
      final remotePlat = (json['platform']?.toString() ?? target.platform).trim();
      final secret = (json['sharedSecret']?.toString() ?? '').trim();
      if (remoteId.isEmpty || secret.isEmpty) {
        throw Exception('Invalid pairing response from device.');
      }

      return TrustedRadarDevice(
        deviceId: remoteId,
        name: remoteName,
        platform: remotePlat,
        sharedSecret: secret,
        lastIp: target.ip,
        pairedAt: DateTime.now(),
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Sends staged files to a paired Fast Wi-Fi Radar device with cryptographic auth proof.
  static Future<List<VeloShareTransferItem>> sendFilesOverWifi({
    required RadarDevice target,
    required String localDeviceId,
    required String senderName,
    required String sharedSecret,
    required String pin,
    required List<String> filePaths,
    void Function(VeloShareProgress progress)? onProgress,
  }) async {
    if (target.ip == null || target.port == null) {
      throw Exception('Target device IP address is unavailable.');
    }
    final validFiles = <File>[];
    int totalBytesAll = 0;
    final meta = <Map<String, dynamic>>[];
    for (final fp in filePaths) {
      final f = File(fp);
      if (await f.exists()) {
        final sz = await f.length();
        validFiles.add(f);
        totalBytesAll += sz;
        meta.add({'name': p.basename(fp), 'size': sz});
      }
    }
    if (validFiles.isEmpty) {
      throw Exception('No valid files selected to send.');
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..autoUncompress = false;
    try {
      onProgress?.call(VeloShareProgress(
        active: true,
        label: 'Connecting to paired device ${target.name}...',
        bytesTransferred: 0,
        totalBytes: totalBytesAll,
        currentFileIndex: 0,
        totalFiles: validFiles.length,
      ));

      final offerUri = Uri.parse('http://${target.ip}:${target.port}/radar/offer');
      final offerReq = await client.postUrl(offerUri);
      offerReq.headers.contentType = ContentType.json;
      offerReq.add(utf8.encode(jsonEncode({
        'senderId': localDeviceId,
        'senderName': senderName,
        'senderPlatform': currentPlatformTag,
        'authProof': computeAuthProof(sharedSecret, pin),
        'kind': 'files',
        'pin': pin,
        'files': meta,
      })));
      final offerResp = await offerReq.close().timeout(const Duration(seconds: 65));
      final offerBody = await utf8.decoder.bind(offerResp).join();
      final offerJson = offerBody.trim().isNotEmpty
          ? (jsonDecode(offerBody) as Map<String, dynamic>)
          : const <String, dynamic>{};
      if (offerResp.statusCode == HttpStatus.unauthorized) {
        throw Exception(offerJson['reason']?.toString() ?? 'Device is not paired — pair with a PIN first.');
      }
      if (offerResp.statusCode == HttpStatus.forbidden) {
        throw Exception('Transfer was declined by ${target.name}.');
      }
      if (offerResp.statusCode != HttpStatus.ok) {
        throw Exception('Receiver rejected offer (HTTP ${offerResp.statusCode}).');
      }
      final sessionId = offerJson['sessionId']?.toString() ?? '';
      final sessionKey = offerJson['sessionKey']?.toString() ?? '';
      if (sessionId.isEmpty || sessionKey.isEmpty) {
        throw Exception('Invalid receiver session response.');
      }

      final sw = Stopwatch()..start();
      int bytesSentAll = 0;
      int lastEmitMs = 0;
      final sentItems = <VeloShareTransferItem>[];

      for (int i = 0; i < validFiles.length; i++) {
        final f = validFiles[i];
        final name = p.basename(f.path);
        final size = await f.length();
        final tid = computeTransferId(name, size);
        final expectedSha = await Sha256Hasher.hashFileAsync(f.path) ?? '';

        bool fileDone = false;
        for (int attempt = 0; attempt < 2 && !fileDone; attempt++) {
          int resumeOffset = 0;
          try {
            final resumeUri = Uri.parse('http://${target.ip}:${target.port}/radar/resume')
                .replace(queryParameters: {'session': sessionId, 'tid': tid});
            final rReq = await client.getUrl(resumeUri);
            rReq.headers.set('X-VeloRadar-Key', sessionKey);
            final rResp = await rReq.close().timeout(const Duration(seconds: 6));
            final rBody = await utf8.decoder.bind(rResp).join();
            if (rResp.statusCode == HttpStatus.ok) {
              final rJson = jsonDecode(rBody) as Map<String, dynamic>;
              final off = (rJson['offset'] as num?)?.toInt() ?? 0;
              if (off > 0 && off < size) {
                resumeOffset = off;
              }
            }
          } catch (_) {}

          final remainingBytes = size - resumeOffset;
          if (resumeOffset > 0) {
            bytesSentAll += resumeOffset;
          }

          final uploadUri = Uri.parse('http://${target.ip}:${target.port}/radar/upload').replace(
            queryParameters: {'session': sessionId, 'name': name, 'size': '$size', 'tid': tid},
          );
          final req = await client.postUrl(uploadUri);
          req.bufferOutput = false;
          req.headers
            ..set('X-VeloRadar-Key', sessionKey)
            ..set('X-VeloShare-Offset', '$resumeOffset')
            ..set('X-VeloShare-Sha256', expectedSha)
            ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream')
            ..set(HttpHeaders.contentLengthHeader, '$remainingBytes');

          final raf = await f.open();
          try {
            if (resumeOffset > 0) {
              await raf.setPosition(resumeOffset);
            }
            int offset = resumeOffset;
            while (offset < size) {
              final toRead = min(_chunkSize, size - offset);
              final bytes = await raf.read(toRead);
              if (bytes.isEmpty) break;
              req.add(bytes);
              offset += bytes.length;
              bytesSentAll += bytes.length;
              final now = sw.elapsedMilliseconds;
              if (now - lastEmitMs >= 120) {
                lastEmitMs = now;
                final sec = now / 1000.0;
                onProgress?.call(VeloShareProgress(
                  active: true,
                  label: resumeOffset > 0
                      ? 'Resuming $name (${i + 1}/${validFiles.length})...'
                      : 'Sending $name (${i + 1}/${validFiles.length})...',
                  bytesTransferred: bytesSentAll,
                  totalBytes: totalBytesAll,
                  speedText: _formatSpeedText(sec > 0.05 ? bytesSentAll / sec : 0),
                  currentFileIndex: i + 1,
                  totalFiles: validFiles.length,
                ));
              }
            }
          } finally {
            await raf.close();
          }
          final resp = await req.close();
          final respBody = await utf8.decoder.bind(resp).join();
          if (resp.statusCode == HttpStatus.ok) {
            fileDone = true;
          } else if (resp.statusCode == HttpStatus.conflict && attempt == 0) {
            // Corrupted or incomplete — auto-retry cleanly once!
            continue;
          } else {
            String msg = 'Upload failed for $name (HTTP ${resp.statusCode}).';
            try {
              final j = jsonDecode(respBody);
              if (j is Map && j['reason'] != null) msg = j['reason'].toString();
            } catch (_) {}
            throw Exception(msg);
          }
        }
        sentItems.add(VeloShareTransferItem(
          id: 'radar_tx_${DateTime.now().millisecondsSinceEpoch}_$i',
          title: name,
          kind: 'file',
          direction: 'sent',
          sizeBytes: size,
          filePath: f.path,
          sha256: expectedSha.isNotEmpty ? expectedSha : null,
          timestamp: DateTime.now(),
        ));
      }

      final sec = sw.elapsedMilliseconds / 1000.0;
      onProgress?.call(VeloShareProgress(
        active: false,
        label: 'Sent ${sentItems.length} file(s) to ${target.name}',
        bytesTransferred: bytesSentAll,
        totalBytes: totalBytesAll,
        speedText: _formatSpeedText(sec > 0.05 ? bytesSentAll / sec : 0),
        currentFileIndex: sentItems.length,
        totalFiles: validFiles.length,
      ));
      return sentItems;
    } finally {
      client.close(force: true);
    }
  }

  /// Sends clipboard text to a paired Fast Wi-Fi Radar device with cryptographic auth proof.
  static Future<VeloShareTransferItem> sendClipboardOverWifi({
    required RadarDevice target,
    required String localDeviceId,
    required String senderName,
    required String sharedSecret,
    required String pin,
    required String text,
  }) async {
    if (target.ip == null || target.port == null) {
      throw Exception('Target device IP address is unavailable.');
    }
    final clean = text.trim();
    if (clean.isEmpty) throw Exception('Clipboard text is empty.');
    final bytes = utf8.encode(clean);
    if (bytes.length > _maxClipboardBytes) {
      throw Exception('Clipboard text exceeds 256 KB limit.');
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    try {
      final offerUri = Uri.parse('http://${target.ip}:${target.port}/radar/offer');
      final offerReq = await client.postUrl(offerUri);
      offerReq.headers.contentType = ContentType.json;
      offerReq.add(utf8.encode(jsonEncode({
        'senderId': localDeviceId,
        'senderName': senderName,
        'senderPlatform': currentPlatformTag,
        'authProof': computeAuthProof(sharedSecret, pin),
        'kind': 'clipboard',
        'pin': pin,
        'files': const [],
        'clipboardPreview': clean.length > 100 ? '${clean.substring(0, 100)}...' : clean,
      })));
      final offerResp = await offerReq.close().timeout(const Duration(seconds: 65));
      final offerBody = await utf8.decoder.bind(offerResp).join();
      final offerJson = offerBody.trim().isNotEmpty
          ? (jsonDecode(offerBody) as Map<String, dynamic>)
          : const <String, dynamic>{};
      if (offerResp.statusCode == HttpStatus.unauthorized) {
        throw Exception(offerJson['reason']?.toString() ?? 'Device is not paired — pair with a PIN first.');
      }
      if (offerResp.statusCode == HttpStatus.forbidden) {
        throw Exception('Clipboard transfer was declined by ${target.name}.');
      }
      if (offerResp.statusCode != HttpStatus.ok) {
        throw Exception('Receiver rejected clipboard offer (HTTP ${offerResp.statusCode}).');
      }
      final sessionId = offerJson['sessionId']?.toString() ?? '';
      final sessionKey = offerJson['sessionKey']?.toString() ?? '';

      final clipUri = Uri.parse('http://${target.ip}:${target.port}/radar/clipboard')
          .replace(queryParameters: {'session': sessionId});
      final req = await client.postUrl(clipUri);
      req.headers
        ..set('X-VeloRadar-Key', sessionKey)
        ..set(HttpHeaders.contentTypeHeader, 'application/json');
      req.add(utf8.encode(jsonEncode({'text': clean})));
      final resp = await req.close();
      await resp.drain<void>();
      if (resp.statusCode != HttpStatus.ok) {
        throw Exception('Clipboard delivery failed (HTTP ${resp.statusCode}).');
      }
      return VeloShareTransferItem(
        id: 'radar_clip_tx_${DateTime.now().millisecondsSinceEpoch}',
        title: clean.length > 60 ? '${clean.substring(0, 60)}...' : clean,
        kind: 'clipboard',
        direction: 'sent',
        sizeBytes: bytes.length,
        textContent: clean,
        timestamp: DateTime.now(),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> dispose() async {
    await stopVisibleReceiver();
    await stopScanning();
    await _devicesController.close();
    await _progressController.close();
  }
}

/// Platform-native Bluetooth RFCOMM bridge (`com.tharusha.mediadownloader/bt_share`)
/// for offline Quick Radar transfers ONLY between explicitly paired VeloGrab devices.
class BluetoothQuickShareChannel {
  static const _channel = MethodChannel('com.tharusha.mediadownloader/bt_share');
  static bool _handlerRegistered = false;

  static Future<bool> Function(QuickRadarIncomingOffer offer)? _onIncomingOffer;
  static void Function(VeloShareProgress progress)? _onProgress;
  static Future<void> Function(VeloShareTransferItem item)? _onItemReceived;
  static void Function(String error)? _onError;

  static void attachCallbacks({
    Future<bool> Function(QuickRadarIncomingOffer offer)? onIncomingOffer,
    void Function(VeloShareProgress progress)? onProgress,
    Future<void> Function(VeloShareTransferItem item)? onItemReceived,
    void Function(String error)? onError,
  }) {
    _onIncomingOffer = onIncomingOffer;
    _onProgress = onProgress;
    _onItemReceived = onItemReceived;
    _onError = onError;
    if (_handlerRegistered) return;
    _handlerRegistered = true;

    _channel.setMethodCallHandler((call) async {
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : const <String, dynamic>{};
      switch (call.method) {
        case 'onBtIncomingRequest':
          final requestId = args['requestId']?.toString() ?? '';
          final filesList = (args['fileNames'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const <String>[];
          final offer = QuickRadarIncomingOffer(
            requestId: requestId,
            senderName: (args['senderName']?.toString() ?? 'Bluetooth Device').trim(),
            senderPlatform: (args['senderPlatform']?.toString() ?? 'other').trim(),
            transport: RadarTransport.bluetooth,
            kind: (args['kind']?.toString() ?? 'files') == 'clipboard' ? 'clipboard' : 'files',
            pin: (args['pin']?.toString() ?? '0000').trim(),
            fileNames: filesList,
            totalBytes: (args['totalBytes'] as num?)?.toInt() ?? 0,
            clipboardPreview: args['clipboardPreview']?.toString(),
          );
          bool accepted = false;
          if (_onIncomingOffer != null) {
            try {
              accepted = await _onIncomingOffer!(offer);
            } catch (_) {
              accepted = false;
            }
          }
          try {
            await _channel.invokeMethod<void>('respondIncoming', {
              'requestId': requestId,
              'accepted': accepted,
            });
          } catch (_) {}
          return null;

        case 'onBtProgress':
          final bps = (args['bytesPerSecond'] as num?)?.toDouble() ?? 0;
          _onProgress?.call(VeloShareProgress(
            active: args['active'] == true,
            label: args['label']?.toString() ?? 'Bluetooth transfer...',
            bytesTransferred: (args['bytesTransferred'] as num?)?.toInt() ?? 0,
            totalBytes: (args['totalBytes'] as num?)?.toInt() ?? 0,
            speedText: QuickRadarLanService._formatSpeedText(bps),
            currentFileIndex: (args['completedFiles'] as num?)?.toInt() ?? 0,
            totalFiles: (args['totalFiles'] as num?)?.toInt() ?? 1,
          ));
          return null;

        case 'onBtReceived':
          final kind = args['kind']?.toString() ?? 'file';
          if (kind == 'clipboard') {
            final text = args['text']?.toString() ?? '';
            if (text.isNotEmpty && _onItemReceived != null) {
              await _onItemReceived!(VeloShareTransferItem(
                id: 'bt_clip_${DateTime.now().millisecondsSinceEpoch}',
                title: text.length > 60 ? '${text.substring(0, 60)}...' : text,
                kind: 'clipboard',
                direction: 'received',
                sizeBytes: utf8.encode(text).length,
                textContent: text,
                timestamp: DateTime.now(),
              ));
            }
          } else {
            final fp = args['filePath']?.toString() ?? '';
            final sz = (args['sizeBytes'] as num?)?.toInt() ?? 0;
            if (fp.isNotEmpty && _onItemReceived != null) {
              String? sha;
              try {
                sha = await Sha256Hasher.hashFileAsync(fp);
              } catch (_) {}
              await _onItemReceived!(VeloShareTransferItem(
                id: 'bt_rx_${DateTime.now().millisecondsSinceEpoch}',
                title: p.basename(fp),
                kind: 'file',
                direction: 'received',
                sizeBytes: sz,
                filePath: fp,
                sha256: sha,
                timestamp: DateTime.now(),
              ));
            }
          }
          return null;

        case 'onBtError':
          final msg = args['message']?.toString() ?? 'Bluetooth transfer error';
          _onError?.call(msg);
          return null;
      }
      return null;
    });
  }

  static Future<({bool supported, bool enabled, String name})> getStatus() async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getStatus');
      return (
        supported: res?['supported'] == true,
        enabled: res?['enabled'] == true,
        name: (res?['name']?.toString() ?? '').trim(),
      );
    } catch (_) {
      return (supported: false, enabled: false, name: '');
    }
  }

  /// Lists OS-bonded Bluetooth phones/computers ONLY inside the "Pair New Device"
  /// picker — never dumped onto the main Quick Radar!
  static Future<List<RadarDevice>> scanOsBluetoothCandidates() async {
    try {
      final list = await _channel.invokeListMethod<dynamic>('scanDevices');
      if (list == null) return const [];
      final now = DateTime.now();
      return list.whereType<Map>().map((raw) {
        final m = Map<String, dynamic>.from(raw);
        final addr = (m['address']?.toString() ?? '').trim();
        final name = (m['name']?.toString() ?? '').trim();
        final plat = (m['platform']?.toString() ?? 'other').trim();
        return RadarDevice(
          id: 'bt_$addr',
          deviceId: 'bt_$addr',
          name: name.isNotEmpty ? name : addr,
          platform: plat,
          transport: RadarTransport.bluetooth,
          btAddress: addr,
          btPaired: m['paired'] == true,
          lastSeen: now,
        );
      }).where((d) {
        if ((d.btAddress ?? '').isEmpty) return false;
        // Filter out non-phone/computer accessories (audio headsets, watches, etc.) when class is known
        return d.platform == 'windows' || d.platform == 'android' || d.btPaired;
      }).toList();
    } on PlatformException catch (e) {
      throw Exception('Bluetooth scan failed: ${e.message ?? e.code}');
    } catch (e) {
      throw Exception('Bluetooth scan unavailable: $e');
    }
  }

  /// Performs a Bluetooth RFCOMM PIN Pairing handshake using our existing
  /// consent channel: sender sends a clipboard-style `__VELOGRAB_PAIR__` probe
  /// or transfers directly once the receiver verifies the 6-digit PIN!
  static Future<bool> startServer({required String outputDir, required String deviceName}) async {
    try {
      final res = await _channel.invokeMethod<bool>('startServer', {
        'outputDir': outputDir,
        'deviceName': deviceName,
      });
      return res == true;
    } on PlatformException catch (e) {
      throw Exception('Bluetooth server error: ${e.message ?? e.code}');
    }
  }

  static Future<void> stopServer() async {
    try {
      await _channel.invokeMethod<void>('stopServer');
    } catch (_) {}
  }

  static Future<List<VeloShareTransferItem>> sendFiles({
    required RadarDevice target,
    required String senderName,
    required String pin,
    required List<String> filePaths,
  }) async {
    if (target.btAddress == null || target.btAddress!.isEmpty) {
      throw Exception('Invalid Bluetooth device address.');
    }
    try {
      final res = await _channel.invokeMethod<bool>('sendFiles', {
        'address': target.btAddress!,
        'senderName': senderName,
        'senderPlatform': QuickRadarLanService.currentPlatformTag,
        'pin': pin,
        'filePaths': filePaths,
      });
      if (res != true) {
        throw Exception('Bluetooth file transfer did not complete.');
      }
      final items = <VeloShareTransferItem>[];
      for (int i = 0; i < filePaths.length; i++) {
        final f = File(filePaths[i]);
        final sz = await f.exists() ? await f.length() : 0;
        items.add(VeloShareTransferItem(
          id: 'bt_tx_${DateTime.now().millisecondsSinceEpoch}_$i',
          title: p.basename(filePaths[i]),
          kind: 'file',
          direction: 'sent',
          sizeBytes: sz,
          filePath: filePaths[i],
          timestamp: DateTime.now(),
        ));
      }
      return items;
    } on PlatformException catch (e) {
      throw Exception(e.message ?? e.code);
    }
  }

  static Future<VeloShareTransferItem> sendClipboard({
    required RadarDevice target,
    required String senderName,
    required String pin,
    required String text,
  }) async {
    if (target.btAddress == null || target.btAddress!.isEmpty) {
      throw Exception('Invalid Bluetooth device address.');
    }
    try {
      final res = await _channel.invokeMethod<bool>('sendClipboard', {
        'address': target.btAddress!,
        'senderName': senderName,
        'senderPlatform': QuickRadarLanService.currentPlatformTag,
        'pin': pin,
        'text': text,
      });
      if (res != true) {
        throw Exception('Bluetooth clipboard transfer did not complete.');
      }
      return VeloShareTransferItem(
        id: 'bt_clip_tx_${DateTime.now().millisecondsSinceEpoch}',
        title: text.length > 60 ? '${text.substring(0, 60)}...' : text,
        kind: 'clipboard',
        direction: 'sent',
        sizeBytes: utf8.encode(text).length,
        textContent: text,
        timestamp: DateTime.now(),
      );
    } on PlatformException catch (e) {
      throw Exception(e.message ?? e.code);
    }
  }
}
