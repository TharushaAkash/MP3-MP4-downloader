import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'desktop_bridge.dart';
import 'format_parser.dart';
import 'lan_beam_server.dart';
import 'sha256_hasher.dart';

class VeloShareTransferItem {
  final String id;
  final String direction; // 'sent' or 'received'
  final String kind; // 'file' or 'clipboard'
  final String title;
  final String? filePath;
  final String? textContent;
  final int sizeBytes;
  final String? sha256;
  final DateTime timestamp;

  const VeloShareTransferItem({
    required this.id,
    required this.direction,
    required this.kind,
    required this.title,
    this.filePath,
    this.textContent,
    this.sizeBytes = 0,
    this.sha256,
    required this.timestamp,
  });

  bool get isVerified => sha256 != null && sha256!.length == 64;
}

class VeloShareProgress {
  final bool active;
  final String label;
  final int currentFileIndex;
  final int totalFiles;
  final int bytesTransferred;
  final int totalBytes;
  final String speedText;
  final String etaText;
  final int completedSessions;

  const VeloShareProgress({
    required this.active,
    this.label = '',
    this.currentFileIndex = 0,
    this.totalFiles = 1,
    this.bytesTransferred = 0,
    this.totalBytes = 0,
    this.speedText = '',
    this.etaText = '',
    this.completedSessions = 0,
  });

  double get progress =>
      totalBytes > 0 ? ((bytesTransferred / totalBytes) * 100.0).clamp(0.0, 100.0) : 0.0;
}

class _StagedShareFile {
  final String path;
  final String name;
  final int size;

  const _StagedShareFile({required this.path, required this.name, required this.size});
}

String _formatSpeed(double bytesPerSec) {
  if (bytesPerSec >= 1024 * 1024) {
    return '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSec >= 1024) {
    return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
  }
  return '${bytesPerSec.round()} B/s';
}

