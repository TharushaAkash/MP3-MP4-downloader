import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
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

/// Hardened localhost bridge server (127.0.0.1:47391) + `velograb://` Windows URI protocol helper.
/// Security controls:
/// - Exclusive loopback bind (`127.0.0.1`, `shared: false`)
/// - Strict `Host` header validation (`127.0.0.1:47391`) against DNS rebinding
/// - Strict exact official browser extension `Origin` allow-list (no `CORS: *`)
/// - Persisted 256-bit `X-VeloGrab-Token` authentication (constant-time verify, `401` on failure)
/// - Sliding-window rate limiting (`1 req/s`, `15 req/min`, `429` on exceed)
/// - 16 KB streaming body cap (`413`), strict HTTP method enforcement (`405`), safe errors
/// - Public-only URL & CRLF-free header validation (blocks localhost/private/link-local SSRF)
class DesktopBridge {
  static const int port = 47391;
  static const int maxBodyBytes = 16 * 1024;
  static const int maxUrlLength = 4096;
  static const int maxRequestsPerMinute = 15;
  static const String tokenHeaderName = 'x-velograb-token';
  static const String _tokenFileName = 'bridge_token.key';

  /// Deterministic Chromium Extension ID derived from the pinned RSA public key in
  /// `chrome-extension/manifest.json` (identical across Chrome, Edge, and Brave).
  static const String officialExtensionId = 'oimgemffphakbnhemoefpefplidmfpgd';

  static const Set<String> allowedOrigins = {
    'chrome-extension://$officialExtensionId',
    'extension://$officialExtensionId',
  };

  HttpServer? _server;
  String _authToken = '';
  final List<DateTime> _extractTimestamps = [];

  String get authToken => _authToken;

  /// Generates a 256-bit (64 hex chars) cryptographically secure token.
  static String generateSecureToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Constant-time string equality check to prevent timing attacks on token verification.
  static bool constantTimeEquals(String a, String b) {
    if (a.isEmpty || a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  static Future<File?> _tokenFile() async {
    try {
      final supportDir = await getApplicationSupportDirectory();
      if (!await supportDir.exists()) {
        await supportDir.create(recursive: true);
      }
      return File(p.join(supportDir.path, _tokenFileName));
    } catch (_) {
      return null;
    }
  }

  /// Loads the persisted bridge auth token (or creates a fresh 256-bit token on first run).
  static Future<String> loadOrCreateAuthToken() async {
    final file = await _tokenFile();
    if (file != null && await file.exists()) {
      try {
        final existing = (await file.readAsString()).trim();
        if (existing.length >= 32 && RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(existing)) {
          return existing;
        }
      } catch (_) {}
    }
    final fresh = generateSecureToken();
    if (file != null) {
      try {
        await file.writeAsString(fresh, flush: true);
      } catch (_) {}
    }
    return fresh;
  }

  /// Rotates the bridge auth token immediately, revoking the old token.
  Future<String> regenerateAuthToken() async {
    final fresh = generateSecureToken();
    _authToken = fresh;
    final file = await _tokenFile();
    if (file != null) {
      try {
        await file.writeAsString(fresh, flush: true);
      } catch (_) {}
    }
    return fresh;
  }

  /// Checks whether [origin] is one of the officially pinned VeloGrab extension origins.
  static bool isAllowedExtensionOrigin(String? origin) {
    if (origin == null || origin.trim().isEmpty) return false;
    return allowedOrigins.contains(origin.trim().toLowerCase());
  }

  /// Validates that [rawUrl] is a well-formed public http(s) URL and NOT pointing to
  /// localhost, loopback, link-local, or private/internal network ranges.
  static String? validatePublicMediaUrl(String? rawUrl, {int maxLen = maxUrlLength}) {
    if (rawUrl == null) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || trimmed.length > maxLen) return null;
    // Block control chars & whitespace inside URL
    if (RegExp(r'[\x00-\x20\x7F]').hasMatch(trimmed)) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;

    final host = uri.host.toLowerCase();
    if (host.isEmpty || _isBlockedInternalHost(host)) return null;
    return trimmed;
  }

  static bool _isBlockedInternalHost(String rawHost) {
    final host = rawHost.toLowerCase().replaceAll('[', '').replaceAll(']', '');
    if (host.isEmpty) return true;
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host == '0.0.0.0' ||
        host == '::' ||
        host == '::1') {
      return true;
    }

    // Check IPv4 literals (including standard dotted-quad and integer/hex variants)
    final parsedAddr = InternetAddress.tryParse(host);
    if (parsedAddr != null) {
      if (parsedAddr.isLoopback || parsedAddr.isLinkLocal || parsedAddr.isMulticast) {
        return true;
      }
      if (parsedAddr.type == InternetAddressType.IPv4) {
        final b = parsedAddr.rawAddress;
        if (b[0] == 0) return true; // 0.0.0.0/8
        if (b[0] == 10) return true; // 10.0.0.0/8
        if (b[0] == 127) return true; // 127.0.0.0/8
        if (b[0] == 169 && b[1] == 254) return true; // 169.254.0.0/16 (link-local / cloud metadata)
        if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true; // 172.16.0.0/12
        if (b[0] == 192 && b[1] == 168) return true; // 192.168.0.0/16
        if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return true; // 100.64.0.0/10 (CGNAT)
      } else if (parsedAddr.type == InternetAddressType.IPv6) {
        final b = parsedAddr.rawAddress;
        // Unique local addresses fc00::/7 or link-local fe80::/10
        if ((b[0] & 0xFE) == 0xFC) return true;
        if (b[0] == 0xFE && (b[1] & 0xC0) == 0x80) return true;
        // IPv4-mapped IPv6 ::ffff:a.b.c.d
        if (b[0] == 0 && b[1] == 0 && b[10] == 0xFF && b[11] == 0xFF) {
          final v4 = '${b[12]}.${b[13]}.${b[14]}.${b[15]}';
          return _isBlockedInternalHost(v4);
        }
      }
    }

    // Block single-integer / hex / octal IP bypasses (e.g. http://2130706433 or http://0x7f000001)
    if (RegExp(r'^(0x[0-9a-f]+|\d+)$').hasMatch(host)) return true;

    return false;
  }

