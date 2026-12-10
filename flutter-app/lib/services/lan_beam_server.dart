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
        // Skip common virtual/tunnel/cellular interfaces when a real LAN/Wi-Fi adapter exists
        final isVirtual = name.contains('vethernet') ||
            name.contains('wsl') ||
            name.contains('virtual') ||
            name.contains('vmware') ||
            name.contains('vbox') ||
            name.contains('docker') ||
            name.contains('loopback') ||
            name.contains('bluetooth') ||
            name.contains('tailscale') ||
            name.contains('rmnet') ||
            name.contains('ccmni') ||
            name.contains('pdp') ||
            name.contains('tun') ||
            name.contains('dummy');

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
    final cleaned = base.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_').trim();
    return cleaned.isNotEmpty ? cleaned : 'VeloGrab_Beam_${DateTime.now().millisecondsSinceEpoch}.mp4';
  }

  Future<({String pushUrl, String ip, int port})> start({
    required String outputDir,
    Future<void> Function(LanBeamReceivedFile received)? onFileReceived,
  }) async {
    await stop();

    final dir = Directory(outputDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final ip = await LanBeamServer.detectLocalLanIp();
    if (ip == null) {
      throw Exception('No active Wi-Fi or local network IP detected. Connect your PC to Wi-Fi first.');
    }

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
          final rawName = req.uri.queryParameters['name'] ??
              req.headers.value('x-file-name') ??
              'VeloGrab_Beam_${DateTime.now().millisecondsSinceEpoch}.mp4';
          final safeFileName = _safeName(Uri.decodeComponent(rawName));
          final expectedSize = int.tryParse(req.uri.queryParameters['size'] ?? '') ??
              (req.contentLength > 0 ? req.contentLength : 0);

          outFile = File(p.join(outputDir, safeFileName));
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
          _completedCount++;
          final fileRecord = LanBeamReceivedFile(
            filePath: outFile.path,
            fileName: safeFileName,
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
          if (onFileReceived != null) {
            await onFileReceived(fileRecord);
          }

          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'ok': true,
            'fileName': safeFileName,
            'fileSize': savedSize,
          }));
          await req.response.close();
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

    final pushUrl = 'http://$ip:${server.port}$pushRoute?velograb_push=1';
    return (pushUrl: pushUrl, ip: ip, port: server.port);
  }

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
