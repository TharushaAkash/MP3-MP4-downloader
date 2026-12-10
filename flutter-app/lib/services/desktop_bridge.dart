import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../ui/app_theme.dart';

/// Localhost bridge server (127.0.0.1:47391) + `velograb://` Windows URI protocol helper.
/// Lets the VeloGrab Chrome Extension send links directly to a running VeloGrab Desktop window,
/// or auto-launch VeloGrab Desktop via `velograb://extract?url=...` when closed.
class DesktopBridge {
  static const int port = 47391;
  HttpServer? _server;

  /// Parses an incoming CLI arg like `velograb://extract?url=https%3A%2F%2F...`
  /// or a direct `https://...` URL passed to the executable.
  static String? parseIncomingArgUrl(List<String> args) {
    for (final raw in args) {
      final trimmed = raw.trim().replaceAll('"', '');
      if (trimmed.isEmpty) continue;
      if (trimmed.toLowerCase().startsWith('velograb://')) {
        final uri = Uri.tryParse(trimmed);
        final target = uri?.queryParameters['url']?.trim();
        if (target != null && RegExp(r'^https?://', caseSensitive: false).hasMatch(target)) {
          return target;
        }
      } else if (RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed)) {
        return trimmed;
      }
    }
    return null;
  }

  /// If another VeloGrab Desktop instance is already running on localhost:47391,
  /// forwards [url] to it and returns true so this second instance can exit cleanly.
  static Future<bool> forwardToRunningInstance(String url) async {
    try {
      final resp = await http
          .post(
            Uri.parse('http://127.0.0.1:$port/extract'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({'url': url}),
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

  Future<void> start(void Function(String url) onUrlReceived) async {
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
              bringWindowToFront();
              onUrlReceived(rawUrl);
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
