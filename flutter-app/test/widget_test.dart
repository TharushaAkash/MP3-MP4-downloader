import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_downloader/models/media_info.dart';
import 'package:media_downloader/services/format_parser.dart';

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
}