String _randomHex(int byteLen) {
  final rng = Random.secure();
  return List.generate(byteLen, (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

String _safeShareFileName(String raw) {
  final base = p.basename(raw.trim());
  final cleaned = base
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .replaceAll(RegExp(r'[\s.]+$'), '')
      .trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return 'VeloShare_${DateTime.now().millisecondsSinceEpoch}.bin';
  }
  return cleaned;
}

File _uniqueShareOutputFile(String outputDir, String safeFileName) {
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

/// High-speed, token-authenticated local Wi-Fi sender for VeloShare.
/// Supports sending 1..N device files OR clipboard text in a single QR scan,
/// using 512 KB zero-buffer streaming chunks (`bufferOutput = false`) and a 10-min auto-expire timer.
class VeloShareSenderServer {
  static const int preferredPort = 47394;
  static const int streamChunkSize = 512 * 1024; // 512 KB for peak LAN throughput
  static const Duration idleAutoExpire = Duration(minutes: 10);

  HttpServer? _server;
  Timer? _expireTimer;
  final _progressController = StreamController<VeloShareProgress>.broadcast();
  int _completedCount = 0;

  Stream<VeloShareProgress> get progressStream => _progressController.stream;

  void _touchIdleTimer() {
    _expireTimer?.cancel();
    _expireTimer = Timer(idleAutoExpire, () => unawaited(stop()));
  }

  Future<({
    String qrUrl,
    String ip,
    int port,
    String route,
    String sessionKey,
    String mode,
    List<LanIpCandidate> candidates,
  })> start({
    List<String> filePaths = const [],
    String? clipboardText,
  }) async {
    await stop();

    final staged = <_StagedShareFile>[];
    for (final fp in filePaths) {
      final f = File(fp);
      if (await f.exists()) {
        staged.add(_StagedShareFile(
          path: fp,
          name: p.basename(fp),
          size: await f.length(),
        ));
      }
    }

    final cleanText = clipboardText?.trim() ?? '';
    if (staged.isEmpty && cleanText.isEmpty) {
      throw Exception('Select at least one file or enter clipboard text to share.');
    }

    final candidates = await LanBeamServer.detectAllLocalLanIps();
    if (candidates.isEmpty) {
      throw Exception('No active Wi-Fi or local network IP detected.');
    }
    final ip = candidates.first.ip;

    final token = _randomHex(16); // 128-bit route token
    final sessionKey = _randomHex(6); // 48-bit verification key in QR/header
    final mode = staged.isNotEmpty ? 'send' : 'clip';
    final route = '/vshare/$token';

    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    } catch (_) {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = server;
    _completedCount = 0;
    _touchIdleTimer();

    server.listen((HttpRequest req) async {
      _touchIdleTimer();
      req.response.headers
        ..set('Cache-Control', 'no-store')
        ..set('X-Content-Type-Options', 'nosniff');

      final suppliedKey =
          (req.headers.value('x-veloshare-key') ?? req.uri.queryParameters['k'] ?? '').trim();
      final keyValid = DesktopBridge.constantTimeEquals(suppliedKey, sessionKey);
      if (!keyValid) {
        req.response.statusCode = HttpStatus.unauthorized;
        req.response.write('Unauthorized VeloShare session.');
        await req.response.close();
        return;
      }

      // 1. Friendly built-in dark web page if scanned by a standard phone camera/browser
      if (req.uri.path == route && req.method == 'GET') {
        req.response.headers.contentType = ContentType.html;
        req.response.write(_buildWebSharePage(route, sessionKey, staged, cleanText));
        await req.response.close();
        return;
      }

      // 2. JSON manifest for VeloGrab apps (1-scan multi-file or clipboard fetch)
      if (req.uri.path == '$route/manifest' && req.method == 'GET') {
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({
          'ok': true,
          'mode': mode,
          'clipboardText': cleanText,
          'files': [
            for (int i = 0; i < staged.length; i++)
              {
                'index': i,
                'name': staged[i].name,
                'size': staged[i].size,
              },
          ],
        }));
        await req.response.close();
        if (mode == 'clip') {
          _completedCount++;
          _emit(VeloShareProgress(
            active: false,
            label: 'Clipboard text shared!',
            bytesTransferred: utf8.encode(cleanText).length,
            totalBytes: utf8.encode(cleanText).length,
            completedSessions: _completedCount,
          ));
        }
        return;
      }

      // 3. High-speed 512 KB zero-buffer binary file stream by whitelisted index only
      final filePrefix = '$route/file/';
      if (req.uri.path.startsWith(filePrefix) && req.method == 'GET') {
        final idx = int.tryParse(req.uri.path.substring(filePrefix.length));
        if (idx == null || idx < 0 || idx >= staged.length) {
          req.response.statusCode = HttpStatus.notFound;
          await req.response.close();
          return;
        }
        final target = staged[idx];
        RandomAccessFile? raf;
        try {
          final safeAscii = target.name.replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_');
          final encodedName = Uri.encodeComponent(target.name);
          final fileSha = await Sha256Hasher.hashFileAsync(target.path) ?? '';

          int startOffset = 0;
          final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
          if (rangeHeader != null) {
            final m = RegExp(r'^bytes=(\d+)-').firstMatch(rangeHeader.trim());
            if (m != null) {
              final parsed = int.tryParse(m.group(1)!) ?? 0;
              if (parsed > 0 && parsed < target.size) {
                startOffset = parsed;
              }
            }
          }

          final remaining = target.size - startOffset;
          req.response.bufferOutput = false;
          if (startOffset > 0) {
            req.response.statusCode = HttpStatus.partialContent;
            req.response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $startOffset-${target.size - 1}/${target.size}',
            );
          }
          req.response.headers
            ..set(HttpHeaders.acceptRangesHeader, 'bytes')
            ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream')
            ..set(HttpHeaders.contentLengthHeader, remaining.toString())
            ..set('X-VeloShare-Sha256', fileSha)
            ..set(
              'Content-Disposition',
              'attachment; filename="$safeAscii"; filename*=UTF-8\'\'$encodedName',
            );

          raf = await File(target.path).open(mode: FileMode.read);
          if (startOffset > 0) {
            await raf.setPosition(startOffset);
          }
          final chunkBuf = Uint8List(streamChunkSize);
          int sent = startOffset;
          int lastEmitMs = 0;
          final startedAt = DateTime.now();

          _emit(VeloShareProgress(
            active: true,
            label: startOffset > 0 ? 'Resuming ${target.name}...' : target.name,
            currentFileIndex: idx + 1,
            totalFiles: staged.length,
            bytesTransferred: startOffset,
            totalBytes: target.size,
            completedSessions: _completedCount,
          ));

          while (true) {
            final read = await raf.readInto(chunkBuf);
            if (read <= 0) break;
            req.response.add(read == chunkBuf.length
                ? Uint8List.fromList(chunkBuf)
                : Uint8List.sublistView(Uint8List.fromList(chunkBuf.sublist(0, read))));
            sent += read;
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (nowMs - lastEmitMs >= 150) {
              lastEmitMs = nowMs;
              final sec = DateTime.now().difference(startedAt).inMilliseconds / 1000.0;
              final bps = sec > 0.05 ? sent / sec : 0.0;
              final etaSec = bps > 0 && target.size > sent ? ((target.size - sent) / bps).round() : 0;
              _emit(VeloShareProgress(
                active: true,
                label: target.name,
                currentFileIndex: idx + 1,
                totalFiles: staged.length,
                bytesTransferred: sent,
                totalBytes: target.size,
                speedText: _formatSpeed(bps),
                etaText: etaSec > 0 ? formatDuration(etaSec) : '',
                completedSessions: _completedCount,
              ));
            }
          }

          await req.response.flush();
          await req.response.close();
          if (idx == staged.length - 1) {
            _completedCount++;
          }
          _emit(VeloShareProgress(
            active: false,
            label: target.name,
            currentFileIndex: idx + 1,
            totalFiles: staged.length,
            bytesTransferred: target.size,
            totalBytes: target.size,
            completedSessions: _completedCount,
          ));
        } catch (_) {
          try {
            await req.response.close();
          } catch (_) {}
          _emit(VeloShareProgress(active: false, completedSessions: _completedCount));
        } finally {
          try {
            await raf?.close();
          } catch (_) {}
        }
        return;
      }

      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    });

    final qrUrl = buildQrUrl(
      ip: ip,
      port: server.port,
      route: route,
      mode: mode,
      sessionKey: sessionKey,
    );
    return (
      qrUrl: qrUrl,
      ip: ip,
      port: server.port,
      route: route,
      sessionKey: sessionKey,
      mode: mode,
      candidates: candidates,
    );
  }

  static String buildQrUrl({
    required String ip,
    required int port,
    required String route,
    required String mode,
    required String sessionKey,
  }) =>
      'http://$ip:$port$route?veloshare=$mode&k=$sessionKey';

  static String _escapeHtml(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String _buildWebSharePage(
    String route,
    String key,
    List<_StagedShareFile> files,
    String clipText,
  ) {
    final fileLinks = files.asMap().entries.map((e) {
      final idx = e.key;
      final f = e.value;
      return '<a class="item" href="$route/file/$idx?k=$key"><span>${_escapeHtml(f.name)}</span><small>${formatFileSize(f.size)}</small></a>';
    }).join('');
    final clipBlock = clipText.isNotEmpty
        ? '<textarea id="clip" readonly>${_escapeHtml(clipText)}</textarea><button onclick="navigator.clipboard.writeText(document.getElementById(\'clip\').value);this.textContent=\'Copied ✓\'">Copy Shared Text</button>'
        : '';
    return '''<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>VeloShare</title>
<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#050814;color:#f8fafc;font-family:-apple-system,Segoe UI,sans-serif;padding:18px;box-sizing:border-box}
.card{max-width:420px;width:100%;background:#0e1529;border:1px solid rgba(56,189,248,.35);border-radius:22px;padding:22px}
h1{margin:0 0 6px;font-size:20px;color:#38bdf8}p{margin:0 0 14px;font-size:12.5px;color:#94a3b8}
.item{display:flex;justify-content:space-between;align-items:center;gap:10px;padding:12px;margin-bottom:8px;background:#070c1a;border:1px solid rgba(255,255,255,.1);border-radius:12px;color:#fff;text-decoration:none;font-weight:700;font-size:13px}
.item small{color:#38bdf8;white-space:nowrap}
textarea{width:100%;min-height:110px;background:#070c1a;color:#e2e8f0;border:1px solid rgba(56,189,248,.3);border-radius:12px;padding:10px;box-sizing:border-box;margin-bottom:10px;font-family:inherit}
button{width:100%;border:none;border-radius:12px;padding:12px;font-weight:800;font-size:14px;color:#fff;background:linear-gradient(135deg,#06b6d4,#6366f1);cursor:pointer}</style></head>
<body><div class="card"><h1>VeloShare</h1><p>Direct local Wi-Fi transfer (Zero internet data)</p>$fileLinks$clipBlock</div></body></html>''';
  }

  void _emit(VeloShareProgress p) {
    if (!_progressController.isClosed) _progressController.add(p);
  }

  Future<void> stop() async {
    _expireTimer?.cancel();
    _expireTimer = null;
    final s = _server;
    _server = null;
    try {
      await s?.close(force: true);
    } catch (_) {}
  }

  void dispose() {
    unawaited(stop());
    _progressController.close();
  }
}

/// High-speed, token-authenticated local Wi-Fi receiver for VeloShare.
/// Accepts multi-file binary pushes AND instant clipboard text pushes (Phone -> PC or PC -> Phone),
/// auto-computes SHA-256 verification on every received file, and auto-expires after 10 min idle.
class VeloShareReceiverServer {
  static const int preferredPort = 47395;
  static const int maxClipboardBytes = 256 * 1024; // 256 KB text cap
  static const Duration idleAutoExpire = Duration(minutes: 10);

  HttpServer? _server;
  Timer? _expireTimer;
  final _progressController = StreamController<VeloShareProgress>.broadcast();
  int _completedCount = 0;

  Stream<VeloShareProgress> get progressStream => _progressController.stream;

  void _touchIdleTimer() {
    _expireTimer?.cancel();
    _expireTimer = Timer(idleAutoExpire, () => unawaited(stop()));
  }

  Future<({
    String qrUrl,
    String ip,
    int port,
    String route,
    String sessionKey,
    List<LanIpCandidate> candidates,
  })> start({
    required String outputDir,
    Future<void> Function(VeloShareTransferItem item)? onItemReceived,
  }) async {
    await stop();

    final dir = Directory(outputDir);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final candidates = await LanBeamServer.detectAllLocalLanIps();
    if (candidates.isEmpty) {
      throw Exception('No active Wi-Fi or local network IP detected.');
    }
    final ip = candidates.first.ip;

    final token = _randomHex(16);
    final sessionKey = _randomHex(6);
    final route = '/vshare-rx/$token';

    HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    } catch (_) {
      server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = server;
    _completedCount = 0;
    _touchIdleTimer();

    server.listen((HttpRequest req) async {
      _touchIdleTimer();
      req.response.headers
        ..set('Cache-Control', 'no-store')
        ..set('X-Content-Type-Options', 'nosniff');

      final suppliedKey =
          (req.headers.value('x-veloshare-key') ?? req.uri.queryParameters['k'] ?? '').trim();
      if (!DesktopBridge.constantTimeEquals(suppliedKey, sessionKey)) {
        req.response.statusCode = HttpStatus.unauthorized;
        req.response.write(jsonEncode({'ok': false, 'error': 'Unauthorized session'}));
        await req.response.close();
        return;
      }

      // 1. Mini web uploader (multi-file + clipboard text) for standard phone cameras
      if (req.uri.path == route && req.method == 'GET') {
        req.response.headers.contentType = ContentType.html;
        req.response.write(_buildWebReceiverPage(route, sessionKey));
        await req.response.close();
        return;
      }

      // 2. Receive Clipboard / Text Push
      if (req.uri.path == '$route/clipboard' && req.method == 'POST') {
        try {
          final builder = BytesBuilder(copy: false);
          int total = 0;
          await for (final chunk in req) {
            total += chunk.length;
            if (total > maxClipboardBytes) {
              req.response.statusCode = HttpStatus.requestEntityTooLarge;
              await req.response.close();
              return;
            }
            builder.add(chunk);
          }
          final decoded = jsonDecode(utf8.decode(builder.takeBytes()));
          final text = (decoded is Map ? decoded['text']?.toString() : null) ?? '';
          if (text.trim().isEmpty) {
            req.response.statusCode = HttpStatus.badRequest;
            await req.response.close();
            return;
          }
          _completedCount++;
          final item = VeloShareTransferItem(
            id: 'vs_clip_${DateTime.now().millisecondsSinceEpoch}',
            direction: 'received',
            kind: 'clipboard',
            title: text.trim().split('\n').first,
            textContent: text,
            sizeBytes: utf8.encode(text).length,
            timestamp: DateTime.now(),
          );
          _emit(VeloShareProgress(
            active: false,
            label: 'Clipboard text received!',
            completedSessions: _completedCount,
          ));
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'ok': true}));
          await req.response.close();

          if (onItemReceived != null) {
            try {
              await onItemReceived(item);
            } catch (_) {}
          }
        } catch (_) {
          req.response.statusCode = HttpStatus.badRequest;
          await req.response.close();
        }
        return;
      }

      // 2b. Resume offset lookup for interrupted transfers
      if (req.uri.path == '$route/resume' && req.method == 'GET') {
        final tid = (req.uri.queryParameters['tid'] ?? '').replaceAll(RegExp(r'[^a-fA-F0-9]'), '');
        int offset = 0;
        if (tid.isNotEmpty) {
          final partFile = File(p.join(outputDir, '.veloshare_$tid.part'));
          if (await partFile.exists()) {
            offset = await partFile.length();
          }
        }
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'ok': true, 'offset': offset}));
        await req.response.close();
        return;
      }

      // 3. Receive Binary File Upload (high-speed resumable streaming + SHA-256 verification)
      if (req.uri.path == '$route/upload' && req.method == 'POST') {
        IOSink? sink;
        File? partFile;
        try {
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
          final safeName = _safeShareFileName(rawName);
          final expectedSize = int.tryParse(req.uri.queryParameters['size'] ?? '') ??
              (req.contentLength > 0 ? req.contentLength : 0);
          final rawTid = (req.uri.queryParameters['tid'] ?? '').replaceAll(RegExp(r'[^a-fA-F0-9]'), '');
          final tid = rawTid.isNotEmpty
              ? rawTid
              : Sha256Hasher.hashBytes(utf8.encode('$safeName:$expectedSize')).substring(0, 16);
          final reqOffset = int.tryParse(req.headers.value('x-veloshare-offset') ?? '0') ?? 0;
          final expectedSha = (req.headers.value('x-veloshare-sha256') ?? '').trim().toLowerCase();

          partFile = File(p.join(outputDir, '.veloshare_$tid.part'));
          final existingLen = await partFile.exists() ? await partFile.length() : 0;
          final canAppend = reqOffset > 0 && existingLen == reqOffset;
          sink = partFile.openWrite(mode: canAppend ? FileMode.append : FileMode.write);

          int received = canAppend ? reqOffset : 0;
          int lastEmitMs = 0;
          final startedAt = DateTime.now();
          _emit(VeloShareProgress(
            active: true,
            label: canAppend ? 'Resuming $safeName...' : safeName,
            bytesTransferred: received,
            totalBytes: expectedSize,
            completedSessions: _completedCount,
          ));

          await for (final chunk in req) {
            sink.add(chunk);
            received += chunk.length;
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            if (nowMs - lastEmitMs >= 150) {
              lastEmitMs = nowMs;
              final sec = DateTime.now().difference(startedAt).inMilliseconds / 1000.0;
              final legBytes = received - (canAppend ? reqOffset : 0);
              final bps = sec > 0.05 ? legBytes / sec : 0.0;
              final etaSec =
                  bps > 0 && expectedSize > received ? ((expectedSize - received) / bps).round() : 0;
              _emit(VeloShareProgress(
                active: true,
                label: canAppend ? 'Resuming $safeName...' : safeName,
                bytesTransferred: received,
                totalBytes: expectedSize > 0 ? expectedSize : received,
                speedText: _formatSpeed(bps),
                etaText: etaSec > 0 ? formatDuration(etaSec) : '',
                completedSessions: _completedCount,
              ));
            }
          }

          await sink.flush();
          await sink.close();
          sink = null;

          final savedSize = await partFile.length();
          if (expectedSize > 0 && savedSize < expectedSize) {
            _emit(VeloShareProgress(active: false, completedSessions: _completedCount));
            req.response.statusCode = HttpStatus.conflict;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'ok': false,
              'resumable': true,
              'offset': savedSize,
              'error': 'Transfer incomplete — tap Resume to continue',
            }));
            await req.response.close();
            return;
          }

          final sha = await Sha256Hasher.hashFileAsync(partFile.path);
          if (expectedSha.isNotEmpty && (sha == null || !DesktopBridge.constantTimeEquals(sha, expectedSha))) {
            try {
              if (await partFile.exists()) await partFile.delete();
            } catch (_) {}
            _emit(VeloShareProgress(active: false, completedSessions: _completedCount));
            req.response.statusCode = HttpStatus.conflict;
            req.response.headers.contentType = ContentType.json;
            req.response.write(jsonEncode({
              'ok': false,
              'corrupted': true,
              'error': 'SHA-256 integrity mismatch — corrupted during transfer',
            }));
            await req.response.close();
            return;
          }

          final outFile = _uniqueShareOutputFile(outputDir, safeName);
          await partFile.rename(outFile.path);
          final finalName = p.basename(outFile.path);
          _completedCount++;
          _emit(VeloShareProgress(
            active: false,
            label: finalName,
            bytesTransferred: savedSize,
            totalBytes: savedSize,
            completedSessions: _completedCount,
          ));

          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'ok': true, 'fileName': finalName, 'size': savedSize, 'sha256': sha}));
          await req.response.close();

          final item = VeloShareTransferItem(
            id: 'vs_rx_${DateTime.now().millisecondsSinceEpoch}',
            direction: 'received',
            kind: 'file',
            title: finalName,
            filePath: outFile.path,
            sizeBytes: savedSize,
            sha256: sha,
            timestamp: DateTime.now(),
          );
          if (onItemReceived != null) {
            try {
              await onItemReceived(item);
            } catch (_) {}
          }
        } catch (_) {
          try {
            await sink?.flush();
            await sink?.close();
          } catch (_) {}
          // Preserve .part file on abrupt disconnect so Resume continues from saved offset
          _emit(VeloShareProgress(active: false, completedSessions: _completedCount));
          try {
            req.response.statusCode = HttpStatus.internalServerError;
            req.response.write(jsonEncode({'ok': false, 'error': 'Receive failed'}));
            await req.response.close();
          } catch (_) {}
        }
        return;
      }

      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    });

    final qrUrl = buildQrUrl(ip: ip, port: server.port, route: route, sessionKey: sessionKey);
    return (
      qrUrl: qrUrl,
      ip: ip,
      port: server.port,
      route: route,
      sessionKey: sessionKey,
      candidates: candidates,
    );
  }

  static String buildQrUrl({
    required String ip,
    required int port,
    required String route,
    required String sessionKey,
  }) =>
      'http://$ip:$port$route?veloshare=recv&k=$sessionKey';

  static String _buildWebReceiverPage(String route, String key) => '''<!DOCTYPE html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>VeloShare — Send to PC</title>
<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#050814;color:#f8fafc;font-family:-apple-system,Segoe UI,sans-serif;padding:18px;box-sizing:border-box}
.card{max-width:420px;width:100%;background:#0e1529;border:1px solid rgba(16,185,129,.35);border-radius:22px;padding:22px}
h1{margin:0 0 6px;font-size:20px;color:#34d399}p{margin:0 0 14px;font-size:12.5px;color:#94a3b8}
input[type=file],textarea{width:100%;padding:11px;background:#070c1a;border:1px solid rgba(255,255,255,.12);border-radius:12px;color:#e2e8f0;box-sizing:border-box;margin-bottom:10px;font-family:inherit}
button{width:100%;border:none;border-radius:12px;padding:12px;font-weight:800;font-size:14px;color:#fff;background:linear-gradient(135deg,#10b981,#06b6d4);cursor:pointer;margin-bottom:12px}
#msg{font-size:12.5px;font-weight:700;color:#38bdf8;text-align:center}</style></head>
<body><div class="card"><h1>VeloShare Receiver</h1><p>Send files or clipboard text over local Wi-Fi (0 data)</p>
<input id="fi" type="file" multiple /><button id="fb">Send Selected Files</button>
<textarea id="tx" rows="3" placeholder="Or paste text / link to send to PC clipboard..."></textarea><button id="tb">Send Text to Clipboard</button>
<div id="msg"></div></div>
<script>
const msg=document.getElementById('msg');
document.getElementById('fb').onclick=async()=>{
  const files=document.getElementById('fi').files;
  if(!files||!files.length){msg.textContent='Choose file(s) first.';return;}
  for(let i=0;i<files.length;i++){
    const f=files[i]; msg.textContent='Sending '+(i+1)+'/'+files.length+': '+f.name+'...';
    const r=await fetch('$route/upload?k=$key&name='+encodeURIComponent(f.name)+'&size='+f.size,{method:'POST',body:f});
    if(!r.ok){msg.textContent='Failed on '+f.name;return;}
  }
  msg.style.color='#34d399'; msg.textContent='Sent '+files.length+' file(s) successfully ✓';
};
document.getElementById('tb').onclick=async()=>{
  const text=document.getElementById('tx').value;
  if(!text.trim()){msg.textContent='Enter text first.';return;}
  const r=await fetch('$route/clipboard?k=$key',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({text})});
  msg.style.color=r.ok?'#34d399':'#fda4af'; msg.textContent=r.ok?'Text sent to clipboard ✓':'Failed to send text';
};
</script></body></html>''';

  void _emit(VeloShareProgress p) {
    if (!_progressController.isClosed) _progressController.add(p);
  }

  Future<void> stop() async {
    _expireTimer?.cancel();
    _expireTimer = null;
    final s = _server;
    _server = null;
    try {
      await s?.close(force: true);
    } catch (_) {}
  }

  void dispose() {
    unawaited(stop());
    _progressController.close();
  }
}

