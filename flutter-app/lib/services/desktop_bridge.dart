import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../ui/app_theme.dart';

/// Represents a media URL (and optional HTTP headers captured from the browser)
/// sent via the Chrome Extension local bridge or `velograb://` URI protocol.
class IncomingMediaPayload {
  final String url;
  final String? referer;
  final String? userAgent;
  final String? title;

  const IncomingMediaPayload({
    required this.url,
    this.referer,
    this.userAgent,
    this.title,
  });

  /// Encodes this payload into a single string so it can travel cleanly over
  /// `MediaEngine.sharedTextStream` without changing the cross-platform interface.
  String toWireString() {
    final hasExtra = (referer != null && referer!.isNotEmpty) ||
        (userAgent != null && userAgent!.isNotEmpty) ||
        (title != null && title!.isNotEmpty);
    if (!hasExtra) return url;
    return jsonEncode({
      'velograb_payload': true,
      'url': url,
      if (referer != null && referer!.isNotEmpty) 'referer': referer,
      if (userAgent != null && userAgent!.isNotEmpty) 'userAgent': userAgent,
      if (title != null && title!.isNotEmpty) 'title': title,
    });
  }

  static IncomingMediaPayload? parseWireString(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('{') && trimmed.contains('velograb_payload')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final url = (decoded['url']?.toString() ?? '').trim();
          if (RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) {
            final referer = decoded['referer']?.toString().trim();
            final ua = decoded['userAgent']?.toString().trim();
            final title = decoded['title']?.toString().trim();
            return IncomingMediaPayload(
              url: url,
              referer: (referer != null && referer.isNotEmpty) ? referer : null,
              userAgent: (ua != null && ua.isNotEmpty) ? ua : null,
              title: (title != null && title.isNotEmpty) ? title : null,
            );
          }
        }
      } catch (_) {}
    }

    final urlMatch = RegExp(r'https?://\S+', caseSensitive: false).firstMatch(trimmed);
    if (urlMatch == null) return null;
    return IncomingMediaPayload(url: urlMatch.group(0)!.trim());
  }
}

/// Localhost bridge server (127.0.0.1:47391) + `velograb://` Windows URI protocol helper.
/// Lets the VeloGrab Chrome Extension send links or live captured streams (with Referer/UA)
/// directly to a running VeloGrab Desktop window, or auto-launch VeloGrab Desktop when closed.
class DesktopBridge {
  static const int port = 47391;
  HttpServer? _server;

