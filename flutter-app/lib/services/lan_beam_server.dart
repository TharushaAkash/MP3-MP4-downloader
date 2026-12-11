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

class LanIpCandidate {
  final String ip;
  final String interfaceName;
  final bool isDefaultRoute;

  const LanIpCandidate({
    required this.ip,
    required this.interfaceName,
    this.isDefaultRoute = false,
  });
}

/// Temporary local Wi-Fi HTTP file server for zero-data PC -> Phone file transfer.
/// Started on demand when the user clicks "Beam" on a completed download and stopped
/// immediately when the QR dialog closes.
class LanBeamServer {
  static const int preferredPort = 47392;
  static const String firewallRuleName = 'VeloGrab Wi-Fi Beam';

  HttpServer? _server;
  final _statusController = StreamController<LanBeamTransferStatus>.broadcast();
  int _completedCount = 0;

  Stream<LanBeamTransferStatus> get statusStream => _statusController.stream;

  /// Parses `route print -4 0.0.0.0` output on Windows and returns the lowest-metric
  /// active default-gateway Interface IPv4 (e.g., the real Wi-Fi / Phone Hotspot IP),
  /// avoiding VirtualBox (`192.168.56.1`) and Windows Hotspot host-only (`192.168.137.1`) adapters.
  static String? parseWindowsDefaultRouteIp(String routeOutput) {
    final regex = RegExp(
      r'^\s*0\.0\.0\.0\s+0\.0\.0\.0\s+(\d{1,3}(?:\.\d{1,3}){3})\s+(\d{1,3}(?:\.\d{1,3}){3})\s+(\d+)',
      multiLine: true,
    );
    String? bestIp;
    int bestMetric = 1 << 30;
    for (final m in regex.allMatches(routeOutput)) {
      final ifaceIp = m.group(2)!;
      final metric = int.tryParse(m.group(3)!) ?? 99999;
      if (ifaceIp.startsWith('127.') || ifaceIp.startsWith('169.254.')) continue;
      if (metric < bestMetric) {
        bestMetric = metric;
        bestIp = ifaceIp;
      }
    }
    return bestIp;
  }

  /// Parses `route print -4 0.0.0.0` output on Windows and returns the Gateway IPv4
  /// of the lowest-metric default route (on Phone Hotspot, this IS the Phone's IP!).
  static String? parseWindowsDefaultGatewayIp(String routeOutput) {
    final regex = RegExp(
      r'^\s*0\.0\.0\.0\s+0\.0\.0\.0\s+(\d+\.\d+\.\d+\.\d+)\s+(\d+\.\d+\.\d+\.\d+)\s+(\d+)',
      multiLine: true,
    );
    String? bestGateway;
    int bestMetric = 1 << 30;
    for (final m in regex.allMatches(routeOutput)) {
      final gw = m.group(1)!;
      final metric = int.tryParse(m.group(3)!) ?? 99999;
      if (gw.startsWith('127.') || gw.startsWith('169.254.') || gw == '0.0.0.0') continue;
      if (metric < bestMetric) {
        bestMetric = metric;
        bestGateway = gw;
      }
    }
    return bestGateway;
  }