  /// Strips CR/LF/null control characters and caps length to prevent header/UI injection.
  static String? sanitizeTextHeader(String? raw, {required int maxLen}) {
    if (raw == null) return null;
    final cleaned = raw.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
    if (cleaned.isEmpty) return null;
    return cleaned.length > maxLen ? cleaned.substring(0, maxLen) : cleaned;
  }

  /// Parses an incoming CLI arg like `velograb://extract?url=...&referer=...&ua=...&title=...`
  /// or a direct `https://...` URL passed to the executable, enforcing the same strict URL validation.
  static IncomingMediaPayload? parseIncomingArgPayload(List<String> args) {
    for (final raw in args) {
      final trimmed = raw.trim().replaceAll('"', '');
      if (trimmed.isEmpty) continue;
      if (trimmed.toLowerCase().startsWith('velograb://')) {
        final uri = Uri.tryParse(trimmed);
        final validUrl = validatePublicMediaUrl(uri?.queryParameters['url']);
        if (validUrl != null) {
          final validReferer = validatePublicMediaUrl(uri?.queryParameters['referer'], maxLen: 2048);
          final validUa = sanitizeTextHeader(
            uri?.queryParameters['ua'] ?? uri?.queryParameters['userAgent'],
            maxLen: 512,
          );
          final validTitle = sanitizeTextHeader(uri?.queryParameters['title'], maxLen: 300);
          return IncomingMediaPayload(
            url: validUrl,
            referer: validReferer,
            userAgent: validUa,
            title: validTitle,
          );
        }
      } else {
        final validUrl = validatePublicMediaUrl(trimmed);
        if (validUrl != null) {
          return IncomingMediaPayload(url: validUrl);
        }
      }
    }
    return null;
  }

  /// Convenience wrapper returning just the target URL from incoming CLI arguments.
  static String? parseIncomingArgUrl(List<String> args) => parseIncomingArgPayload(args)?.url;

  /// Parses `--share <filePath>` CLI arguments passed from the Windows Explorer
  /// "Send with VeloGrab Share" right-click context menu.
  static List<String> parseIncomingShareFiles(List<String> args) {
    final files = <String>[];
    bool shareMode = false;
    for (final raw in args) {
      final trimmed = raw.trim().replaceAll('"', '');
      if (trimmed.isEmpty) continue;
      if (trimmed.toLowerCase() == '--share') {
        shareMode = true;
        continue;
      }
      if (shareMode) {
        if (!trimmed.startsWith('--') && !trimmed.toLowerCase().startsWith('velograb://')) {
          files.add(trimmed);
        }
      } else if (!trimmed.startsWith('--') &&
          !trimmed.toLowerCase().startsWith('http://') &&
          !trimmed.toLowerCase().startsWith('https://') &&
          !trimmed.toLowerCase().startsWith('velograb://')) {
        // Also supports Windows "Send to" or dragging files onto the VeloGrab shortcut
        try {
          if (File(trimmed).existsSync()) {
            files.add(trimmed);
          }
        } catch (_) {}
      }
    }
    return files;
  }