  /// Parses an incoming CLI arg like `velograb://extract?url=...&referer=...&ua=...&title=...`
  /// or a direct `https://...` URL passed to the executable.
  static IncomingMediaPayload? parseIncomingArgPayload(List<String> args) {
    for (final raw in args) {
      final trimmed = raw.trim().replaceAll('"', '');
      if (trimmed.isEmpty) continue;
      if (trimmed.toLowerCase().startsWith('velograb://')) {
        final uri = Uri.tryParse(trimmed);
        final target = uri?.queryParameters['url']?.trim();
        if (target != null && RegExp(r'^https?://', caseSensitive: false).hasMatch(target)) {
          final referer = uri?.queryParameters['referer']?.trim();
          final ua = (uri?.queryParameters['ua'] ?? uri?.queryParameters['userAgent'])?.trim();
          final title = uri?.queryParameters['title']?.trim();
          return IncomingMediaPayload(
            url: target,
            referer: (referer != null && referer.isNotEmpty) ? referer : null,
            userAgent: (ua != null && ua.isNotEmpty) ? ua : null,
            title: (title != null && title.isNotEmpty) ? title : null,
          );
        }
      } else if (RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed)) {
        return IncomingMediaPayload(url: trimmed);
      }
    }
    return null;
  }

  /// Convenience wrapper returning just the target URL from incoming CLI arguments.
  static String? parseIncomingArgUrl(List<String> args) => parseIncomingArgPayload(args)?.url;

  /// If another VeloGrab Desktop instance is already running on localhost:47391,
  /// forwards [payload] to it and returns true so this second instance can exit cleanly.
  static Future<bool> forwardToRunningInstance(IncomingMediaPayload payload) async {
    try {
      final resp = await http
          .post(
            Uri.parse('http://127.0.0.1:$port/extract'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'url': payload.url,
              if (payload.referer != null && payload.referer!.isNotEmpty) 'referer': payload.referer,
              if (payload.userAgent != null && payload.userAgent!.isNotEmpty)
                'userAgent': payload.userAgent,
              if (payload.title != null && payload.title!.isNotEmpty) 'title': payload.title,
            }),
          )
          .timeout(const Duration(milliseconds: 800));
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// Registers the `velograb://` URI protocol for the current user (HKCU — no admin required)
  /// so Chrome can auto-launch VeloGrab Desktop when it's closed.
  static Future<void> registerWindowsProtocol() async {
    if (!Platform.isWindows) return;
    try {
      final exe = Platform.resolvedExecutable;
      if (!exe.toLowerCase().endsWith('.exe')) return;
      await Process.run('reg', [
        'add',
        r'HKCU\Software\Classes\velograb',
        '/ve',
        '/d',
        'URL:VeloGrab Protocol',
        '/f',
      ]);
      await Process.run('reg', [
        'add',
        r'HKCU\Software\Classes\velograb',
        '/v',
        'URL Protocol',
        '/d',
        '',
        '/f',
      ]);
      await Process.run('reg', [
        'add',
        r'HKCU\Software\Classes\velograb\DefaultIcon',
        '/ve',
        '/d',
        '"$exe",0',
        '/f',
      ]);
      await Process.run('reg', [
        'add',
        r'HKCU\Software\Classes\velograb\shell\open\command',
        '/ve',
        '/d',
        '"$exe" "%1"',
        '/f',
      ]);
    } catch (_) {}
  }

  /// Brings the running VeloGrab Windows window to the front when a link arrives from Chrome.
  static void bringWindowToFront() {
    if (!Platform.isWindows) return;
    try {
      const script = r'''
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class VeloWin {
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
}
"@
$p = Get-Process -Id $PID_TARGET -ErrorAction SilentlyContinue
if ($p -and $p.MainWindowHandle -ne 0) {
  if ([VeloWin]::IsIconic($p.MainWindowHandle)) { [VeloWin]::ShowWindow($p.MainWindowHandle, 9) | Out-Null }
  [VeloWin]::SetForegroundWindow($p.MainWindowHandle) | Out-Null
}
''';
      final filled = script.replaceAll(r'$PID_TARGET', '$pid');
      final units = filled.codeUnits;
      final bytes = <int>[];
      for (final u in units) {
        bytes.add(u & 0xFF);
        bytes.add((u >> 8) & 0xFF);
      }
      final encoded = base64Encode(bytes);
      Process.start(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-EncodedCommand', encoded],
      );
    } catch (_) {}
  }

  Future<void> start(void Function(IncomingMediaPayload payload) onPayloadReceived) async {
    if (Platform.isAndroid || Platform.isIOS) return;
    if (_server != null) return;

    try {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: true);
      _server = server;
      server.listen((HttpRequest req) async {
        req.response.headers
          ..set('Access-Control-Allow-Origin', '*')
          ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
          ..set('Access-Control-Allow-Headers', 'Content-Type')
          ..set('Access-Control-Allow-Private-Network', 'true')
          ..contentType = ContentType.json;

        if (req.method == 'OPTIONS') {
          req.response.statusCode = HttpStatus.noContent;
          await req.response.close();
          return;
        }

        if (req.uri.path == '/ping') {
          req.response.write(jsonEncode({
            'app': AppMeta.appName,
            'version': AppMeta.appVersion,
            'status': 'ok',
            'features': ['stream-capture', 'lan-beam'],
          }));
          await req.response.close();
          return;
        }

        if (req.uri.path == '/extract' && req.method == 'POST') {
          try {
            final bodyStr = await utf8.decoder.bind(req).join();
            final decoded = jsonDecode(bodyStr);
            final rawUrl = (decoded is Map ? decoded['url']?.toString() : null)?.trim() ?? '';
            if (rawUrl.isNotEmpty && RegExp(r'^https?://', caseSensitive: false).hasMatch(rawUrl)) {
              final referer = (decoded is Map ? decoded['referer']?.toString() : null)?.trim();
              final userAgent = (decoded is Map ? decoded['userAgent']?.toString() : null)?.trim();
              final title = (decoded is Map ? decoded['title']?.toString() : null)?.trim();
              bringWindowToFront();
              onPayloadReceived(IncomingMediaPayload(
                url: rawUrl,
                referer: (referer != null && referer.isNotEmpty) ? referer : null,
                userAgent: (userAgent != null && userAgent.isNotEmpty) ? userAgent : null,
                title: (title != null && title.isNotEmpty) ? title : null,
              ));
              req.response.write(jsonEncode({'ok': true, 'url': rawUrl}));
            } else {
              req.response.statusCode = HttpStatus.badRequest;
              req.response.write(jsonEncode({'ok': false, 'error': 'Invalid URL'}));
            }
          } catch (e) {
            req.response.statusCode = HttpStatus.badRequest;
            req.response.write(jsonEncode({'ok': false, 'error': e.toString()}));
          }
          await req.response.close();
          return;
        }

        req.response.statusCode = HttpStatus.notFound;
        req.response.write(jsonEncode({'ok': false, 'error': 'Not found'}));
        await req.response.close();
      });
    } catch (_) {
      // Port already bound by another instance or firewall restricted — safe to ignore
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    try {
      await s?.close(force: true);
    } catch (_) {}
  }
}
