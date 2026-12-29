import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_downloader/l10n/app_strings.dart';
import 'package:media_downloader/models/media_info.dart';
import 'package:media_downloader/models/watchlist_item.dart';
import 'package:media_downloader/services/desktop_bridge.dart';
import 'package:media_downloader/services/error_formatter.dart';
import 'package:media_downloader/services/format_parser.dart';
import 'package:media_downloader/services/lan_beam_server.dart';
import 'package:media_downloader/services/license_service.dart';
import 'package:media_downloader/services/quick_radar_service.dart';
import 'package:media_downloader/services/sha256_hasher.dart';
import 'package:media_downloader/services/subtitle_ai_service.dart';
import 'package:media_downloader/services/smart_web_extractor.dart';
import 'package:media_downloader/services/update_checker.dart';
import 'package:media_downloader/services/velo_share_server.dart';
import 'package:media_downloader/state/app_controller.dart';
import 'package:media_downloader/ui/app_theme.dart';
import 'package:media_downloader/ui/batch_extract_panel.dart';
import 'package:media_downloader/ui/onboarding_tour.dart';
import 'package:media_downloader/ui/quick_radar_widget.dart';

void main() {
  test('parseYtDlpJson extracts video, audio, undefined codecs, and download sizes cleanly', () {
    final sample = jsonEncode({
      'id': 'abc123',
      'title': 'Sample 4K Video',
      'extractor_key': 'Youtube',
      'duration': 200,
      'uploader': 'Demo Channel',
      'view_count': 1250000,
      'like_count': 54000,
      'upload_date': '20260501',
      'thumbnail': 'https://example.com/thumb.jpg',
      'formats': [
        {
          'format_id': '313',
          'ext': 'webm',
          'height': 2160,
          'width': 3840,
          'fps': 60,
          'vcodec': 'vp9',
          'acodec': 'none',
          'filesize': 150000000,
        },
        {
          'format_id': '137',
          'ext': 'mp4',
          'height': 1080,
          'width': 1920,
          'fps': 30,
          'vcodec': 'avc1.640028',
          'acodec': 'none',
          'filesize': 42000000,
        },
        {
          'format_id': 'hls-720',
          'ext': 'mp4',
          'height': 720,
          'protocol': 'm3u8_native',
          'tbr': 1800,
        },
        {
          'format_id': '140',
          'ext': 'm4a',
          'vcodec': 'none',
          'acodec': 'mp4a.40.2',
          'abr': 128,
          'filesize': 3200000,
        },
      ],
    });

    final info = parseYtDlpJson(sample, 'https://www.youtube.com/watch?v=abc123');
    expect(info.title, 'Sample 4K Video');
    expect(info.platform, 'YouTube');
    expect(info.durationString, '3:20');
    expect(info.videoFormats.length, 4); // Best Auto + 4K + 1080p + 720p HLS
    expect(info.videoFormats.any((v) => v.badge == '4K'), isTrue);
    expect(info.videoFormats.any((v) => v.formatId == 'hls-720_hls'), isTrue);
    expect(info.audioFormats.length, 5); // 4 MP3 bitrates + Original M4A
    expect(info.audioFormats.first.mp3Bitrate, 320);
  });

  test('parseYtDlpJsonAsync runs cleanly in background Isolate without capturing enclosing handles', () async {
    final sample = jsonEncode({
      'id': 'iso123',
      'title': 'Isolate Test Video',
      'extractor_key': 'Youtube',
      'duration': 60,
      'formats': [
        {
          'format_id': '18',
          'ext': 'mp4',
          'height': 360,
          'vcodec': 'avc1.42001E',
          'acodec': 'mp4a.40.2',
          'filesize': 5000000,
        },
      ],
    });

    final info = await parseYtDlpJsonAsync(sample, 'https://www.youtube.com/watch?v=iso123');
    expect(info.title, 'Isolate Test Video');
    expect(info.videoFormats.length, 1);
  });

  test('isYouTubePlaylistUrl detects YouTube playlists and extracts single video fallback', () {
    expect(isYouTubePlaylistUrl('https://www.youtube.com/playlist?list=PL12345'), isTrue);
    expect(isYouTubePlaylistUrl('https://www.youtube.com/watch?v=abc123&list=PL12345'), isTrue);
    expect(isYouTubePlaylistUrl('https://music.youtube.com/playlist?list=OLAK5uy_abc'), isTrue);
    expect(isYouTubePlaylistUrl('https://www.youtube.com/watch?v=abc123'), isFalse);
    expect(isYouTubePlaylistUrl('https://www.youtube.com/watch?v=abc123&list=RDabc123'), isFalse);

    expect(
      extractSingleVideoUrlFromPlaylistLink('https://www.youtube.com/watch?v=abc123&list=PL12345'),
      'https://www.youtube.com/watch?v=abc123',
    );
    expect(
      extractSingleVideoUrlFromPlaylistLink('https://www.youtube.com/playlist?list=PL12345'),
      isNull,
    );
  });

  test('parsePlaylistJsonAsync parses playlist entries and skips deleted placeholders', () async {
    final raw = jsonEncode({
      'id': 'PL999',
      'title': 'Coding Beats',
      'uploader': 'LoFi Channel',
      'extractor_key': 'YoutubeTab',
      'entries': [
        {
          'id': 'vid1',
          'title': 'Track One',
          'duration': 185,
          'uploader': 'Artist A',
        },
        {
          'id': 'vid_del',
          'title': '[Deleted video]',
        },
        {
          'id': 'vid2',
          'title': 'Track Two',
          'url': 'https://www.youtube.com/watch?v=vid2',
          'duration': 240,
        },
      ],
    });

    final pl = await parsePlaylistJsonAsync(raw, 'https://www.youtube.com/playlist?list=PL999');
    expect(pl.title, 'Coding Beats');
    expect(pl.entries.length, 2);
    expect(pl.entries.first.url, 'https://www.youtube.com/watch?v=vid1');
    expect(pl.entries.first.thumbnail, 'https://i.ytimg.com/vi/vid1/hqdefault.jpg');
    expect(pl.entries.last.index, 2);
  });

  test('DownloadTask preserves paused state and resume metadata across JSON roundtrip', () {
    final task = DownloadTask(
      id: 't1',
      url: 'https://www.youtube.com/watch?v=abc',
      title: 'Demo',
      thumbnail: null,
      platform: 'YouTube',
      formatLabel: 'Full HD (1080p)',
      ext: 'mp4',
      durationString: '04:20',
      resolution: '1920x1080',
      outputDir: 'D:/Downloads',
      fileName: 'Demo',
      formatSelector: '137+bestaudio',
      needsMerge: true,
      status: DownloadStatus.paused,
      progress: 42.5,
      downloadedText: '20 MB',
      totalSizeText: '48 MB',
    );

    final restored = DownloadTask.fromJson(task.toJson());
    expect(restored.status, DownloadStatus.paused);
    expect(restored.canResume, isTrue);
    expect(restored.fileName, 'Demo');
    expect(restored.durationString, '04:20');
    expect(restored.resolution, '1920x1080');
    expect(restored.progress, 42.5);
  });

  test('SmartWebExtractor.parseMasterM3u8 expands 4K, 1080p, 720p, and 480p HLS variants', () {
    const manifest = '''
#EXTM3U
#EXT-X-STREAM-INF:PROGRAM-ID=1,AVERAGE-BANDWIDTH=587711,BANDWIDTH=881567,RESOLUTION=854x480
/key=abc/480p.av1.mp4.m3u8
#EXT-X-STREAM-INF:PROGRAM-ID=1,AVERAGE-BANDWIDTH=988499,BANDWIDTH=1482749,RESOLUTION=1280x720
/key=def/720p.av1.mp4.m3u8
#EXT-X-STREAM-INF:PROGRAM-ID=1,AVERAGE-BANDWIDTH=2420048,BANDWIDTH=3410072,RESOLUTION=1920x1080
/key=ghi/1080p.av1.mp4.m3u8
#EXT-X-STREAM-INF:PROGRAM-ID=1,AVERAGE-BANDWIDTH=7091209,BANDWIDTH=10636814,RESOLUTION=3840x2160
/key=jkl/2160p.av1.mp4.m3u8
''';
    final base = Uri.parse('https://video-a.xhcdn.com/master.m3u8');
    final variants = SmartWebExtractor.parseMasterM3u8(manifest, base);

    expect(variants.length, 4);
    expect(variants.map((v) => v.height).toList(), [480, 720, 1080, 2160]);
    expect(variants[2].url, 'https://video-a.xhcdn.com/key=ghi/1080p.av1.mp4.m3u8');
    expect(variants[3].width, 3840);
    expect(variants[3].bandwidthBps, 7091209);
  });

  test('compareSemVer and AccentPreset handle version checks and theme persistence cleanly', () {
    expect(compareSemVer('v1.1.0', '1.0.0'), greaterThan(0));
    expect(compareSemVer('v2.0.0', '1.9.9'), greaterThan(0));
    expect(compareSemVer('v1.0.0', '1.0.0'), equals(0));
    expect(compareSemVer('1.0.0', 'v1.0.1'), lessThan(0));

    expect(AccentPreset.fromId('emerald'), AccentPreset.emerald);
    expect(AccentPreset.fromId('rose'), AccentPreset.rose);
    expect(AccentPreset.fromId('amber'), AccentPreset.amber);
    expect(AccentPreset.fromId('unknown_value'), AccentPreset.indigo);
  });

  test('DesktopBridge.parseIncomingArgUrl and IncomingMediaPayload handle referer/title roundtrip', () {
    expect(
      DesktopBridge.parseIncomingArgUrl(['velograb://extract?url=https%3A%2F%2Fyoutu.be%2Fabc123']),
      'https://youtu.be/abc123',
    );
    expect(
      DesktopBridge.parseIncomingArgUrl(['https://www.youtube.com/watch?v=xyz']),
      'https://www.youtube.com/watch?v=xyz',
    );
    expect(DesktopBridge.parseIncomingArgUrl(['--some-flag']), isNull);

    final parsed = DesktopBridge.parseIncomingArgPayload([
      'velograb://extract?url=https%3A%2F%2Fcdn.site%2Fmaster.m3u8&referer=https%3A%2F%2Fsite.com%2Fv1&title=My%20HD%20Video',
    ]);
    expect(parsed, isNotNull);
    expect(parsed!.url, 'https://cdn.site/master.m3u8');
    expect(parsed.referer, 'https://site.com/v1');
    expect(parsed.title, 'My HD Video');

    final wire = parsed.toWireString();
    final restored = IncomingMediaPayload.parseWireString(wire);
    expect(restored, isNotNull);
    expect(restored!.url, parsed.url);
    expect(restored.referer, parsed.referer);
    expect(restored.title, parsed.title);
  });

  test('LanBeamServer & AppController.isLanBeamUrl validate Wi-Fi Beam URLs and transfer progress', () async {
    expect(
      AppController.isLanBeamUrl('http://192.168.1.10:47392/file/abc123?velograb_beam=1&name=test.mp4&size=1024'),
      isTrue,
    );
    expect(AppController.isLanBeamUrl('https://youtu.be/abc123'), isFalse);

    const status = LanBeamTransferStatus(active: true, bytesSent: 512, totalBytes: 1024, completedCount: 0);
    expect(status.progress, closeTo(50.0, 0.01));

    final tmpDir = await Directory.systemTemp.createTemp('velograb_beam_test_');
    final tmpFile = File('${tmpDir.path}${Platform.pathSeparator}sample_clip.mp4');
    await tmpFile.writeAsBytes(List<int>.filled(4096, 42));
    final server = LanBeamServer();
    try {
      final ip = await LanBeamServer.detectLocalLanIp();
      if (ip != null) {
        final started = await server.startForFile(tmpFile.path);
        expect(AppController.isLanBeamUrl(started.beamUrl), isTrue);
        expect(started.fileName, 'sample_clip.mp4');
        expect(started.fileSize, 4096);
      }
    } finally {
      server.dispose();
      await tmpDir.delete(recursive: true);
    }
  });

  test('Private Vault PIN hashing, site detection, and DownloadTask.isPrivate roundtrip cleanly', () {
    final h1 = AppController.hashVaultPin('1234');
    final h2 = AppController.hashVaultPin('1234');
    final h3 = AppController.hashVaultPin('9876');
    expect(h1, equals(h2));
    expect(h1, isNot(equals(h3)));
    expect(h1.length, 16);

    expect(AppController.isLikelyPrivateSite('https://www.pornhub.com/view_video.php?viewkey=123'), isTrue);
    expect(AppController.isLikelyPrivateSite('https://xhaccess.com/videos/demo'), isTrue);
    expect(AppController.isLikelyPrivateSite('https://www.youtube.com/watch?v=abc'), isFalse);

    final privateTask = DownloadTask(
      id: 'pv1',
      url: 'https://example.com/v',
      title: 'Hidden Item',
      thumbnail: null,
      platform: 'Web',
      formatLabel: 'HD 720p',
      ext: 'mp4',
      isPrivate: true,
    );
    final restored = DownloadTask.fromJson(privateTask.toJson());
    expect(restored.isPrivate, isTrue);
  });

  test('formatDataUsage formats 0 MB, KB, MB, GB, and TB accurately', () {
    expect(formatDataUsage(0), '0 MB');
    expect(formatDataUsage(512 * 1024), '512 KB');
    expect(formatDataUsage(250 * 1024 * 1024), '250.0 MB');
    expect(formatDataUsage((2.35 * 1024 * 1024 * 1024).round()), '2.35 GB');
    expect(formatDataUsage((1.5 * 1024 * 1024 * 1024 * 1024).round()), '1.50 TB');
  });

  test('WatchlistItem normalizes YouTube channel/playlist URLs and detects new uploads', () {
    final ch = WatchlistItem.normalizeSourceUrl('https://www.youtube.com/@mkbhd');
    expect(ch.kind, 'Channel');
    expect(ch.normalizedUrl, 'https://www.youtube.com/@mkbhd/videos');

    final pl = WatchlistItem.normalizeSourceUrl('https://www.youtube.com/watch?v=abc&list=PL999');
    expect(pl.kind, 'Playlist');
    expect(pl.normalizedUrl, 'https://www.youtube.com/playlist?list=PL999');

    final item = WatchlistItem(
      id: 'wl1',
      url: ch.normalizedUrl,
      title: 'MKBHD',
      uploader: 'MKBHD',
      thumbnail: null,
      kind: 'Channel',
      seenVideoIds: ['v1', 'v2'],
      latestVideos: const [
        WatchlistVideo(id: 'v3', title: 'Brand New Review', url: 'https://youtu.be/v3', thumbnail: null, durationString: '12:00', uploader: 'MKBHD'),
        WatchlistVideo(id: 'v2', title: 'Old Video', url: 'https://youtu.be/v2', thumbnail: null, durationString: '10:00', uploader: 'MKBHD'),
      ],
    );
    expect(item.newCount, 1);
    expect(item.newVideos.first.id, 'v3');

    final restored = WatchlistItem.fromJson(item.toJson());
    expect(restored.newCount, 1);
    expect(restored.latestVideos.length, 2);

    expect(
      AppController.isLanBeamPushUrl('http://192.168.1.5:47393/push/abc123?velograb_push=1'),
      isTrue,
    );
    expect(AppController.isLanBeamPushUrl('https://youtu.be/v3'), isFalse);

    const sampleRoute = '''
IPv4 Route Table
===========================================================================
Active Routes:
Network Destination        Netmask          Gateway       Interface  Metric
          0.0.0.0          0.0.0.0    10.211.178.68   10.211.178.121     55
''';
    expect(LanBeamServer.parseWindowsDefaultRouteIp(sampleRoute), '10.211.178.121');
  });

  test('DownloadTask preserves future scheduledAt across JSON roundtrip', () {
    final futureTime = DateTime.now().add(const Duration(hours: 2));
    final task = DownloadTask(
      id: 'sched1',
      url: 'https://www.youtube.com/watch?v=demo',
      title: 'Night Download',
      thumbnail: null,
      platform: 'YouTube',
      formatLabel: '1080p MP4',
      ext: 'mp4',
      status: DownloadStatus.queued,
      scheduledAt: futureTime,
    );
    expect(task.isScheduled, isTrue);
    expect(task.canPause, isFalse);

    final restored = DownloadTask.fromJson(task.toJson());
    expect(restored.status, DownloadStatus.queued);
    expect(restored.isScheduled, isTrue);
    expect(restored.scheduledAt?.millisecondsSinceEpoch, futureTime.millisecondsSinceEpoch);
  });

  test('Sha256Hasher matches official NIST vectors and hashes files in Isolate', () async {
    expect(
      Sha256Hasher.hashBytes(utf8.encode('')),
      'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
    );
    expect(
      Sha256Hasher.hashBytes(utf8.encode('abc')),
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );

    final tmpDir = await Directory.systemTemp.createTemp('velograb_sha_test_');
    final tmpFile = File('${tmpDir.path}${Platform.pathSeparator}check.bin');
    await tmpFile.writeAsBytes(utf8.encode('abc'));
    try {
      final digest = await Sha256Hasher.hashFileAsync(tmpFile.path);
      expect(digest, 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');

      final verifiedTask = DownloadTask(
        id: 'v1',
        url: 'https://youtu.be/abc',
        title: 'Verified File',
        thumbnail: null,
        platform: 'YouTube',
        formatLabel: '1080p MP4',
        ext: 'mp4',
        status: DownloadStatus.completed,
        sha256: digest,
      );
      expect(verifiedTask.isVerified, isTrue);
      expect(DownloadTask.fromJson(verifiedTask.toJson()).sha256, digest);
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });

  test('DesktopBridge enforces strict extension Origin, public URLs, token auth & rate limiting', () {
    expect(
      DesktopBridge.isAllowedExtensionOrigin('chrome-extension://${DesktopBridge.officialExtensionId}'),
      isTrue,
    );
    expect(DesktopBridge.isAllowedExtensionOrigin('https://evil.com'), isFalse);
    expect(DesktopBridge.isAllowedExtensionOrigin('chrome-extension://aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'), isFalse);
    expect(DesktopBridge.isAllowedExtensionOrigin(null), isFalse);

    expect(DesktopBridge.validatePublicMediaUrl('https://www.youtube.com/watch?v=abc123'), isNotNull);
    expect(DesktopBridge.validatePublicMediaUrl('http://127.0.0.1:47391/extract'), isNull);
    expect(DesktopBridge.validatePublicMediaUrl('http://localhost:8080/test'), isNull);
    expect(DesktopBridge.validatePublicMediaUrl('http://192.168.1.1/admin'), isNull);
    expect(DesktopBridge.validatePublicMediaUrl('http://10.0.0.5/internal'), isNull);
    expect(DesktopBridge.validatePublicMediaUrl('http://169.254.169.254/latest/meta-data'), isNull);
    expect(DesktopBridge.validatePublicMediaUrl('http://[::1]/secret'), isNull);
    expect(DesktopBridge.validatePublicMediaUrl('file:///C:/Windows/win.ini'), isNull);
    expect(DesktopBridge.validatePublicMediaUrl('javascript:alert(1)'), isNull);

    final tok = DesktopBridge.generateSecureToken();
    expect(tok.length, 64);
    expect(DesktopBridge.constantTimeEquals(tok, tok), isTrue);
    expect(DesktopBridge.constantTimeEquals(tok, '${tok.substring(0, 63)}0' == tok ? '${tok.substring(0, 63)}1' : '${tok.substring(0, 63)}0'), isFalse);

    final bridge = DesktopBridge();
    final t0 = DateTime(2026, 12, 10, 12, 0, 0);
    expect(bridge.checkRateLimit(now: t0), isNull);
    expect(bridge.checkRateLimit(now: t0.add(const Duration(milliseconds: 400))), isNotNull); // >1 req/sec blocked
    for (int i = 1; i < DesktopBridge.maxRequestsPerMinute; i++) {
      expect(bridge.checkRateLimit(now: t0.add(Duration(seconds: i * 2))), isNull);
    }
    // 16th request within 60s must be rate-limited
    expect(bridge.checkRateLimit(now: t0.add(const Duration(seconds: 40))), isNotNull);
  });

  test('LanBeamReceiverServer accepts filenames with percent signs and avoids overwrite collisions', () async {
    final tmpDir = await Directory.systemTemp.createTemp('velograb_rx_test_');
    final rx = LanBeamReceiverServer();
    try {
      final started = await rx.start(outputDir: tmpDir.path);
      final client = HttpClient();
      try {
        final uri = Uri.parse('http://127.0.0.1:${started.port}${started.pushRoute}').replace(
          queryParameters: {'velograb_push': '1', 'name': '100% Real HD.mp4', 'size': '5'},
        );
        for (int attempt = 0; attempt < 2; attempt++) {
          final req = await client.postUrl(uri);
          req.add(utf8.encode('hello'));
          final resp = await req.close();
          expect(resp.statusCode, HttpStatus.ok);
          await resp.drain<void>();
        }
        final files = tmpDir.listSync().whereType<File>().map((f) => f.uri.pathSegments.last).toSet();
        expect(files.contains('100% Real HD.mp4'), isTrue);
        expect(files.contains('100% Real HD (1).mp4'), isTrue);
      } finally {
        client.close();
      }
    } finally {
      rx.dispose();
      await tmpDir.delete(recursive: true);
    }
  });

  test('VeloShare supports multi-file + clipboard send/receive with key auth and Explorer --share parsing', () async {
    expect(
      DesktopBridge.parseIncomingShareFiles(['--share', r'C:\Users\Demo\photo.png', r'D:\video.mp4']),
      [r'C:\Users\Demo\photo.png', r'D:\video.mp4'],
    );
    expect(DesktopBridge.parseIncomingShareFiles(['https://youtu.be/abc']), isEmpty);

    final tmpDir = await Directory.systemTemp.createTemp('veloshare_test_');
    final outDir = Directory('${tmpDir.path}${Platform.pathSeparator}out');
    final srcFile = File('${tmpDir.path}${Platform.pathSeparator}clip_100%.txt');
    await srcFile.writeAsString('VeloShare high-speed LAN payload!');

    final sender = VeloShareSenderServer();
    final receiver = VeloShareReceiverServer();
    try {
      // 1. Sender -> Client pull (file + SHA-256 verification)
      final sStarted = await sender.start(filePaths: [srcFile.path]);
      final localPullUrl = VeloShareSenderServer.buildQrUrl(
        ip: '127.0.0.1',
        port: sStarted.port,
        route: sStarted.route,
        mode: sStarted.mode,
        sessionKey: sStarted.sessionKey,
      );
      expect(VeloShareClient.getVeloShareMode(localPullUrl), 'send');
      final pulled = await VeloShareClient.pullFromSender(qrUrl: localPullUrl, outputDir: outDir.path);
      expect(pulled.length, 1);
      expect(pulled.first.isVerified, isTrue);
      expect(File(pulled.first.filePath!).readAsStringSync(), 'VeloShare high-speed LAN payload!');

      // 2. Client -> Receiver push (clipboard + file)
      final receivedItems = <VeloShareTransferItem>[];
      final rStarted = await receiver.start(
        outputDir: outDir.path,
        onItemReceived: (item) async => receivedItems.add(item),
      );
      final localPushUrl = VeloShareReceiverServer.buildQrUrl(
        ip: '127.0.0.1',
        port: rStarted.port,
        route: rStarted.route,
        sessionKey: rStarted.sessionKey,
      );
      expect(VeloShareClient.getVeloShareMode(localPushUrl), 'recv');
      await VeloShareClient.pushClipboardToReceiver(qrUrl: localPushUrl, text: 'Hello from phone clipboard');
      await VeloShareClient.pushFilesToReceiver(qrUrl: localPushUrl, filePaths: [srcFile.path]);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(receivedItems.any((i) => i.kind == 'clipboard' && i.textContent == 'Hello from phone clipboard'), isTrue);
      expect(receivedItems.any((i) => i.kind == 'file' && i.isVerified), isTrue);
    } finally {
      sender.dispose();
      receiver.dispose();
      await tmpDir.delete(recursive: true);
    }
  });

  test('Auto-categorizes Audio, Video, and VeloShare subfolders cleanly without double-nesting', () async {
    const mp3Format = MediaFormat(
      formatId: 'mp3_320',
      formatSelector: 'bestaudio/best',
      quality: '320 kbps',
      label: 'MP3 320 kbps',
      badge: 'MP3',
      resolution: 'Audio',
      height: 0,
      fps: null,
      bitrate: 320,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'mp3',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 320,
    );
    const mp4Format = MediaFormat(
      formatId: '137',
      formatSelector: '137+bestaudio/best',
      quality: '1080p',
      label: '1080p MP4',
      badge: 'FHD',
      resolution: '1920x1080',
      height: 1080,
      fps: 30,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: 'avc1',
      acodec: 'mp4a',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: true,
      isHls: false,
      isMp3: false,
    );

    expect(AppController.isAudioFormat(mp3Format), isTrue);
    expect(AppController.isAudioFormat(mp4Format), isFalse);
    expect(AppController.categorizedDir('C:/Downloads/VeloGrab', isAudio: true).endsWith('Audio'), isTrue);
    expect(AppController.categorizedDir('C:/Downloads/VeloGrab', isAudio: false).endsWith('Video'), isTrue);
    expect(AppController.categorizedDir('C:/Downloads/VeloGrab/Audio', isAudio: true), 'C:/Downloads/VeloGrab/Audio');

    final tmpDir = await Directory.systemTemp.createTemp('velograb_cat_rx_');
    final rx = LanBeamReceiverServer();
    try {
      final started = await rx.start(outputDir: tmpDir.path, categorizeMedia: true);
      final client = HttpClient();
      try {
        for (final name in ['track.mp3', 'clip.mp4']) {
          final uri = Uri.parse('http://127.0.0.1:${started.port}${started.pushRoute}').replace(
            queryParameters: {'velograb_push': '1', 'name': name, 'size': '4'},
          );
          final req = await client.postUrl(uri);
          req.add(utf8.encode('test'));
          final resp = await req.close();
          expect(resp.statusCode, HttpStatus.ok);
          await resp.drain<void>();
        }
        expect(File('${tmpDir.path}${Platform.pathSeparator}Audio${Platform.pathSeparator}track.mp3').existsSync(), isTrue);
        expect(File('${tmpDir.path}${Platform.pathSeparator}Video${Platform.pathSeparator}clip.mp4').existsSync(), isTrue);
      } finally {
        client.close(force: true);
      }
    } finally {
      rx.dispose();
      await tmpDir.delete(recursive: true);
    }
  });

  test('ErrorFormatter maps technical errors into user-friendly explanations while keeping raw details', () {
    final sock = AppErrorFormatter.format(
      'SocketException: Connection timed out (errno = 110)',
      contextHint: 'Quick Radar',
    );
    expect(sock.title, 'Could Not Reach Device');
    expect(sock.userMessage.toLowerCase(), contains('same wi-fi'));
    expect(sock.technicalMessage, contains('SocketException'));

    final bt = AppErrorFormatter.format('BT_DISABLED: Bluetooth is turned off');
    expect(bt.title, 'Bluetooth Is Turned Off');
    expect(bt.technicalMessage, contains('BT_DISABLED'));

    final ig = AppErrorFormatter.format('PlatformException: This content requires login / cookies');
    expect(ig.title, 'Login or Cookies Required');
    expect(ig.hint, contains('cookies'));

    final declined = AppErrorFormatter.format('Transfer was declined by Pixel 9');
    expect(declined.title, 'Transfer Declined');

    expect(isPreviewableImagePath('C:/Downloads/VeloShare/photo.PNG'), isTrue);
    expect(isPreviewableImagePath('C:/Downloads/VeloShare/movie.mp4'), isFalse);
    expect(isPreviewableTextPath('C:/Downloads/VeloShare/notes.md'), isTrue);
  });

  test('QuickRadarLanService enforces 6-digit PIN pairing, blocks unpaired senders, and verifies SHA-256', () async {
    final tmpDir = await Directory.systemTemp.createTemp('velograb_radar_test_');
    final srcDir = Directory('${tmpDir.path}${Platform.pathSeparator}src')..createSync();
    final dstDir = Directory('${tmpDir.path}${Platform.pathSeparator}dst')..createSync();
    final srcFile = File('${srcDir.path}${Platform.pathSeparator}preview.png')
      ..writeAsBytesSync(List<int>.generate(2048, (i) => i % 251));

    final radar = QuickRadarLanService(localDeviceId: 'vg_receiver_pc');
    final trustedStore = <String, TrustedRadarDevice>{};
    final received = <VeloShareTransferItem>[];
    String simulatedTypedPin = '';
    bool allowNextOffer = false;

    try {
      final port = await radar.startVisibleReceiver(
        outputDir: dstDir.path,
        deviceName: 'Test-PC',
        allowNewPairing: true,
        trustedLookup: (id) => trustedStore[id],
        onPairRequest: (req) async {
          if (!QuickRadarLanService.verifyPairingPin(simulatedTypedPin, req.nonce, req.pinHash)) {
            return const QuickRadarPairDecision(accepted: false, reason: 'Incorrect PIN');
          }
          final secret = QuickRadarLanService.generateSharedSecret();
          final dev = TrustedRadarDevice(
            deviceId: req.requesterId,
            name: req.requesterName,
            platform: req.requesterPlatform,
            sharedSecret: secret,
            pairedAt: DateTime.now(),
          );
          trustedStore[dev.deviceId] = dev;
          return QuickRadarPairDecision(accepted: true, pairedDevice: dev, sharedSecret: secret);
        },
        onIncomingOffer: (offer) async => allowNextOffer,
        onItemReceived: (item) async => received.add(item),
      );
      final target = RadarDevice(
        id: 'wifi_vg_receiver_pc',
        deviceId: 'vg_receiver_pc',
        name: 'Test-PC',
        platform: 'windows',
        transport: RadarTransport.wifiFast,
        ip: '127.0.0.1',
        port: port,
        lastSeen: DateTime.now(),
      );

      final probed = await radar.probeDirectIp('127.0.0.1', port: port);
      // Same localDeviceId returns null (ignores self); a second scanner instance discovers it via /radar/info
      expect(probed, isNull);
      final scanner = QuickRadarLanService(localDeviceId: 'vg_sender_phone');
      try {
        final discovered = await scanner.probeDirectIp('127.0.0.1', port: port);
        expect(discovered, isNotNull);
        expect(discovered!.deviceId, 'vg_receiver_pc');
        expect(discovered.allowPairing, isTrue);
      } finally {
        await scanner.dispose();
      }

      // 1. Unpaired sender MUST be rejected with 401
      await expectLater(
        () => QuickRadarLanService.sendClipboardOverWifi(
          target: target,
          localDeviceId: 'vg_sender_phone',
          senderName: 'Test-Phone',
          sharedSecret: 'fake_secret',
          pin: '1234',
          text: 'Unpaired attempt',
        ),
        throwsException,
      );

      // 2. Wrong 6-digit PIN MUST fail pairing
      simulatedTypedPin = '000000';
      await expectLater(
        () => QuickRadarLanService.requestPairingOverWifi(
          target: target,
          localDeviceId: 'vg_sender_phone',
          localDeviceName: 'Test-Phone',
          pin: '482917',
        ),
        throwsException,
      );
      expect(trustedStore.isEmpty, isTrue);

      // 3. Matching 6-digit PIN pairs both devices cleanly
      simulatedTypedPin = '482917';
      final pairedPc = await QuickRadarLanService.requestPairingOverWifi(
        target: target,
        localDeviceId: 'vg_sender_phone',
        localDeviceName: 'Test-Phone',
        pin: '482917',
      );
      expect(pairedPc.deviceId, 'vg_receiver_pc');
      expect(pairedPc.sharedSecret.length, 64);
      expect(trustedStore.containsKey('vg_sender_phone'), isTrue);

      // 4. Declined offer from paired device must be rejected
      allowNextOffer = false;
      await expectLater(
        () => QuickRadarLanService.sendClipboardOverWifi(
          target: target,
          localDeviceId: 'vg_sender_phone',
          senderName: 'Test-Phone',
          sharedSecret: pairedPc.sharedSecret,
          pin: '1234',
          text: 'Blocked text',
        ),
        throwsException,
      );

      // 5. Accepted file + clipboard transfer from paired device succeeds & computes SHA-256
      allowNextOffer = true;
      await QuickRadarLanService.sendFilesOverWifi(
        target: target,
        localDeviceId: 'vg_sender_phone',
        senderName: 'Test-Phone',
        sharedSecret: pairedPc.sharedSecret,
        pin: '4321',
        filePaths: [srcFile.path],
      );
      await QuickRadarLanService.sendClipboardOverWifi(
        target: target,
        localDeviceId: 'vg_sender_phone',
        senderName: 'Test-Phone',
        sharedSecret: pairedPc.sharedSecret,
        pin: '4321',
        text: 'Radar hello!',
      );

      expect(received.any((i) => i.kind == 'file' && i.isVerified && i.title == 'preview.png'), isTrue);
      expect(received.any((i) => i.kind == 'clipboard' && i.textContent == 'Radar hello!'), isTrue);

      // 6. Resumable transfer test: seed a partial .part file with first 1000 bytes -> sender resumes remaining bytes & verifies SHA-256!
      final resumeSrc = File('${srcDir.path}${Platform.pathSeparator}resume_test.bin')
        ..writeAsBytesSync(List<int>.generate(4096, (i) => (i * 7) % 251));
      final tid = QuickRadarLanService.computeTransferId('resume_test.bin', 4096);
      final seededPart = File('${dstDir.path}${Platform.pathSeparator}.veloshare_$tid.part')
        ..writeAsBytesSync(resumeSrc.readAsBytesSync().sublist(0, 1000));
      expect(seededPart.lengthSync(), 1000);

      await QuickRadarLanService.sendFilesOverWifi(
        target: target,
        localDeviceId: 'vg_sender_phone',
        senderName: 'Test-Phone',
        sharedSecret: pairedPc.sharedSecret,
        pin: '9988',
        filePaths: [resumeSrc.path],
      );
      final resumedItem = received.firstWhere((i) => i.title == 'resume_test.bin');
      expect(resumedItem.isVerified, isTrue);
      expect(resumedItem.sizeBytes, 4096);
      expect(seededPart.existsSync(), isFalse);
    } finally {
      await radar.dispose();
      await tmpDir.delete(recursive: true);
    }
  });

  test('Multi-language AppStrings (EN/SI/TA) and Light/Dark AppTheme switch cleanly', () {
    expect(AppStrings.current, AppLanguage.en);
    expect(AppStrings.t('nav_settings'), 'Settings');

    AppStrings.setLanguage(AppLanguage.si);
    expect(AppStrings.t('nav_settings'), 'සැකසුම්');
    expect(AppStrings.t('resume_transfer'), contains('Resume'));

    AppStrings.setLanguage(AppLanguage.ta);
    expect(AppStrings.t('nav_settings'), 'அமைப்புகள்');

    AppStrings.setLanguage(AppLanguage.en);
    expect(AppStrings.t('nav_extract'), 'Extract');

    AppTheme.setBrightness(Brightness.dark);
    final darkBg = AppTheme.bg;
    final darkText = AppTheme.textPrimary;
    AppTheme.setBrightness(Brightness.light);
    expect(AppTheme.bg, isNot(equals(darkBg)));
    expect(AppTheme.textPrimary, isNot(equals(darkText)));
    AppTheme.setBrightness(Brightness.dark);

    final anchors = TourAnchors();
    for (final lang in AppLanguage.values) {
      AppStrings.setLanguage(lang);
      final desktopSteps = VeloSpotlightTour.buildFullSteps(anchors, isDesktopOverride: true);
      final mobileSteps = VeloSpotlightTour.buildFullSteps(anchors, isDesktopOverride: false);
      final settingsDesktopSteps = VeloSpotlightTour.buildPageSteps(anchors, 4, isDesktopOverride: true);
      final settingsMobileSteps = VeloSpotlightTour.buildPageSteps(anchors, 4, isDesktopOverride: false);
      expect(desktopSteps.length, 13);
      expect(mobileSteps.length, 12);
      expect(settingsDesktopSteps.length, 7);
      expect(settingsMobileSteps.length, 6);
      expect(settingsDesktopSteps.any((s) => s.targetKey == anchors.settingsBridgeTokenKey), isTrue);
      expect(settingsDesktopSteps.any((s) => s.targetKey == anchors.settingsEngineYtDlpKey), isTrue);
      expect(desktopSteps.first.title.isNotEmpty, isTrue);
    }
    AppStrings.setLanguage(AppLanguage.en);
  });

  test('Subtitle parsing, DownloadTask subtitle roundtrip, and SRT formatting work cleanly', () {
    final sampleJson = jsonEncode({
      'id': 'sub123',
      'title': 'Subtitle Demo',
      'duration': 60,
      'extractor_key': 'Youtube',
      'subtitles': {
        'en': [
          {'ext': 'vtt', 'name': 'English'}
        ],
        'live_chat': [
          {'ext': 'json'}
        ],
      },
      'automatic_captions': {
        'en': [
          {'ext': 'vtt', 'name': 'English (auto)'}
        ],
        'si': [
          {'ext': 'vtt', 'name': 'Sinhala'}
        ],
        'ta': [
          {'ext': 'vtt', 'name': 'Tamil'}
        ],
      },
      'formats': [
        {
          'format_id': '22',
          'ext': 'mp4',
          'height': 720,
          'vcodec': 'avc1',
          'acodec': 'mp4a',
        }
      ],
    });

    final info = parseYtDlpJson(sampleJson, 'https://youtu.be/sub123');
    expect(info.subtitles.length, 3);
    expect(info.subtitles.first.code, 'en');
    expect(info.subtitles.first.isAuto, isFalse);
    expect(info.subtitles.any((s) => s.code == 'si' && s.isAuto), isTrue);
    expect(info.subtitles.any((s) => s.code == 'live_chat'), isFalse);

    final task = DownloadTask(
      id: 'sub_task',
      url: 'https://youtu.be/sub123',
      title: 'Subtitle Demo',
      thumbnail: null,
      platform: 'YouTube',
      formatLabel: '720p MP4',
      ext: 'mp4',
      subtitleLang: 'en',
      embedSubtitles: true,
      generateAiSubtitles: true,
      aiSubtitleLang: 'si',
      trimStartSec: 15,
      trimEndSec: 95,
      subtitlePath: 'C:/Downloads/Video/Subtitle Demo.en.srt',
    );
    expect(task.hasTrim, isTrue);
    final restored = DownloadTask.fromJson(task.toJson());
    expect(restored.subtitleLang, 'en');
    expect(restored.embedSubtitles, isTrue);
    expect(restored.generateAiSubtitles, isTrue);
    expect(restored.aiSubtitleLang, 'si');
    expect(restored.trimStartSec, 15);
    expect(restored.trimEndSec, 95);
    expect(restored.hasTrim, isTrue);
    expect(restored.subtitlePath, 'C:/Downloads/Video/Subtitle Demo.en.srt');

    AppTheme.setLiteMode(true);
    expect(AppTheme.liteMode, isTrue);
    AppTheme.setLiteMode(false);
    expect(AppTheme.liteMode, isFalse);

    expect(SubtitleAiService.formatSrtTimestamp(0), '00:00:00,000');
    expect(SubtitleAiService.formatSrtTimestamp(3661.25), '01:01:01,250');
    final srt = SubtitleAiService.segmentsToSrt([
      {'start': 0.5, 'end': 3.2, 'text': 'Hello VeloGrab!'},
      {'start': 3.5, 'end': 6.0, 'text': 'Subtitles ready.'},
    ]);
    expect(srt, contains('00:00:00,500 --> 00:00:03,200'));
    expect(srt, contains('Hello VeloGrab!'));
    expect(srt, contains('2\n00:00:03,500 --> 00:00:06,000'));

    final wordCues = SubtitleAiService.buildTimedCues({
      'words': [
        {'word': 'Hola', 'start': 1.0, 'end': 1.4},
        {'word': 'amigos.', 'start': 1.45, 'end': 2.0},
        {'word': 'Bienvenidos', 'start': 3.5, 'end': 4.1},
      ],
    });
    expect(wordCues.length, 2);
    expect(wordCues.first['text'], 'Hola amigos.');
    expect(wordCues.first['start'], 1.0);
    expect(wordCues.last['start'], 3.5);
    expect(SubtitleAiService.normalizeLangCode('Sinhala'), 'si');
    expect(SubtitleAiService.normalizeLangCode('English'), 'en');

    final sensitiveInfo = MediaInfo(
      url: 'https://www.pornhub.com/view_video.php?viewkey=demo',
      webpageUrl: 'https://www.pornhub.com/view_video.php?viewkey=demo',
      id: 'demo',
      title: 'Private Demo Sample Title',
      thumbnail: null,
      duration: 120,
      durationString: '2:00',
      uploader: 'Creator',
      channelUrl: '',
      viewCount: null,
      likeCount: null,
      commentCount: null,
      uploadDate: null,
      description: null,
      maxResolution: '1080p',
      platform: 'PornHub',
      videoFormats: const [],
      audioFormats: const [],
    );
    expect(AppController.isSensitiveMedia(sensitiveInfo), isTrue);
    expect(AppController.maskSensitiveTitle(sensitiveInfo.title), '*** *** *** ***');

    final ageRestrictedInfo = MediaInfo(
      url: 'https://obscure-unknown-site.example/v/999',
      webpageUrl: 'https://obscure-unknown-site.example/v/999',
      id: '999',
      title: 'Untagged Clip',
      thumbnail: null,
      duration: 60,
      durationString: '1:00',
      uploader: 'User',
      channelUrl: '',
      viewCount: null,
      likeCount: null,
      commentCount: null,
      uploadDate: null,
      description: null,
      maxResolution: '720p',
      platform: 'Web',
      videoFormats: const [],
      audioFormats: const [],
      ageLimit: 18,
    );
    expect(AppController.isSensitiveMedia(ageRestrictedInfo), isTrue);
  });

  test('LicenseService verifies genuine RSA-1024 keys, enforces device binding & gates 1080p-8K / 320k MP3', () {
    const validKey =
        'VGRB-VkVMT0dSQUJ8TElGfDk5OTkxMjMxfFZHLVRFU1QtMTIzNHw0QzZEMjA.'
        'ljeRD6LqnRP_4Glm-7bDgI6vZUM9JyYhMxD-MPtvucE9Nm_XQH-gJGP8kJhorzPYmWIxRHjcnLATnQ25d3L0mEe9NzvcaS-YgB4YNhCKDbzVKm1Xp93RJzLSFiJ2gPt9QQLUZmCrSoa9JfWS3ZtuJX6eCzsHWavUzYiLFPSX2ws';

    // Genuine key matches bound device
    final ok = LicenseService.verifyKey(validKey, localDeviceCode: 'VG-TEST-1234');
    expect(ok.valid, isTrue);
    expect(ok.isLifetime, isTrue);
    expect(ok.planCode, 'LIF');

    // Rejects wrong device
    final wrongDev = LicenseService.verifyKey(validKey, localDeviceCode: 'VG-9999-AAAA');
    expect(wrongDev.valid, isFalse);

    // Rejects forged/tampered signature
    final tampered = '${validKey.substring(0, validKey.length - 2)}ZZ';
    expect(LicenseService.verifyKey(tampered, localDeviceCode: 'VG-TEST-1234').valid, isFalse);

    // Format policy: 720p Free, 1080p-8K Pro; 192k MP3 Free, 320k MP3 Pro
    const fmt720 = MediaFormat(
      formatId: '22',
      formatSelector: '22',
      quality: '720p',
      label: '720p HD',
      badge: 'HD',
      resolution: '720p',
      height: 720,
      fps: 30,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: 'H.264',
      acodec: 'AAC',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: false,
    );
    const fmt1080 = MediaFormat(
      formatId: '137',
      formatSelector: '137+140',
      quality: '1080p',
      label: '1080p Full HD',
      badge: 'Full HD',
      resolution: '1080p',
      height: 1080,
      fps: 30,
      bitrate: null,
      ext: 'mp4',
      type: 'Video',
      vcodec: 'H.264',
      acodec: 'AAC',
      filesize: null,
      filesizeEstimated: true,
      needsMerge: true,
      isHls: false,
      isMp3: false,
    );
    expect(LicenseService.isFormatPro(fmt720), isFalse);
    expect(LicenseService.isFormatPro(fmt1080), isTrue);
  });

  test('4-stage SubtitleAiService pipeline: chunking with context, validation, and strict SRT reconstruction', () {
    // 1. Parse SRT preserving exact timestamps & sequence numbers
    const originalSrt = '''
1
00:00:01,250 --> 00:00:03,800
Wait, you're telling me he really left?

2
00:00:03,950 --> 00:00:06,400
Without even saying goodbye to anyone?

3
00:00:06,600 --> 00:00:09,750
Yeah, he packed his bags before sunrise.
''';
    final parsed = SubtitleAiService.parseSrt(originalSrt);
    expect(parsed.length, 3);
    expect(parsed[0].index, 1);
    expect(parsed[0].startStr, '00:00:01,250');
    expect(parsed[0].endStr, '00:00:03,800');
    expect(parsed[2].index, 3);
    expect(parsed[2].endStr, '00:00:09,750');

    // 2. Token/character-budgeted chunking with surrounding context windows for large movies (120 cues)
    final movieCues = List<SubtitleCue>.generate(
      120,
      (i) => SubtitleCue(
        index: i + 1,
        start: i * 3.0,
        end: i * 3.0 + 2.5,
        startStr: SubtitleAiService.formatSrtTimestamp(i * 3.0),
        endStr: SubtitleAiService.formatSrtTimestamp(i * 3.0 + 2.5),
        text: 'Dialogue line number ${i + 1} with realistic spoken movie conversation text.',
      ),
    );
    final chunks = SubtitleAiService.chunkCuesByBudget(movieCues, maxCues: 20, maxChars: 600, contextWindow: 3);
    expect(chunks.length, greaterThan(6));
    // All 120 cues covered exactly once in order
    final flattened = chunks.expand((c) => c.items).toList();
    expect(flattened.length, 120);
    expect(flattened.first.index, 1);
    expect(flattened.last.index, 120);
    // First chunk has no contextBefore, has 3 contextAfter; middle chunk has 3 before & 3 after
    expect(chunks.first.contextBefore, isEmpty);
    expect(chunks.first.contextAfter.length, 3);
    expect(chunks[1].contextBefore.length, 3);
    expect(chunks[1].contextAfter.length, 3);
    expect(chunks.last.contextAfter, isEmpty);

    // 3. Translation validation: Sinhala (si), Tamil (ta), and English passthrough (en)
    final siValid = SubtitleAiService.validateChunkTranslations(
      parsed,
      {
        '1': 'ඉන්න, ඔයා කියන්නේ එයා ඇත්තටම ගියා කියලද?',
        '2': 'කාටවත් සමුගන්නේවත් නැතුවද?',
        '3': 'ඔව්, එයා ඉර පායන්න කලින්ම බෑග් ටික ලෑස්ති කරගත්තා.',
      },
      'en',
      'si',
    );
    expect(siValid.failedItems, isEmpty);
    expect(siValid.accepted.length, 3);

    final taValid = SubtitleAiService.validateChunkTranslations(
      parsed,
      {
        '1': 'நில்லுங்கள், அவர் உண்மையிலேயே சென்றுவிட்டாரா?',
        '2': 'யாரிடமும் விடைபெறாமல் கூடவா?',
        '3': 'ஆம், சூரிய உதயத்திற்கு முன்பே அவர் தன் பைகளைத் தயார் செய்துவிட்டார்.',
      },
      'en',
      'ta',
    );
    expect(taValid.failedItems, isEmpty);
    expect(taValid.accepted.length, 3);

    // Reject missing, untranslated copy, and wrong-script Singlish
    final badSi = SubtitleAiService.validateChunkTranslations(
      parsed,
      {
        '1': "Wait, you're telling me he really left?", // untranslated copy
        '2': 'katavath samugannevath nathuvada?', // Romanized Singlish (wrong script)
        // '3' missing
      },
      'en',
      'si',
    );
    expect(badSi.accepted, isEmpty);
    expect(badSi.failedItems.length, 3);
    expect(badSi.reasons['1'], 'untranslated_copy');
    expect(badSi.reasons['2'], 'wrong_script');
    expect(badSi.reasons['3'], 'missing');

    // Reject foreign script & Latin/Singlish leakage (Korean, Tamil, Vietnamese, Singlish) inside Sinhala
    final leakSi = SubtitleAiService.validateChunkTranslations(
      parsed,
      {
        '1': 'පොඩ්ඩක් ඉන්න 아니 ඔයා කියන්නේ', // Korean Hangul leak
        '2': 'මම Liyanawawa කියලා කිව්වා', // Latin/Singlish leak
        '3': 'ඔව් தமிழ் සහ tiếng Việt', // Tamil & Vietnamese leak
      },
      'en',
      'si',
    );
    expect(leakSi.accepted, isEmpty);
    expect(leakSi.reasons['1'], 'foreign_or_latin_leak');
    expect(leakSi.reasons['2'], 'foreign_or_latin_leak');
    expect(leakSi.reasons['3'], 'foreign_or_latin_leak');

    // Pure Sinhala with musical notes, dashes, asterisks, and digits must PASS
    final pureSiWithSymbols = SubtitleAiService.validateChunkTranslations(
      parsed.take(1).toList(),
      {'1': '♪ - *පොඩ්ඩක් ඉන්න, 100% හරි!* ♪'},
      'en',
      'si',
    );
    expect(pureSiWithSymbols.failedItems, isEmpty);
    expect(pureSiWithSymbols.accepted.length, 1);

    // Reject degenerate duplicate translations across distinct source lines
    final dupSi = SubtitleAiService.validateChunkTranslations(
      parsed,
      {
        '1': 'ඔව් එයා ගියා.',
        '2': 'ඔව් එයා ගියා.',
        '3': 'ඔව්, එයා ඉර පායන්න කලින්ම ගියා.',
      },
      'en',
      'si',
    );
    expect(dupSi.reasons['1'], 'duplicate_translation');
    expect(dupSi.reasons['2'], 'duplicate_translation');
    expect(dupSi.accepted.containsKey('3'), isTrue);

    // 4. Strict SRT reconstruction preserves exact original timestamps & 1..N sequence numbers
    final rebuilt = SubtitleAiService.reconstructSrt(parsed, siValid.accepted);
    expect(rebuilt, contains('1\n00:00:01,250 --> 00:00:03,800\nඉන්න, ඔයා කියන්නේ එයා ඇත්තටම ගියා කියලද?'));
    expect(rebuilt, contains('2\n00:00:03,950 --> 00:00:06,400\nකාටවත් සමුගන්නේවත් නැතුවද?'));
    expect(rebuilt, contains('3\n00:00:06,600 --> 00:00:09,750\nඔව්, එයා ඉර පායන්න කලින්ම බෑග් ටික ලෑස්ති කරගත්තා.'));
  });

  test('Batch .txt link parser and extended Privacy Shield helpers work cleanly', () {
    const sampleTxt = '''
# My batch links
https://www.youtube.com/watch?v=abc123
// commented out https://example.com/ignored

Check this out: https://youtu.be/xyz789,
https://www.youtube.com/watch?v=abc123
not-a-valid-link
https://vimeo.com/123456
''';
    final links = AppController.parseLinksFromText(sampleTxt);
    expect(links, [
      'https://www.youtube.com/watch?v=abc123',
      'https://youtu.be/xyz789',
      'https://vimeo.com/123456',
    ]);

    expect(AppController.isSensitiveUrl('https://www.pornhub.com/view_video.php?viewkey=123'), isTrue);
    expect(AppController.isSensitiveUrl('https://example.com/videos/18+-nsfw-clip'), isTrue);
    expect(AppController.isSensitiveUrl('https://www.youtube.com/watch?v=abc123'), isFalse);
    expect(AppController.maskSensitiveUrl('https://www.pornhub.com/view_video.php?viewkey=123'), 'https://••••••••••/••••••');

    final sensTask = DownloadTask(
      id: 'st1',
      url: 'https://www.xvideos.com/video123/demo',
      title: 'Explicit Sample Title',
      thumbnail: null,
      platform: 'Web',
      formatLabel: '720p MP4',
      ext: 'mp4',
      isPrivate: false,
    );
    expect(AppController.isSensitiveTask(sensTask), isTrue);

    final normalTask = DownloadTask(
      id: 'nt1',
      url: 'https://www.youtube.com/watch?v=abc123',
      title: 'Flutter Tutorial',
      thumbnail: null,
      platform: 'YouTube',
      formatLabel: '720p MP4',
      ext: 'mp4',
    );
    expect(AppController.isSensitiveTask(normalTask), isFalse);
  });

  test('HTML VTT/SRT subtitle scanner and VTT-to-SRT converter preserve tracks and timestamps', () {
    const sampleHtml = r'''
      {"subtitles":[
        "https:\/\/thumb-nss.xhcdn.com\/a\/abc\/031\/sw_es_1.vtt.v1792673045",
        "https:\/\/thumb-nss.xhcdn.com\/a\/def\/031\/sw_en_1.vtt.v1792673129",
        "https:\/\/thumb-nss.xhcdn.com\/a\/ghi\/031\/sw_ja_1.vtt.v1792673000",
        "https:\/\/cdn.example.com\/storyboard.vtt"
      ]}
    ''';
    final tracks = SubtitleAiService.parseHtmlSubtitles(sampleHtml);
    expect(tracks.length, 3);
    expect(tracks.first.code, 'en'); // English prioritized first
    expect(tracks.first.name, 'English');
    expect(tracks.first.url, contains('sw_en_1.vtt'));
    expect(tracks.any((t) => t.code == 'es' && t.name == 'Spanish'), isTrue);
    expect(tracks.any((t) => t.code == 'ja' && t.name == 'Japanese'), isTrue);

    const sampleVtt = '''WEBVTT

00:01.250 --> 00:03.800 align:start position:0%
<i>Hello</i> there!

00:04.000 --> 00:06.500
How are you doing?
''';
    final srt = SubtitleAiService.convertVttToSrt(sampleVtt);
    expect(srt, contains('1\n00:00:01,250 --> 00:00:03,800\nHello there!'));
    expect(srt, contains('2\n00:00:04,000 --> 00:00:06,500\nHow are you doing?'));
  });

  test('BatchVideoSelection.pickMatchingFormat selects closest video resolution or MP3 bitrate', () {
    final sample = jsonEncode({
      'id': 'b1',
      'title': 'Batch Sample',
      'extractor_key': 'Youtube',
      'duration': 120,
      'formats': [
        {'format_id': '137', 'ext': 'mp4', 'height': 1080, 'vcodec': 'avc1', 'acodec': 'none', 'filesize': 40000000},
        {'format_id': '22', 'ext': 'mp4', 'height': 720, 'vcodec': 'avc1', 'acodec': 'mp4a', 'filesize': 20000000},
        {'format_id': '18', 'ext': 'mp4', 'height': 360, 'vcodec': 'avc1', 'acodec': 'mp4a', 'filesize': 8000000},
        {'format_id': '140', 'ext': 'm4a', 'vcodec': 'none', 'acodec': 'mp4a', 'abr': 128, 'filesize': 2000000},
      ],
    });
    final media = parseYtDlpJson(sample, 'https://youtu.be/b1');

    final p720 = BatchVideoSelection.pickMatchingFormat(media, '720p');
    expect(p720.mode, 'video');
    expect(p720.format?.height, 720);

    final pMp3 = BatchVideoSelection.pickMatchingFormat(media, 'mp3_320');
    expect(pMp3.mode, 'audio');
    expect(pMp3.format?.isMp3, isTrue);
    expect(pMp3.format?.mp3Bitrate, 320);
  });
}
