import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_downloader/models/media_info.dart';
import 'package:media_downloader/services/desktop_bridge.dart';
import 'package:media_downloader/services/format_parser.dart';
import 'package:media_downloader/services/smart_web_extractor.dart';
import 'package:media_downloader/services/update_checker.dart';
import 'package:media_downloader/ui/app_theme.dart';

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

  test('DesktopBridge.parseIncomingArgUrl parses velograb:// protocol links and raw URLs', () {
    expect(
      DesktopBridge.parseIncomingArgUrl(['velograb://extract?url=https%3A%2F%2Fyoutu.be%2Fabc123']),
      'https://youtu.be/abc123',
    );
    expect(
      DesktopBridge.parseIncomingArgUrl(['https://www.youtube.com/watch?v=xyz']),
      'https://www.youtube.com/watch?v=xyz',
    );
    expect(DesktopBridge.parseIncomingArgUrl(['--some-flag']), isNull);
  });
}