  static Future<String?> detectWindowsDefaultGatewayIp() async {
    if (!Platform.isWindows) return null;
    try {
      final res = await Process.run('route', ['print', '-4', '0.0.0.0'])
          .timeout(const Duration(seconds: 3));
      if (res.exitCode == 0) {
        return parseWindowsDefaultGatewayIp(res.stdout.toString());
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> detectWindowsDefaultRouteIp() async {
    if (!Platform.isWindows) return null;
    try {
      final res = await Process.run('route', ['print', '-4', '0.0.0.0'])
          .timeout(const Duration(seconds: 3));
      if (res.exitCode == 0) {
        return parseWindowsDefaultRouteIp(res.stdout.toString());
      }
    } catch (_) {}
    return null;
  }

  /// Checks whether Windows Defender Firewall has our inbound Allow rule AND has NO
  /// conflicting Inbound Block rule for `media_downloader.exe` (Windows automatically
  /// creates hidden Public-profile Block rules when users dismiss the first firewall popup,
  /// and Block rules always override Allow rules in Windows Firewall!).
  static Future<bool> hasWindowsFirewallRule() async {
    if (!Platform.isWindows) return true;
    try {
      final res = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          r'$hasAllow = (Get-NetFirewallRule -DisplayName "VeloGrab Wi-Fi Beam" -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq "True" -and $_.Action -eq "Allow" }).Count -gt 0; '
          r'$hasBlock = (Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue | Where-Object { $_.Program -like "*media_downloader*" } | Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.Direction -eq "Inbound" -and $_.Action -eq "Block" -and $_.Enabled -eq "True" }).Count -gt 0; '
          r'if ($hasAllow -and -not $hasBlock) { Write-Output "OK" } else { Write-Output "NEEDS_FIX" }',
        ],
      ).timeout(const Duration(seconds: 5));
      return res.exitCode == 0 && res.stdout.toString().trim() == 'OK';
    } catch (_) {
      return false;
    }
  }

  /// Prompts Windows UAC once to:
  /// 1. Remove any hidden Windows Firewall `Inbound Block` rules for `media_downloader.exe`
  ///    (which otherwise override Allow rules on Public/Hotspot Wi-Fi!).
  /// 2. Add clean `Inbound Allow` rules for ports 47392-47393 and the VeloGrab executable
  ///    across Domain, Private, and Public profiles.
  static Future<bool> allowWindowsFirewall() async {
    if (!Platform.isWindows) return true;
    try {
      final exe = Platform.resolvedExecutable;
      final psBody =
          'Get-NetFirewallApplicationFilter -ErrorAction SilentlyContinue | '
          'Where-Object { \$_.Program -like "*media_downloader*" } | '
          'Get-NetFirewallRule -ErrorAction SilentlyContinue | '
          'Where-Object { \$_.Direction -eq "Inbound" -and \$_.Action -eq "Block" } | '
          'Remove-NetFirewallRule -ErrorAction SilentlyContinue; '
          'netsh advfirewall firewall delete rule name="$firewallRuleName" | Out-Null; '
          'netsh advfirewall firewall add rule name="$firewallRuleName" dir=in action=allow protocol=TCP localport=47392-47397 profile=any enable=yes | Out-Null; '
          'netsh advfirewall firewall add rule name="$firewallRuleName" dir=in action=allow protocol=UDP localport=47396 profile=any enable=yes | Out-Null; '
          'netsh advfirewall firewall add rule name="$firewallRuleName" dir=in action=allow program="$exe" profile=any enable=yes | Out-Null';

      // Base64-encode UTF-16LE for PowerShell -EncodedCommand so quotes/newlines never break UAC elevation
      final bytes = <int>[];
      for (final u in psBody.codeUnits) {
        bytes.add(u & 0xFF);
        bytes.add((u >> 8) & 0xFF);
      }
      final encoded = base64Encode(bytes);

      final res = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          'Start-Process powershell -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList \'-NoProfile -NonInteractive -EncodedCommand $encoded\'',
        ],
      ).timeout(const Duration(seconds: 30));
      if (res.exitCode != 0) return false;
      return await hasWindowsFirewallRule();
    } catch (_) {
      return false;
    }
  }

  /// Lists all non-loopback LAN IPv4 adapters sorted best-first (active default-gateway
  /// Wi-Fi / Phone Hotspot IP first, skipping/demoting VirtualBox & virtual host-only adapters).
  static Future<List<LanIpCandidate>> detectAllLocalLanIps() async {
    try {
      final defaultRouteIp = await detectWindowsDefaultRouteIp();
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );

      final scored = <(int score, LanIpCandidate candidate)>[];
      final seen = <String>{};

      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        final isVirtual = name.contains('vethernet') ||
            name.contains('wsl') ||
            name.contains('virtual') ||
            name.contains('vmware') ||
            name.contains('vbox') ||
            name.contains('docker') ||
            name.contains('loopback') ||
            name.contains('bluetooth') ||
            name.contains('tailscale') ||
            name.contains('zerotier') ||
            name.contains('hamachi') ||
            name.contains('radmin') ||
            name.contains('local area connection*') ||
            name.contains('rmnet') ||
            name.contains('ccmni') ||
            name.contains('pdp') ||
            name.contains('tun') ||
            name.contains('dummy');

        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('127.') || ip.startsWith('169.254.') || !seen.add(ip)) continue;

          final isDefault = defaultRouteIp != null && ip == defaultRouteIp;
          int score = 0;
          if (isDefault) score += 250;
          if (!isVirtual) score += 50;
          if (name.contains('wi-fi') ||
              name.contains('wifi') ||
              name.contains('wlan') ||
              name.contains('swlan') ||
              name.contains('softap') ||
              name == 'ap0' ||
              name.startsWith('ap')) {
            score += 35;
          }
          if (name.contains('ethernet')) score += 15;
          if (ip.startsWith('192.168.')) {
            score += 20;
          } else if (ip.startsWith('10.')) {
            score += 18;
          } else if (ip.startsWith('172.')) {
            score += 12;
          }
          // Heavily demote VirtualBox host-only (192.168.56.1), Windows ICS virtual hotspot (192.168.137.1),
          // and generic *.1 host-only adapters when they aren't the active default route.
          if (!isDefault) {
            if (ip == '192.168.56.1') score -= 120;
            if (ip == '192.168.137.1') score -= 60;
            if (ip.endsWith('.1')) score -= 35;
          }

          scored.add((
            score,
            LanIpCandidate(
              ip: ip,
              interfaceName: iface.name,
              isDefaultRoute: isDefault,
            ),
          ));
        }
      }

      if (scored.isEmpty) return const [];
      scored.sort((a, b) => b.$1.compareTo(a.$1));
      return scored.map((e) => e.$2).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Picks the single best non-loopback LAN IPv4 address (preferring active default-route Wi-Fi).
  static Future<String?> detectLocalLanIp() async {
    final all = await detectAllLocalLanIps();
    return all.isNotEmpty ? all.first.ip : null;
  }

  static String _randomToken() {
    final rng = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(14, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  /// Starts serving [filePath] on the local LAN and returns the full scannable Beam URL
  /// plus all available LAN adapter IPs so the UI can switch adapters live if needed.
  Future<({
    String beamUrl,
    String ip,
    int port,
    String fileName,
    int fileSize,
    String fileRoute,
    List<LanIpCandidate> candidates,
  })> startForFile(
    String filePath,
  ) async {
    await stop();

    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('File not found on disk: $filePath');
    }

    final candidates = await detectAllLocalLanIps();
    if (candidates.isEmpty) {
      throw Exception('No active Wi-Fi or local network IP detected. Connect your PC to Wi-Fi first.');
    }
    final ip = candidates.first.ip;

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

    final beamUrl = buildBeamUrl(ip: ip, port: server.port, fileRoute: fileRoute, fileName: fileName, fileSize: fileSize);
    return (
      beamUrl: beamUrl,
      ip: ip,
      port: server.port,
      fileName: fileName,
      fileSize: fileSize,
      fileRoute: fileRoute,
      candidates: candidates,
    );
  }

  static String buildBeamUrl({
    required String ip,
    required int port,
    required String fileRoute,
    required String fileName,
    required int fileSize,
  }) {
    final encodedName = Uri.encodeQueryComponent(fileName);
    return 'http://$ip:$port$fileRoute?velograb_beam=1&name=$encodedName&size=$fileSize';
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

class LanBeamReceivedFile {
  final String filePath;
  final String fileName;
  final int fileSize;

  const LanBeamReceivedFile({
    required this.filePath,
    required this.fileName,
    required this.fileSize,
  });
}

/// Temporary local Wi-Fi HTTP receiver server for Phone -> PC (or Phone -> Phone) file transfer.
/// Displays a scannable `velograb_push=1` QR code; when Android VeloGrab scans it (or any phone
/// opens it in a browser), the file streams directly into [outputDir] over local Wi-Fi (0 internet data).
class LanBeamReceiverServer {
  static const int preferredPort = 47393;

  HttpServer? _server;
  final _statusController = StreamController<LanBeamTransferStatus>.broadcast();
  final _receivedController = StreamController<LanBeamReceivedFile>.broadcast();
  int _completedCount = 0;

  Stream<LanBeamTransferStatus> get statusStream => _statusController.stream;
  Stream<LanBeamReceivedFile> get receivedStream => _receivedController.stream;

  static String _randomToken() {
    final rng = Random.secure();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    return List.generate(14, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  static String _safeName(String raw) {
    final base = p.basename(raw.trim());
    // Strip characters illegal on Windows filenames and trailing dots/spaces
    var cleaned = base
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
        .replaceAll(RegExp(r'[\s.]+$'), '')
        .trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'VeloGrab_Beam_${DateTime.now().millisecondsSinceEpoch}.mp4';
    }
    return cleaned;
  }

  static File _resolveUniqueOutputFile(String outputDir, String safeFileName) {
    var candidate = File(p.join(outputDir, safeFileName));
    if (!candidate.existsSync()) return candidate;
    final ext = p.extension(safeFileName);
    final stem = p.basenameWithoutExtension(safeFileName);
    for (int i = 1; i <= 999; i++) {
      candidate = File(p.join(outputDir, '$stem ($i)$ext'));
      if (!candidate.existsSync()) return candidate;
    }
    return File(p.join(outputDir, '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext'));
  }

  static const Set<String> _audioExts = {
    '.mp3',
    '.m4a',
    '.wav',
    '.flac',
    '.aac',
    '.opus',
    '.ogg',
    '.wma',
  };

  Future<({
    String pushUrl,
    String ip,
    int port,
    String pushRoute,
    List<LanIpCandidate> candidates,
  })> start({
    required String outputDir,
    bool categorizeMedia = false,
    Future<void> Function(LanBeamReceivedFile received)? onFileReceived,
  }) async {
    await stop();

    final dir = Directory(outputDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final candidates = await LanBeamServer.detectAllLocalLanIps();
    if (candidates.isEmpty) {
      throw Exception('No active Wi-Fi or local network IP detected. Connect your PC to Wi-Fi first.');
    }
    final ip = candidates.first.ip;

    final token = _randomToken();
    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    } catch (_) {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = server;
    _completedCount = 0;

    final pushRoute = '/push/$token';

    server.listen((HttpRequest req) async {
      req.response.headers
        ..set('Access-Control-Allow-Origin', '*')
        ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
        ..set('Access-Control-Allow-Headers', 'Content-Type, X-File-Name')
        ..set('Cache-Control', 'no-store');

      if (req.method == 'OPTIONS') {
        req.response.statusCode = HttpStatus.noContent;
        await req.response.close();
        return;
      }

      // Friendly mini browser uploader so even a standard phone camera can send files to PC!
      if (req.uri.path == pushRoute && req.method == 'GET') {
        req.response.headers.contentType = ContentType.html;
        req.response.write(_buildMiniWebUploaderHtml(pushRoute));
        await req.response.close();
        return;
      }

      // Direct binary stream upload from VeloGrab Mobile (or mini web uploader)
      if (req.uri.path == pushRoute && req.method == 'POST') {
        IOSink? sink;
        File? outFile;
        try {
          // queryParameters['name'] is already URL-decoded by Uri; only decode the raw header fallback.
          String rawName = req.uri.queryParameters['name'] ?? '';
          if (rawName.trim().isEmpty) {
            final headerName = req.headers.value('x-file-name') ?? '';
            if (headerName.isNotEmpty) {
              try {
                rawName = Uri.decodeComponent(headerName);
              } catch (_) {
                rawName = headerName;
              }
            }
          }
          if (rawName.trim().isEmpty) {
            rawName = 'VeloGrab_Beam_${DateTime.now().millisecondsSinceEpoch}.mp4';
          }
          final safeFileName = _safeName(rawName);
          final expectedSize = int.tryParse(req.uri.queryParameters['size'] ?? '') ??
              (req.contentLength > 0 ? req.contentLength : 0);

          String targetDir = outputDir;
          if (categorizeMedia) {
            final extLower = p.extension(safeFileName).toLowerCase();
            final sub = _audioExts.contains(extLower) ? 'Audio' : 'Video';
            if (p.basename(outputDir).toLowerCase() != sub.toLowerCase()) {
              targetDir = p.join(outputDir, sub);
            }
            final subDir = Directory(targetDir);
            if (!await subDir.exists()) {
              await subDir.create(recursive: true);
            }
          }

          outFile = _resolveUniqueOutputFile(targetDir, safeFileName);
          sink = outFile.openWrite();

          int received = 0;
          int lastEmitMs = 0;
          _emitStatus(LanBeamTransferStatus(
            active: true,
            bytesSent: 0,
            totalBytes: expectedSize,
            completedCount: _completedCount,
          ));

          await for (final chunk in req) {
            sink.add(chunk);
            received += chunk.length;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastEmitMs >= 150) {
              lastEmitMs = now;
              _emitStatus(LanBeamTransferStatus(
                active: true,
                bytesSent: received,
                totalBytes: expectedSize > 0 ? expectedSize : received,
                completedCount: _completedCount,
              ));
            }
          }

          await sink.flush();
          await sink.close();
          sink = null;

          final savedSize = await outFile.length();
          final finalFileName = p.basename(outFile.path);
          _completedCount++;
          final fileRecord = LanBeamReceivedFile(
            filePath: outFile.path,
            fileName: finalFileName,
            fileSize: savedSize,
          );
          _emitStatus(LanBeamTransferStatus(
            active: false,
            bytesSent: savedSize,
            totalBytes: savedSize,
            completedCount: _completedCount,
          ));
          if (!_receivedController.isClosed) {
            _receivedController.add(fileRecord);
          }

          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'ok': true,
            'fileName': finalFileName,
            'fileSize': savedSize,
          }));
          await req.response.close();

          if (onFileReceived != null) {
            try {
              await onFileReceived(fileRecord);
            } catch (_) {}
          }
        } catch (e) {
          try {
            await sink?.close();
          } catch (_) {}
          try {
            if (outFile != null && await outFile.exists()) await outFile.delete();
          } catch (_) {}
          _emitStatus(LanBeamTransferStatus(
            active: false,
            bytesSent: 0,
            totalBytes: 0,
            completedCount: _completedCount,
          ));
          req.response.statusCode = HttpStatus.internalServerError;
          req.response.write(jsonEncode({'ok': false, 'error': e.toString()}));
          await req.response.close();
        }
        return;
      }

      req.response.statusCode = HttpStatus.notFound;
      req.response.write('VeloGrab Wi-Fi Beam Receiver: Link expired or invalid.');
      await req.response.close();
    });

    final pushUrl = buildPushUrl(ip: ip, port: server.port, pushRoute: pushRoute);
    return (
      pushUrl: pushUrl,
      ip: ip,
      port: server.port,
      pushRoute: pushRoute,
      candidates: candidates,
    );
  }

  static String buildPushUrl({
    required String ip,
    required int port,
    required String pushRoute,
  }) =>
      'http://$ip:$port$pushRoute?velograb_push=1';

  static String _buildMiniWebUploaderHtml(String pushRoute) => '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>VeloGrab — Send File to PC</title>
  <style>
    body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#050814;color:#f8fafc;font-family:-apple-system,Segoe UI,Roboto,sans-serif;padding:20px;box-sizing:border-box}
    .card{max-width:400px;width:100%;background:#0e1529;border:1px solid rgba(56,189,248,.35);border-radius:22px;padding:24px;text-align:center;box-shadow:0 20px 40px rgba(0,0,0,.45)}
    h1{margin:0 0 6px;font-size:20px;background:linear-gradient(90deg,#fff,#38bdf8);-webkit-background-clip:text;-webkit-text-fill-color:transparent}
    p{margin:0 0 18px;font-size:13px;color:#94a3b8}
    input[type=file]{display:block;width:100%;margin-bottom:14px;padding:12px;background:#070c1a;border:1px dashed rgba(56,189,248,.45);border-radius:14px;color:#cbd5e1;box-sizing:border-box}
    button{width:100%;border:none;border-radius:14px;padding:13px;font-size:15px;font-weight:800;color:#fff;background:linear-gradient(135deg,#06b6d4,#6366f1);cursor:pointer}
    button:disabled{opacity:.5}
    .bar{height:8px;border-radius:99px;background:rgba(255,255,255,.1);margin-top:16px;overflow:hidden;display:none}
    .fill{height:100%;width:0%;background:linear-gradient(90deg,#06b6d4,#10b981);transition:width .12s}
    #msg{margin-top:12px;font-size:13px;font-weight:700;color:#38bdf8}
  </style>
</head>
<body>
  <div class="card">
    <h1>VeloGrab Wi-Fi Beam</h1>
    <p>Send any video, audio, or file directly to your PC over local Wi-Fi (Zero data).</p>
    <input id="fileInput" type="file" />
    <button id="sendBtn">Send to PC</button>
    <div id="bar" class="bar"><div id="fill" class="fill"></div></div>
    <div id="msg"></div>
  </div>
  <script>
    const btn=document.getElementById('sendBtn'), inp=document.getElementById('fileInput'), bar=document.getElementById('bar'), fill=document.getElementById('fill'), msg=document.getElementById('msg');
    btn.onclick=()=>{
      const f=inp.files&&inp.files[0];
      if(!f){msg.textContent='Choose a file first.';return;}
      btn.disabled=true; bar.style.display='block'; fill.style.width='0%'; msg.textContent='Sending '+f.name+'...';
      const xhr=new XMLHttpRequest();
      xhr.open('POST','$pushRoute?name='+encodeURIComponent(f.name)+'&size='+f.size,true);
      xhr.upload.onprogress=(e)=>{if(e.lengthComputable){const p=Math.round((e.loaded/e.total)*100);fill.style.width=p+'%';msg.textContent='Sending '+p+'%...';}};
      xhr.onload=()=>{btn.disabled=false;if(xhr.status>=200&&xhr.status<300){fill.style.width='100%';msg.style.color='#34d399';msg.textContent='Sent to PC successfully!';}else{msg.style.color='#fda4af';msg.textContent='Transfer failed ('+xhr.status+')';}};
      xhr.onerror=()=>{btn.disabled=false;msg.style.color='#fda4af';msg.textContent='Connection lost. Keep PC dialog open.';};
      xhr.send(f);
    };
  </script>
</body>
</html>
''';

  void _emitStatus(LanBeamTransferStatus status) {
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
    _receivedController.close();
  }
}