/// High-speed LAN transfer client for pulling from `VeloShareSenderServer`
/// and pushing files/clipboard to `VeloShareReceiverServer`.
class VeloShareClient {
  static const int pushChunkSize = 512 * 1024; // 512 KB high-throughput chunks

  static String? getVeloShareMode(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    final mode = uri?.queryParameters['veloshare']?.trim().toLowerCase();
    if (mode == 'send' || mode == 'clip' || mode == 'recv') return mode;
    return null;
  }

  /// Pulls files or clipboard text from a `veloshare=send` or `veloshare=clip` QR URL.
  static Future<List<VeloShareTransferItem>> pullFromSender({
    required String qrUrl,
    required String outputDir,
    void Function(VeloShareProgress progress)? onProgress,
  }) async {
    final baseUri = Uri.parse(qrUrl.trim());
    final key = baseUri.queryParameters['k'] ?? '';
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..autoUncompress = false;

    try {
      final manifestUri = baseUri.replace(
        path: '${baseUri.path}/manifest',
        queryParameters: {'k': key},
      );
      final mReq = await client.getUrl(manifestUri);
      mReq.headers.set('X-VeloShare-Key', key);
      final mResp = await mReq.close().timeout(const Duration(seconds: 12));
      if (mResp.statusCode != HttpStatus.ok) {
        throw Exception('Sender rejected request (HTTP ${mResp.statusCode}). Keep Share QR open.');
      }
      final manifestBody = await utf8.decoder.bind(mResp).join();
      final manifest = jsonDecode(manifestBody) as Map<String, dynamic>;

      final results = <VeloShareTransferItem>[];
      final clipText = (manifest['clipboardText']?.toString() ?? '').trim();
      final filesList = (manifest['files'] is List) ? (manifest['files'] as List) : const [];

      if (clipText.isNotEmpty) {
        results.add(VeloShareTransferItem(
          id: 'vs_clip_${DateTime.now().millisecondsSinceEpoch}',
          direction: 'received',
          kind: 'clipboard',
          title: clipText.split('\n').first,
          textContent: clipText,
          sizeBytes: utf8.encode(clipText).length,
          timestamp: DateTime.now(),
        ));
      }

      if (filesList.isNotEmpty) {
        final dir = Directory(outputDir);
        if (!await dir.exists()) await dir.create(recursive: true);

        for (int i = 0; i < filesList.length; i++) {
          final meta = Map<String, dynamic>.from(filesList[i] as Map);
          final idx = (meta['index'] as num).toInt();
          final name = _safeShareFileName(meta['name']?.toString() ?? 'file_$idx');
          final expectedSize = (meta['size'] as num?)?.toInt() ?? 0;

          final tid = Sha256Hasher.hashBytes(utf8.encode('$name:$expectedSize')).substring(0, 16);
          final partFile = File(p.join(outputDir, '.veloshare_pull_$tid.part'));
          File? finalizedFile;
          String? verifiedSha;

          for (int attempt = 0; attempt < 2 && finalizedFile == null; attempt++) {
            final existingLen = await partFile.exists() ? await partFile.length() : 0;
            final resumeFrom = (existingLen > 0 && expectedSize > 0 && existingLen < expectedSize)
                ? existingLen
                : 0;

            final fileUri = baseUri.replace(
              path: '${baseUri.path}/file/$idx',
              queryParameters: {'k': key},
            );
            final fReq = await client.getUrl(fileUri);
            fReq.headers.set('X-VeloShare-Key', key);
            if (resumeFrom > 0) {
              fReq.headers.set(HttpHeaders.rangeHeader, 'bytes=$resumeFrom-');
            }
            final fResp = await fReq.close().timeout(const Duration(seconds: 15));
            if (fResp.statusCode != HttpStatus.ok && fResp.statusCode != HttpStatus.partialContent) {
              throw Exception('Failed to pull $name (HTTP ${fResp.statusCode}).');
            }
            final expectedSha = (fResp.headers.value('x-veloshare-sha256') ?? '').trim().toLowerCase();
            final isResumed = fResp.statusCode == HttpStatus.partialContent && resumeFrom > 0;
            final sink = partFile.openWrite(mode: isResumed ? FileMode.append : FileMode.write);
            int received = isResumed ? resumeFrom : 0;
            int lastEmitMs = 0;
            final startedAt = DateTime.now();

            onProgress?.call(VeloShareProgress(
              active: true,
              label: isResumed ? 'Resuming $name...' : name,
              currentFileIndex: i + 1,
              totalFiles: filesList.length,
              bytesTransferred: received,
              totalBytes: expectedSize,
            ));

            try {
              await for (final chunk in fResp) {
                sink.add(chunk);
                received += chunk.length;
                final nowMs = DateTime.now().millisecondsSinceEpoch;
                if (nowMs - lastEmitMs >= 150) {
                  lastEmitMs = nowMs;
                  final sec = DateTime.now().difference(startedAt).inMilliseconds / 1000.0;
                  final legBytes = received - (isResumed ? resumeFrom : 0);
                  final bps = sec > 0.05 ? legBytes / sec : 0.0;
                  final etaSec = bps > 0 && expectedSize > received
                      ? ((expectedSize - received) / bps).round()
                      : 0;
                  onProgress?.call(VeloShareProgress(
                    active: true,
                    label: isResumed ? 'Resuming $name...' : name,
                    currentFileIndex: i + 1,
                    totalFiles: filesList.length,
                    bytesTransferred: received,
                    totalBytes: expectedSize > 0 ? expectedSize : received,
                    speedText: _formatSpeed(bps),
                    etaText: etaSec > 0 ? formatDuration(etaSec) : '',
                  ));
                }
              }
              await sink.flush();
            } finally {
              await sink.close();
            }

            final savedSize = await partFile.length();
            if (expectedSize > 0 && savedSize < expectedSize) {
              throw Exception('Transfer interrupted at $savedSize/$expectedSize bytes — tap Resume to continue.');
            }
            final actualSha = await Sha256Hasher.hashFileAsync(partFile.path);
            if (expectedSha.isNotEmpty &&
                (actualSha == null || !DesktopBridge.constantTimeEquals(actualSha, expectedSha))) {
              try {
                if (await partFile.exists()) await partFile.delete();
              } catch (_) {}
              if (attempt == 0) continue; // Auto-recover once cleanly!
              throw Exception('SHA-256 verification failed for $name — corrupted in transit. Tap Resume to retry.');
            }
            final outFile = _uniqueShareOutputFile(outputDir, name);
            await partFile.rename(outFile.path);
            finalizedFile = outFile;
            verifiedSha = actualSha;
          }

          final savedSize = await finalizedFile!.length();
          results.add(VeloShareTransferItem(
            id: 'vs_rx_${DateTime.now().millisecondsSinceEpoch}_$i',
            direction: 'received',
            kind: 'file',
            title: p.basename(finalizedFile.path),
            filePath: finalizedFile.path,
            sizeBytes: savedSize,
            sha256: verifiedSha,
            timestamp: DateTime.now(),
          ));
        }
      }

      onProgress?.call(VeloShareProgress(
        active: false,
        label: 'Transfer complete',
        currentFileIndex: filesList.length,
        totalFiles: filesList.length,
      ));
      return results;
    } finally {
      client.close(force: true);
    }
  }

