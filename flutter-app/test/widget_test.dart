import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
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
}
