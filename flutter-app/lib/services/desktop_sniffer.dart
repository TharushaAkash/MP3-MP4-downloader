import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/media_info.dart';

/// Desktop HD Stream Sniffer using Edge/Chrome DevTools Protocol (CDP).
/// Launches an isolated Edge/Chrome browser window, executes the website's real JS,
/// and intercepts outgoing .m3u8 / .mpd / .mp4 / .webm stream URLs + Referer/User-Agent headers.
class DesktopSnifferSession {
  static final _streamRegex = RegExp(
    r'(\.m3u8(\?|$)|\.mpd(\?|$)|\.mp4(\?|$)|\.webm(\?|$)|/hls/|master\.m3u8|playlist\.m3u8)',
    caseSensitive: false,
  );
  static final _ignoreRegex = RegExp(
    r'(\.ts(\?|$)|\.m4s(\?|$)|\.jpg|\.jpeg|\.png|\.webp|\.gif|\.css|\.js(\?|$)|favicon|doubleclick|googlesyndication|analytics)',
    caseSensitive: false,
  );

  Process? _browserProc;
  WebSocket? _ws;
  Directory? _tempProfileDir;
  final _seenUrls = <String>{};
  final _streamsController = StreamController<SniffedStream>.broadcast();
  bool _closed = false;

  Stream<SniffedStream> get stream => _streamsController.stream;

  static Future<String?> findChromiumBrowser() async {
    if (Platform.isWindows) {
      final candidates = [
        r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
        r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
        r'C:\Program Files\Google\Chrome\Application\chrome.exe',
        r'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe',
        if (Platform.environment['LOCALAPPDATA'] != null)
          p.join(Platform.environment['LOCALAPPDATA']!, r'Google\Chrome\Application\chrome.exe'),
        if (Platform.environment['LOCALAPPDATA'] != null)
          p.join(Platform.environment['LOCALAPPDATA']!, r'BraveSoftware\Brave-Browser\Application\brave.exe'),
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) return path;
      }
    } else if (Platform.isMacOS) {
      const candidates = [
        '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
        '/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge',
        '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser',
      ];
      for (final path in candidates) {
        if (File(path).existsSync()) return path;
      }
    } else {
      for (final bin in ['google-chrome', 'chromium', 'chromium-browser', 'microsoft-edge']) {
        final res = await Process.run('which', [bin]);
        if (res.exitCode == 0) {
          final out = res.stdout.toString().trim();
          if (out.isNotEmpty) return out;
        }
      }
    }
    return null;
  }

  Future<int> _pickFreePort() async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return port;
  }

  Future<void> start(String targetUrl) async {
    final browser = await findChromiumBrowser();
    if (browser == null) {
      throw Exception('Could not find Microsoft Edge or Google Chrome on this PC.');
    }

    final port = await _pickFreePort();
    final tmp = await getTemporaryDirectory();
    _tempProfileDir = Directory(p.join(tmp.path, 'velograb_sniffer_${DateTime.now().millisecondsSinceEpoch}'));
    await _tempProfileDir!.create(recursive: true);

    _browserProc = await Process.start(browser, [
      '--remote-debugging-port=$port',
      '--user-data-dir=${_tempProfileDir!.path}',
      '--no-first-run',
      '--no-default-browser-check',
      '--window-size=1024,720',
      '--app=$targetUrl',
    ]);

    // Wait for CDP endpoint to come up
    String? wsUrl;
    for (int attempt = 0; attempt < 25; attempt++) {
      if (_closed) return;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      try {
        final res = await http.get(Uri.parse('http://127.0.0.1:$port/json'));
        if (res.statusCode == 200) {
          final targets = jsonDecode(res.body);
          if (targets is List) {
            final pageTarget = targets.whereType<Map>().firstWhere(
                  (t) => t['type'] == 'page' && t['webSocketDebuggerUrl'] != null,
                  orElse: () => {},
                );
            if (pageTarget['webSocketDebuggerUrl'] is String) {
              wsUrl = pageTarget['webSocketDebuggerUrl'] as String;
              break;
            }
          }
        }
      } catch (_) {}
    }

    if (wsUrl == null) {
      await stop();
      throw Exception('Could not attach to browser network inspector.');
    }

    _ws = await WebSocket.connect(wsUrl);
    _ws!.add(jsonEncode({'id': 1, 'method': 'Network.enable'}));

    _ws!.listen((raw) {
      if (_closed || raw is! String) return;
      try {
        final msg = jsonDecode(raw);
        if (msg is! Map) return;
        if (msg['method'] == 'Network.requestWillBeSent') {
          final params = msg['params'];
          if (params is! Map) return;
          final req = params['request'];
          if (req is! Map) return;
          final url = req['url']?.toString() ?? '';
          final headers = req['headers'] is Map ? Map<String, dynamic>.from(req['headers'] as Map) : <String, dynamic>{};
          _maybeEmit(url, headers, targetUrl);
        }
      } catch (_) {}
    }, onDone: () {}, onError: (_) {});
  }

  void _maybeEmit(String url, Map<String, dynamic> headers, String fallbackReferer) {
    if (!url.startsWith('http://') && !url.startsWith('https://')) return;
    if (_ignoreRegex.hasMatch(url)) return;
    if (!_streamRegex.hasMatch(url)) return;
    if (!_seenUrls.add(url)) return;

    final lower = url.toLowerCase();
    final isHls = lower.contains('.m3u8') || lower.contains('/hls/');
    final kind = isHls
        ? 'HLS (m3u8)'
        : lower.contains('.mpd')
            ? 'DASH (mpd)'
            : lower.contains('.webm')
                ? 'WebM'
                : 'MP4';

    String headerVal(String name) {
      for (final entry in headers.entries) {
        if (entry.key.toLowerCase() == name) return entry.value?.toString() ?? '';
      }
      return '';
    }

    final referer = headerVal('referer').isNotEmpty ? headerVal('referer') : fallbackReferer;
    final ua = headerVal('user-agent');

    if (!_streamsController.isClosed) {
      _streamsController.add(SniffedStream(
        url: url,
        kind: kind,
        referer: referer,
        userAgent: ua,
        isMaster: isHls || lower.contains('master') || lower.contains('playlist'),
      ));
    }
  }

  Future<void> stop() async {
    if (_closed) return;
    _closed = true;
    try {
      await _ws?.close();
    } catch (_) {}
    try {
      _browserProc?.kill();
    } catch (_) {}
    if (!_streamsController.isClosed) {
      await _streamsController.close();
    }
    try {
      if (_tempProfileDir != null && await _tempProfileDir!.exists()) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        await _tempProfileDir!.delete(recursive: true);
      }
    } catch (_) {}
  }
}