  /// Pushes 1..N files to a `veloshare=recv` Receiver QR using high-speed 512 KB streaming chunks.
  static Future<List<VeloShareTransferItem>> pushFilesToReceiver({
    required String qrUrl,
    required List<String> filePaths,
    void Function(VeloShareProgress progress)? onProgress,
  }) async {
    final baseUri = Uri.parse(qrUrl.trim());
    final key = baseUri.queryParameters['k'] ?? '';
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..autoUncompress = false;

    final results = <VeloShareTransferItem>[];
    try {
      for (int i = 0; i < filePaths.length; i++) {
        final file = File(filePaths[i]);
        if (!await file.exists()) continue;
        final name = p.basename(file.path);
        final size = await file.length();
        final tid = Sha256Hasher.hashBytes(utf8.encode('${_safeShareFileName(name)}:$size')).substring(0, 16);
        final expectedSha = await Sha256Hasher.hashFileAsync(file.path) ?? '';

        bool pushed = false;
        for (int attempt = 0; attempt < 2 && !pushed; attempt++) {
          int resumeOffset = 0;
          try {
            final resumeUri = baseUri.replace(
              path: '${baseUri.path}/resume',
              queryParameters: {'k': key, 'tid': tid},
            );
            final rReq = await client.getUrl(resumeUri);
            rReq.headers.set('X-VeloShare-Key', key);
            final rResp = await rReq.close().timeout(const Duration(seconds: 6));
            final rBody = await utf8.decoder.bind(rResp).join();
            if (rResp.statusCode == HttpStatus.ok) {
              final rJson = jsonDecode(rBody) as Map<String, dynamic>;
              final off = (rJson['offset'] as num?)?.toInt() ?? 0;
              if (off > 0 && off < size) resumeOffset = off;
            }
          } catch (_) {}

          final remaining = size - resumeOffset;
          final uploadUri = baseUri.replace(
            path: '${baseUri.path}/upload',
            queryParameters: {'k': key, 'name': name, 'size': '$size', 'tid': tid},
          );
          final req = await client.postUrl(uploadUri);
          req.bufferOutput = false;
          req.headers
            ..set(HttpHeaders.contentTypeHeader, 'application/octet-stream')
            ..set('X-VeloShare-Key', key)
            ..set('X-VeloShare-Offset', '$resumeOffset')
            ..set('X-VeloShare-Sha256', expectedSha)
            ..set('X-File-Name', Uri.encodeComponent(name));
          req.contentLength = remaining;

          final raf = await file.open(mode: FileMode.read);
          final buf = Uint8List(pushChunkSize);
          int sent = resumeOffset;
          int lastEmitMs = 0;
          final startedAt = DateTime.now();

          onProgress?.call(VeloShareProgress(
            active: true,
            label: resumeOffset > 0 ? 'Resuming $name...' : name,
            currentFileIndex: i + 1,
            totalFiles: filePaths.length,
            bytesTransferred: resumeOffset,
            totalBytes: size,
          ));

          try {
            if (resumeOffset > 0) await raf.setPosition(resumeOffset);
            while (true) {
              final read = await raf.readInto(buf);
              if (read <= 0) break;
              req.add(read == buf.length
                  ? Uint8List.fromList(buf)
                  : Uint8List.fromList(buf.sublist(0, read)));
              sent += read;
              final nowMs = DateTime.now().millisecondsSinceEpoch;
              if (nowMs - lastEmitMs >= 150) {
                lastEmitMs = nowMs;
                final sec = DateTime.now().difference(startedAt).inMilliseconds / 1000.0;
                final legBytes = sent - resumeOffset;
                final bps = sec > 0.05 ? legBytes / sec : 0.0;
                final etaSec = bps > 0 && size > sent ? ((size - sent) / bps).round() : 0;
                onProgress?.call(VeloShareProgress(
                  active: true,
                  label: resumeOffset > 0 ? 'Resuming $name...' : name,
                  currentFileIndex: i + 1,
                  totalFiles: filePaths.length,
                  bytesTransferred: sent,
                  totalBytes: size,
                  speedText: _formatSpeed(bps),
                  etaText: etaSec > 0 ? formatDuration(etaSec) : '',
                ));
              }
            }
          } finally {
            await raf.close();
          }

          final resp = await req.close().timeout(const Duration(seconds: 30));
          final respBody = await utf8.decoder.bind(resp).join();
          if (resp.statusCode >= 200 && resp.statusCode < 300) {
            pushed = true;
          } else if (resp.statusCode == HttpStatus.conflict && attempt == 0) {
            continue; // Corrupted/incomplete — auto-retry cleanly once!
          } else {
            String err = 'Receiver rejected $name (HTTP ${resp.statusCode}).';
            try {
              final j = jsonDecode(respBody);
              if (j is Map && j['error'] != null) err = j['error'].toString();
            } catch (_) {}
            throw Exception(err);
          }
        }

        results.add(VeloShareTransferItem(
          id: 'vs_tx_${DateTime.now().millisecondsSinceEpoch}_$i',
          direction: 'sent',
          kind: 'file',
          title: name,
          filePath: file.path,
          sizeBytes: size,
          sha256: expectedSha.isNotEmpty ? expectedSha : null,
          timestamp: DateTime.now(),
        ));
      }

      onProgress?.call(VeloShareProgress(
        active: false,
        label: 'Sent ${results.length} file(s) ✓',
        currentFileIndex: results.length,
        totalFiles: filePaths.length,
      ));
      return results;
    } finally {
      client.close(force: true);
    }
  }

  /// Pushes clipboard / text directly to a `veloshare=recv` Receiver QR.
  static Future<VeloShareTransferItem> pushClipboardToReceiver({
    required String qrUrl,
    required String text,
  }) async {
    final baseUri = Uri.parse(qrUrl.trim());
    final key = baseUri.queryParameters['k'] ?? '';
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final clipUri = baseUri.replace(
        path: '${baseUri.path}/clipboard',
        queryParameters: {'k': key},
      );
      final req = await client.postUrl(clipUri);
      req.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8')
        ..set('X-VeloShare-Key', key);
      final encoded = utf8.encode(jsonEncode({'text': text}));
      req.contentLength = encoded.length;
      req.add(encoded);
      final resp = await req.close().timeout(const Duration(seconds: 10));
      await resp.drain<void>();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('Receiver rejected text (HTTP ${resp.statusCode}).');
      }
      return VeloShareTransferItem(
        id: 'vs_tx_clip_${DateTime.now().millisecondsSinceEpoch}',
        direction: 'sent',
        kind: 'clipboard',
        title: text.trim().split('\n').first,
        textContent: text,
        sizeBytes: encoded.length,
        timestamp: DateTime.now(),
      );
    } finally {
      client.close(force: true);
    }
  }
}