  /// Forwards right-clicked Windows Explorer file paths to an already-running VeloGrab
  /// Desktop instance using the persisted `X-VeloGrab-Token`.
  static Future<bool> forwardShareFilesToRunningInstance(List<String> filePaths) async {
    if (filePaths.isEmpty) return false;
    try {
      final token = await loadOrCreateAuthToken();
      final resp = await http
          .post(
            Uri.parse('http://127.0.0.1:$port/share'),
            headers: {
              'Content-Type': 'application/json',
              'X-VeloGrab-Token': token,
            },
            body: jsonEncode({'files': filePaths.take(50).toList()}),
          )
          .timeout(const Duration(milliseconds: 900));
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  /// If another VeloGrab Desktop instance is already running on localhost:47391,
  /// forwards [payload] to it with the persisted `X-VeloGrab-Token` and returns true
  /// so this second instance can exit cleanly.
  static Future<bool> forwardToRunningInstance(IncomingMediaPayload payload) async {
    try {
      final token = await loadOrCreateAuthToken();
      final resp = await http
          .post(
            Uri.parse('http://127.0.0.1:$port/extract'),
            headers: {
              'Content-Type': 'application/json',
              'X-VeloGrab-Token': token,
            },
            body: jsonEncode({
              'url': payload.url,
              if (payload.referer != null && payload.referer!.isNotEmpty) 'referer': payload.referer,
              if (payload.userAgent != null && payload.userAgent!.isNotEmpty)
                'userAgent': payload.userAgent,
              if (payload.title != null && payload.title!.isNotEmpty) 'title': payload.title,
            }),
          )
          .timeout(const Duration(milliseconds: 900));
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
      await registerWindowsContextMenu();
    } catch (_) {}
  }

  /// Registers Windows Explorer right-click menu ("Send with VeloGrab Share") AND
  /// Windows "Send to -> VeloGrab Share" shortcut (supports multi-file selection on Win 10/11).
  static Future<bool> registerWindowsContextMenu() async {
    if (!Platform.isWindows) return false;
    try {
      final exe = Platform.resolvedExecutable;
      if (!exe.toLowerCase().endsWith('.exe')) return false;
      for (final baseKey in [
        r'HKCU\Software\Classes\*\shell\VeloGrabShare',
        r'HKCU\Software\Classes\SystemFileAssociations\*\shell\VeloGrabShare',
      ]) {
        await Process.run('reg', ['add', baseKey, '/ve', '/d', 'Send with VeloGrab Share', '/f']);
        await Process.run('reg', ['add', baseKey, '/v', 'Icon', '/d', '"$exe",0', '/f']);
        await Process.run('reg', ['add', baseKey, '/v', 'MultiSelectModel', '/d', 'Player', '/f']);
        await Process.run('reg', ['add', '$baseKey\\command', '/ve', '/d', '"$exe" --share "%1"', '/f']);
      }

      // Create %APPDATA%\Microsoft\Windows\SendTo\VeloGrab Share.lnk for multi-file Send To menu
      final appData = Platform.environment['APPDATA'] ?? '';
      if (appData.isNotEmpty) {
        final lnkPath = '$appData\\Microsoft\\Windows\\SendTo\\VeloGrab Share.lnk';
        final safeExe = exe.replaceAll("'", "''");
        final safeLnk = lnkPath.replaceAll("'", "''");
        await Process.run('powershell', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "\$ws = New-Object -ComObject WScript.Shell; "
              "\$s = \$ws.CreateShortcut('$safeLnk'); "
              "\$s.TargetPath = '$safeExe'; "
              "\$s.Arguments = '--share'; "
              "\$s.IconLocation = '$safeExe,0'; "
              "\$s.Description = 'Send files with VeloGrab Share'; "
              "\$s.Save()",
        ]).timeout(const Duration(seconds: 6));
      }
      return true;
    } catch (_) {
      return false;
    }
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

  /// Checks sliding-window rate limit (1 req/sec & 15 req/min). Returns Retry-After seconds
  /// if limited, or null if allowed.
  int? checkRateLimit({DateTime? now}) {
    final t = now ?? DateTime.now();
    _extractTimestamps.removeWhere((ts) => t.difference(ts).inSeconds >= 60);
    if (_extractTimestamps.isNotEmpty) {
      final sinceLastMs = t.difference(_extractTimestamps.last).inMilliseconds;
      if (sinceLastMs < 1000) {
        return 1;
      }
    }
    if (_extractTimestamps.length >= maxRequestsPerMinute) {
      final oldestAgeSec = t.difference(_extractTimestamps.first).inSeconds;
      return (60 - oldestAgeSec).clamp(1, 60);
    }
    _extractTimestamps.add(t);
    return null;
  }

  Future<String?> _readBoundedBody(HttpRequest req) async {
    if (req.contentLength > maxBodyBytes) return null;
    final builder = BytesBuilder(copy: false);
    int total = 0;
    await for (final chunk in req) {
      total += chunk.length;
      if (total > maxBodyBytes) {
        return null;
      }
      builder.add(chunk);
    }
    return utf8.decode(builder.takeBytes(), allowMalformed: false);
  }

  Future<void> start(
    void Function(IncomingMediaPayload payload) onPayloadReceived, {
    void Function(List<String> filePaths)? onShareFilesReceived,
  }) async {
    if (Platform.isAndroid || Platform.isIOS) return;
    if (_server != null) return;

    _authToken = await loadOrCreateAuthToken();

    try {
      // Exclusive loopback bind (`shared: false`) prevents local port hijacking
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port, shared: false);
      _server = server;
      server.listen((HttpRequest req) async {
        req.response.headers
          ..contentType = ContentType.json
          ..set('Cache-Control', 'no-store')
          ..set('X-Content-Type-Options', 'nosniff');

        // 1. Guard against DNS rebinding via strict Host header verification
        final hostHeader = (req.headers.value(HttpHeaders.hostHeader) ?? '').trim().toLowerCase();
        if (hostHeader != '127.0.0.1:$port' && hostHeader != '127.0.0.1') {
          req.response.statusCode = HttpStatus.forbidden;
          req.response.write(jsonEncode({'ok': false, 'error': 'Forbidden host'}));
          await req.response.close();
          return;
        }

        // 2. Strict CORS Origin validation (no wildcard `*`)
        final origin = req.headers.value('origin')?.trim();
        final hasOrigin = origin != null && origin.isNotEmpty;
        final originAllowed = isAllowedExtensionOrigin(origin);

        if (hasOrigin && !originAllowed) {
          req.response.statusCode = HttpStatus.forbidden;
          req.response.write(jsonEncode({'ok': false, 'error': 'Origin not allowed'}));
          await req.response.close();
          return;
        }

        if (originAllowed) {
          req.response.headers
            ..set('Access-Control-Allow-Origin', origin!)
            ..set('Vary', 'Origin')
            ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
            ..set('Access-Control-Allow-Headers', 'Content-Type, X-VeloGrab-Token');
        }

        if (req.method == 'OPTIONS') {
          req.response.statusCode = originAllowed ? HttpStatus.noContent : HttpStatus.forbidden;
          await req.response.close();
          return;
        }

        // 3. Token verification helper (constant-time)
        final suppliedToken = (req.headers.value(tokenHeaderName) ?? '').trim();
        final tokenValid = constantTimeEquals(suppliedToken, _authToken);

        // 4. GET /ping (allowed for official extension origin or authenticated local client)
        if (req.uri.path == '/ping') {
          if (req.method != 'GET') {
            req.response.statusCode = HttpStatus.methodNotAllowed;
            req.response.write(jsonEncode({'ok': false, 'error': 'Method not allowed'}));
            await req.response.close();
            return;
          }
          if (!originAllowed && !tokenValid) {
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.write(jsonEncode({'ok': false, 'error': 'Unauthorized'}));
            await req.response.close();
            return;
          }
          req.response.write(jsonEncode({
            'app': AppMeta.appName,
            'version': AppMeta.appVersion,
            'status': 'ok',
            'authenticated': tokenValid,
          }));
          await req.response.close();
          return;
        }

        // 5. POST /extract (requires valid X-VeloGrab-Token + rate limit + body cap + strict URL)
        if (req.uri.path == '/extract') {
          if (req.method != 'POST') {
            req.response.statusCode = HttpStatus.methodNotAllowed;
            req.response.write(jsonEncode({'ok': false, 'error': 'Method not allowed'}));
            await req.response.close();
            return;
          }
          if (!tokenValid) {
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.write(jsonEncode({
              'ok': false,
              'error': 'Invalid or missing X-VeloGrab-Token',
            }));
            await req.response.close();
            return;
          }

          final retryAfter = checkRateLimit();
          if (retryAfter != null) {
            req.response.statusCode = HttpStatus.tooManyRequests;
            req.response.headers.set('Retry-After', '$retryAfter');
            req.response.write(jsonEncode({
              'ok': false,
              'error': 'Rate limit exceeded. Try again shortly.',
            }));
            await req.response.close();
            return;
          }

          try {
            final bodyStr = await _readBoundedBody(req);
            if (bodyStr == null) {
              req.response.statusCode = HttpStatus.requestEntityTooLarge;
              req.response.write(jsonEncode({'ok': false, 'error': 'Payload too large'}));
              await req.response.close();
              return;
            }

            final decoded = jsonDecode(bodyStr);
            if (decoded is! Map) {
              req.response.statusCode = HttpStatus.badRequest;
              req.response.write(jsonEncode({'ok': false, 'error': 'Invalid request body'}));
              await req.response.close();
              return;
            }

            final validUrl = validatePublicMediaUrl(decoded['url']?.toString());
            if (validUrl == null) {
              req.response.statusCode = HttpStatus.badRequest;
              req.response.write(jsonEncode({
                'ok': false,
                'error': 'Only valid public http(s) URLs are allowed',
              }));
              await req.response.close();
              return;
            }

            final validReferer = validatePublicMediaUrl(decoded['referer']?.toString(), maxLen: 2048);
            final validUa = sanitizeTextHeader(decoded['userAgent']?.toString(), maxLen: 512);
            final validTitle = sanitizeTextHeader(decoded['title']?.toString(), maxLen: 300);

            bringWindowToFront();
            onPayloadReceived(IncomingMediaPayload(
              url: validUrl,
              referer: validReferer,
              userAgent: validUa,
              title: validTitle,
            ));
            req.response.write(jsonEncode({'ok': true}));
          } catch (_) {
            req.response.statusCode = HttpStatus.badRequest;
            req.response.write(jsonEncode({'ok': false, 'error': 'Malformed JSON request'}));
          }
          await req.response.close();
          return;
        }

        // 6. POST /share (strictly local authenticated CLI forwarding from Explorer right-click; no browser Origins)
        if (req.uri.path == '/share') {
          if (req.method != 'POST') {
            req.response.statusCode = HttpStatus.methodNotAllowed;
            req.response.write(jsonEncode({'ok': false, 'error': 'Method not allowed'}));
            await req.response.close();
            return;
          }
          if (hasOrigin) {
            req.response.statusCode = HttpStatus.forbidden;
            req.response.write(jsonEncode({'ok': false, 'error': 'Browser origins not permitted'}));
            await req.response.close();
            return;
          }
          if (!tokenValid) {
            req.response.statusCode = HttpStatus.unauthorized;
            req.response.write(jsonEncode({'ok': false, 'error': 'Unauthorized'}));
            await req.response.close();
            return;
          }
          try {
            final bodyStr = await _readBoundedBody(req);
            if (bodyStr == null) {
              req.response.statusCode = HttpStatus.requestEntityTooLarge;
              req.response.write(jsonEncode({'ok': false, 'error': 'Payload too large'}));
              await req.response.close();
              return;
            }
            final decoded = jsonDecode(bodyStr);
            final rawList = (decoded is Map && decoded['files'] is List) ? (decoded['files'] as List) : const [];
            final validFiles = <String>[];
            for (final item in rawList.take(50)) {
              final fPath = item?.toString().trim() ?? '';
              if (fPath.isNotEmpty && File(fPath).existsSync()) {
                validFiles.add(fPath);
              }
            }
            if (validFiles.isEmpty) {
              req.response.statusCode = HttpStatus.badRequest;
              req.response.write(jsonEncode({'ok': false, 'error': 'No valid files provided'}));
            } else {
              bringWindowToFront();
              onShareFilesReceived?.call(validFiles);
              req.response.write(jsonEncode({'ok': true, 'count': validFiles.length}));
            }
          } catch (_) {
            req.response.statusCode = HttpStatus.badRequest;
            req.response.write(jsonEncode({'ok': false, 'error': 'Malformed JSON request'}));
          }
          await req.response.close();
          return;
        }

        req.response.statusCode = HttpStatus.notFound;
        req.response.write(jsonEncode({'ok': false, 'error': 'Not found'}));
        await req.response.close();
      });
    } catch (_) {
      // Port already bound by another instance or restricted — safe to ignore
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
