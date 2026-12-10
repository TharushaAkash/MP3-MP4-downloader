import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;

class LanBeamTransferStatus {
  final bool active;
  final int bytesSent;
  final int totalBytes;
  final int completedCount;

  const LanBeamTransferStatus({
    required this.active,
    required this.bytesSent,
    required this.totalBytes,
    required this.completedCount,
  });

  double get progress => totalBytes > 0 ? ((bytesSent / totalBytes) * 100.0).clamp(0.0, 100.0) : 0.0;
}

/// Temporary local Wi-Fi HTTP file server for zero-data PC -> Phone file transfer.
/// Started on demand when the user clicks "Beam" on a completed download and stopped
/// immediately when the QR dialog closes.
class LanBeamServer {
  static const int preferredPort = 47392;

  HttpServer? _server;
  final _statusController = StreamController<LanBeamTransferStatus>.broadcast();
  int _completedCount = 0;

  Stream<LanBeamTransferStatus> get statusStream => _statusController.stream;

  /// Picks the best non-loopback LAN IPv4 address (preferring Wi-Fi / 192.168.x.x).
  static Future<String?> detectLocalLanIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );

      final candidates = <(int score, String ip)>[];
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        // Skip common virtual/tunnel adapters when a real LAN/Wi-Fi adapter exists
        final isVirtual = name.contains('vethernet') ||
            name.contains('wsl') ||
            name.contains('virtual') ||
            name.contains('vmware') ||
            name.contains('vbox') ||
            name.contains('docker') ||
            name.contains('loopback') ||
            name.contains('bluetooth') ||
            name.contains('tailscale');

        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('127.') || ip.startsWith('169.254.')) continue;
          int score = 0;
          if (!isVirtual) score += 50;
          if (name.contains('wi-fi') || name.contains('wifi') || name.contains('wlan')) score += 30;
          if (name.contains('ethernet')) score += 20;
          if (ip.startsWith('192.168.')) {
            score += 25;
          } else if (ip.startsWith('10.')) {
            score += 15;
          } else if (ip.startsWith('172.')) {
            score += 10;
          }
          candidates.add((score, ip));
        }
      }

      if (candidates.isEmpty) return null;
      candidates.sort((a, b) => b.$1.compareTo(a.$1));
      return candidates.first.$2;
    } catch (_) {
      return null;
    }
  }

  static String _randomToken() {
    final rng = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(14, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  /// Starts serving [filePath] on the local LAN and returns the full scannable Beam URL.
  Future<({String beamUrl, String ip, int port, String fileName, int fileSize})> startForFile(
    String filePath,
  ) async {
    await stop();

    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('File not found on disk: $filePath');
    }

    final ip = await detectLocalLanIp();
    if (ip == null) {
      throw Exception('No active Wi-Fi or local network IP detected. Connect your PC to Wi-Fi first.');
    }

    final fileName = p.basename(filePath);
    final fileSize = await file.length();
    final token = _randomToken();

    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    } catch (_) {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = server;
    _completedCount = 0;

    final fileRoute = '/file/$token';
    final infoRoute = '/info/$token';

    server.listen((HttpRequest req) async {
      req.response.headers
        ..set('Access-Control-Allow-Origin', '*')
        ..set('Cache-Control', 'no-store');

      if (req.uri.path == infoRoute) {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'app': 'VeloGrab',
          'fileName': fileName,
          'size': fileSize,
          'ext': p.extension(fileName).replaceFirst('.', ''),
        }));
        await req.response.close();
        return;
      }

      if (req.uri.path == fileRoute) {
        try {
          final safeAscii = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_');
          final encodedName = Uri.encodeComponent(fileName);
          req.response.headers
            ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream')
            ..set(HttpHeaders.contentLengthHeader, fileSize.toString())
            ..set(HttpHeaders.acceptRangesHeader, 'bytes')
            ..set(
              'Content-Disposition',
              'attachment; filename="$safeAscii"; filename*=UTF-8\'\'$encodedName',
            );

          int sent = 0;
          int lastEmitMs = 0;
          _emit(LanBeamTransferStatus(
            active: true,
            bytesSent: 0,
            totalBytes: fileSize,
            completedCount: _completedCount,
          ));

          await for (final chunk in file.openRead()) {
            req.response.add(chunk);
            sent += chunk.length;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastEmitMs >= 150) {
              lastEmitMs = now;
              _emit(LanBeamTransferStatus(
                active: true,
                bytesSent: sent,
                totalBytes: fileSize,
                completedCount: _completedCount,
              ));
            }
          }

          await req.response.flush();
          await req.response.close();
          _completedCount++;
          _emit(LanBeamTransferStatus(
            active: false,
            bytesSent: fileSize,
            totalBytes: fileSize,
            completedCount: _completedCount,
          ));
        } catch (_) {
          try {
            await req.response.close();
          } catch (_) {}
          _emit(LanBeamTransferStatus(
            active: false,
            bytesSent: 0,
            totalBytes: fileSize,
            completedCount: _completedCount,
          ));
        }
        return;
      }

      req.response.statusCode = HttpStatus.notFound;
      req.response.write('VeloGrab Wi-Fi Beam: Link expired or invalid.');
      await req.response.close();
    });

    final encodedName = Uri.encodeQueryComponent(fileName);
    final beamUrl = 'http://$ip:${server.port}$fileRoute?velograb_beam=1&name=$encodedName&size=$fileSize';
    return (
      beamUrl: beamUrl,
      ip: ip,
      port: server.port,
      fileName: fileName,
      fileSize: fileSize,
    );
  }

  void _emit(LanBeamTransferStatus status) {
    if (!_statusController.isClosed) {
      _statusController.add(status);
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    try {
      await s?.close(force: true);
    } catch (_) {}
  }

  void dispose() {
    unawaited(stop());
    _statusController.close();
  }
}
