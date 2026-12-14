import 'dart:convert';
import 'dart:isolate';
import '../models/media_info.dart';

/// Top-level helper so Isolate.run() only captures pure String arguments,
/// never an enclosing class instance or dart:io Process handle.
Future<MediaInfo> parseYtDlpJsonAsync(String rawJson, String originalUrl) {
  return Isolate.run(() => parseYtDlpJson(rawJson, originalUrl));
}

Future<PlaylistInfo> parsePlaylistJsonAsync(String rawJson, String originalUrl) {
  return Isolate.run(() => parsePlaylistJson(rawJson, originalUrl));
}

/// Detects whether a pasted URL is a YouTube / YouTube Music playlist link.
bool isYouTubePlaylistUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null) return false;
  final host = uri.host.toLowerCase();
  final isYt = host.contains('youtube.com') || host == 'youtu.be';
  if (!isYt) return false;

  final listId = uri.queryParameters['list']?.trim() ?? '';
  if (listId.isEmpty) return false;

  final path = uri.path.toLowerCase();
  if (path.contains('/playlist')) return true;

  // For watch?v=...&list=... links, treat real playlists/albums as playlists
  // while avoiding single-video radio mixes unless explicitly /playlist.
  final upper = listId.toUpperCase();
  if (upper.startsWith('PL') ||
      upper.startsWith('OLAK') ||
      upper.startsWith('UU') ||
      upper.startsWith('FL') ||
      upper.startsWith('LL') ||
      upper.startsWith('RDCLAK')) {
    return true;
  }
  return false;
}

/// If a playlist URL also points to a specific watch video (watch?v=ID&list=PL...),
/// returns the clean single-video URL so the user can switch in one tap.
String? extractSingleVideoUrlFromPlaylistLink(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null) return null;
  final host = uri.host.toLowerCase();
  if (host == 'youtu.be' && uri.pathSegments.isNotEmpty) {
    final vid = uri.pathSegments.first.trim();
    if (vid.isNotEmpty) return 'https://www.youtube.com/watch?v=$vid';
  }
  if (host.contains('youtube.com')) {
    final vid = uri.queryParameters['v']?.trim() ?? '';
    if (vid.isNotEmpty) return 'https://www.youtube.com/watch?v=$vid';
  }
  return null;
}

/// Builds a canonical YouTube playlist URL when watch?v=...&list=PL... is passed,
/// ensuring yt-dlp always resolves the full playlist cleanly.
String canonicalPlaylistUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null) return rawUrl.trim();
  final listId = uri.queryParameters['list']?.trim() ?? '';
  if (listId.isNotEmpty && uri.host.toLowerCase().contains('youtube')) {
    final isMusic = uri.host.toLowerCase().startsWith('music.');
    return 'https://${isMusic ? 'music' : 'www'}.youtube.com/playlist?list=$listId';
  }
  return rawUrl.trim();
}

const _audioOnlyExts = {'mp3', 'm4a', 'aac', 'opus', 'ogg', 'wav', 'flac', 'weba'};

String formatFileSize(int? bytes, {bool estimated = false}) {
  if (bytes == null || bytes <= 0) return 'Auto size';
  const units = ['B', 'KB', 'MB', 'GB'];
  double size = bytes.toDouble();
  int idx = 0;
  while (size >= 1024 && idx < units.length - 1) {
    size /= 1024;
    idx++;
  }
  final prefix = estimated ? '~' : '';
  return '$prefix${size.toStringAsFixed(idx >= 2 ? 1 : 0)} ${units[idx]}';
}

/// Formats cumulative bandwidth / data usage cleanly as MB / GB / TB (0 -> "0 MB").
String formatDataUsage(int bytes) {
  if (bytes <= 0) return '0 MB';
  const kb = 1024.0;
  const mb = 1024.0 * 1024.0;
  const gb = 1024.0 * 1024.0 * 1024.0;
  const tb = 1024.0 * 1024.0 * 1024.0 * 1024.0;

  if (bytes >= tb) return '${(bytes / tb).toStringAsFixed(2)} TB';
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(2)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
  return '$bytes B';
}

String? formatCompactCount(int? count, [String suffix = '']) {
  if (count == null || count <= 0) return null;
  String formatted;
  if (count >= 1000000000) {
    formatted = '${(count / 1000000000).toStringAsFixed(1)}B';
  } else if (count >= 1000000) {
    formatted = '${(count / 1000000).toStringAsFixed(1)}M';
  } else if (count >= 1000) {
    formatted = '${(count / 1000).toStringAsFixed(1)}K';
  } else {
    formatted = count.toString();
  }
  return suffix.isEmpty ? formatted : '$formatted $suffix';
}

String? formatBitrate(int? kbps) {
  if (kbps == null || kbps <= 0) return null;
  if (kbps >= 1000) return '${(kbps / 1000).toStringAsFixed(1)} Mbps';
  return '$kbps kbps';
}

String? formatUploadDate(String? yyyymmdd) {
  if (yyyymmdd == null || yyyymmdd.length != 8) return null;
  final year = int.tryParse(yyyymmdd.substring(0, 4));
  final month = int.tryParse(yyyymmdd.substring(4, 6));
  final day = int.tryParse(yyyymmdd.substring(6, 8));
  if (year == null || month == null || day == null || month < 1 || month > 12) return null;
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[month - 1]} $day, $year';
}

String formatDuration(int seconds) {
  if (seconds <= 0) return '';
  final hrs = seconds ~/ 3600;
  final mins = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  String pad(int n) => n.toString().padLeft(2, '0');
  return hrs > 0 ? '$hrs:${pad(mins)}:${pad(secs)}' : '$mins:${pad(secs)}';
}

String sanitizeFileName(String raw) {
  final cleaned = raw
      .replaceAll(RegExp(r'[\\/:*?"<>|\r\n\t]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return 'media_${DateTime.now().millisecondsSinceEpoch}';
  return cleaned.length > 90 ? cleaned.substring(0, 90).trim() : cleaned;
}

String _normalizePlatform(String? extractorKey, String url) {
  final key = (extractorKey ?? '').toLowerCase();
  if (key.contains('youtube')) return 'YouTube';
  if (key.contains('facebook')) return 'Facebook';
  if (key.contains('instagram')) return 'Instagram';
  if (key.contains('tiktok')) return 'TikTok';
  if (key.contains('twitter') || key == 'x') return 'X / Twitter';
  if (key.contains('vimeo')) return 'Vimeo';
  if (key.contains('reddit')) return 'Reddit';
  if (key.contains('twitch')) return 'Twitch';
  if (key.contains('soundcloud')) return 'SoundCloud';
  if (key.contains('dailymotion')) return 'Dailymotion';
  if (extractorKey != null && extractorKey.isNotEmpty && key != 'generic') {
    return extractorKey;
  }
  final uri = Uri.tryParse(url);
  if (uri != null && uri.host.isNotEmpty) {
    return uri.host.replaceFirst(RegExp(r'^www\.'), '');
  }
  return 'Web';
}

String _friendlyCodec(String? codec) {
  final c = (codec ?? '').toLowerCase();
  if (c.isEmpty || c == 'none') return '';
  if (c.startsWith('avc1') || c.contains('h264')) return 'H.264';
  if (c.startsWith('vp9') || c.startsWith('vp09')) return 'VP9';
  if (c.startsWith('av01')) return 'AV1';
  if (c.startsWith('hev1') || c.startsWith('hvc1') || c.contains('h265') || c.contains('hevc')) {
    return 'HEVC';
  }
  if (c.startsWith('mp4a') || c.contains('aac')) return 'AAC';
  if (c.contains('opus')) return 'Opus';
  if (c.contains('vorbis')) return 'Vorbis';
  if (c.contains('mp3')) return 'MP3';
  if (c.contains('flac')) return 'FLAC';
  return c.split('.').first.toUpperCase();
}

String? _pickBestThumbnail(Map<String, dynamic> data) {
  final thumbs = data['thumbnails'];
  if (thumbs is List && thumbs.isNotEmpty) {
    final valid = thumbs
        .whereType<Map>()
        .where((t) => t['url'] is String && RegExp(r'^https?://', caseSensitive: false).hasMatch(t['url'] as String))
        .toList();
    if (valid.isNotEmpty) {
      valid.sort((a, b) {
        final areaA = ((a['width'] as num?)?.toInt() ?? 0) * ((a['height'] as num?)?.toInt() ?? 0);
        final areaB = ((b['width'] as num?)?.toInt() ?? 0) * ((b['height'] as num?)?.toInt() ?? 0);
        if (areaB != areaA) return areaB.compareTo(areaA);
        return ((b['preference'] as num?)?.toInt() ?? 0)
            .compareTo(((a['preference'] as num?)?.toInt() ?? 0));
      });
      return valid.first['url'] as String?;
    }
  }
  return data['thumbnail'] as String?;
}

({int? bytes, bool estimated}) _sizeInfo(Map<String, dynamic> f, int duration) {
  final exact = (f['filesize'] as num?)?.toInt();
  if (exact != null && exact > 0) return (bytes: exact, estimated: false);

  final approx = (f['filesize_approx'] as num?)?.toInt();
  if (approx != null && approx > 0) return (bytes: approx, estimated: true);

  final kbps = (f['tbr'] as num?)?.toDouble() ??
      (f['vbr'] as num?)?.toDouble() ??
      (f['abr'] as num?)?.toDouble();
  if (kbps != null && kbps > 0 && duration > 0) {
    return (bytes: ((kbps * 1000 * duration) / 8).round(), estimated: true);
  }
  return (bytes: null, estimated: true);
}

int _parseHeight(Map<String, dynamic> f) {
  final h = (f['height'] as num?)?.toInt();
  if (h != null && h > 0) return h;
  final text = '${f['format_note'] ?? ''} ${f['resolution'] ?? ''} ${f['format'] ?? ''} ${f['format_id'] ?? ''}';
  final m = RegExp(r'(\d{3,4})p', caseSensitive: false).firstMatch(text) ??
      RegExp(r'\d+x(\d{3,4})', caseSensitive: false).firstMatch(text);
  return m != null ? int.tryParse(m.group(1)!) ?? 0 : 0;
}

({String label, String badge}) _videoTier(int height) {
  if (height >= 4320) return (label: '8K Ultra HD', badge: '8K');
  if (height >= 2160) return (label: '4K Ultra HD', badge: '4K');
  if (height >= 1440) return (label: '2K Quad HD', badge: '2K');
  if (height >= 1080) return (label: 'Full HD', badge: 'Full HD');
  if (height >= 720) return (label: 'HD', badge: 'HD');
  if (height >= 480) return (label: 'Standard', badge: 'SD');
  if (height > 0) return (label: 'Data Saver', badge: 'Low');
  return (label: 'Video', badge: '');
}

bool _isAudioOnly(Map<String, dynamic> f) {
  final vcodec = f['vcodec'] as String?;
  if (vcodec == 'none') return true;
  final res = (f['resolution'] as String? ?? '').toLowerCase();
  if (res.contains('audio only')) return true;
  final ext = (f['ext'] as String? ?? '').toLowerCase();
  if (vcodec == null && f['height'] == null && f['width'] == null && _audioOnlyExts.contains(ext)) {
    return true;
  }
  return false;
}

bool _isVideo(Map<String, dynamic> f) {
  if (_isAudioOnly(f)) return false;
  final vcodec = f['vcodec'] as String?;
  if (vcodec != null && vcodec != 'none') return true;
  if (f['height'] != null || f['width'] != null || f['fps'] != null) return true;
  final ext = (f['ext'] as String? ?? '').toLowerCase();
  return !_audioOnlyExts.contains(ext);
}

double _scoreVideo(Map<String, dynamic> f) {
  double score = 0;
  final vcodec = (f['vcodec'] as String? ?? '').toLowerCase();
  final acodec = f['acodec'] as String?;
  final hasAudio = acodec != null && acodec != 'none';

  if (vcodec.startsWith('avc1') || vcodec.contains('h264')) {
    score += 45;
  } else if (vcodec.startsWith('vp9') || vcodec.startsWith('vp09')) {
    score += 25;
  } else if (vcodec.startsWith('hev1') || vcodec.startsWith('hvc1') || vcodec.contains('hevc')) {
    score += 20;
  } else if (vcodec.startsWith('av01')) {
    score += 15;
  }

  if (f['ext'] == 'mp4') score += 10;
  if (hasAudio) score += 12;
  final fps = (f['fps'] as num?)?.toDouble();
  if (fps != null) score += (fps > 60 ? 60 : fps) / 10;
  final tbr = (f['tbr'] as num?)?.toDouble();
  if (tbr != null) score += (tbr > 20000 ? 20000 : tbr) / 5000;
  if (f['filesize'] != null || f['filesize_approx'] != null) score += 2;
  return score;
}

MediaInfo parseYtDlpJson(String rawJson, String originalUrl) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Unexpected yt-dlp JSON response');
  }
  final data = decoded;
  final duration = (data['duration'] as num?)?.toInt() ?? 0;

  final rawList = data['formats'];
  final rawFormats = <Map<String, dynamic>>[];
  if (rawList is List && rawList.isNotEmpty) {
    for (final item in rawList) {
      if (item is Map) {
        rawFormats.add(Map<String, dynamic>.from(item));
      }
    }
  } else if (data['url'] != null) {
    final ext = (data['ext'] as String? ?? 'mp4').toLowerCase();
    rawFormats.add({
      'format_id': data['format_id'] ?? 'best',
      'ext': ext,
      'vcodec': data['vcodec'] ?? (_audioOnlyExts.contains(ext) ? 'none' : 'h264'),
      'acodec': data['acodec'] ?? 'aac',
      'height': data['height'],
      'width': data['width'],
      'fps': data['fps'],
      'tbr': data['tbr'],
      'vbr': data['vbr'],
      'abr': data['abr'],
      'filesize': data['filesize'],
      'filesize_approx': data['filesize_approx'],
      'format_note': data['format_note'] ?? data['resolution'],
      'resolution': data['resolution'],
      'protocol': data['protocol'],
    });
  }

  final usable = rawFormats.where((f) {
    if (f['format_id'] == null) return false;
    final ext = (f['ext'] as String? ?? '').toLowerCase();
    if (const {'mhtml', 'jpg', 'jpeg', 'png', 'webp'}.contains(ext)) return false;
    final note = (f['format_note'] as String? ?? '').toLowerCase();
    if (note.contains('storyboard')) return false;
    if (f['has_drm'] == true) return false;
    if (f['vcodec'] == 'none' && f['acodec'] == 'none') return false;
    return true;
  }).toList();

  final nativeAudios = usable
      .where((f) => _isAudioOnly(f) && f['acodec'] != 'none')
      .toList()
    ..sort((a, b) {
      final rateA = (a['abr'] as num?)?.toDouble() ?? (a['tbr'] as num?)?.toDouble() ?? 0;
      final rateB = (b['abr'] as num?)?.toDouble() ?? (b['tbr'] as num?)?.toDouble() ?? 0;
      return rateB.compareTo(rateA);
    });

  Map<String, dynamic>? bestM4a;
  for (final a in nativeAudios) {
    if (a['ext'] == 'm4a' || (a['acodec'] as String? ?? '').startsWith('mp4a')) {
      bestM4a = a;
      break;
    }
  }
  final bestAudioForMerge = bestM4a ?? (nativeAudios.isNotEmpty ? nativeAudios.first : null);
  final bestAudioSize = bestAudioForMerge != null
      ? _sizeInfo(bestAudioForMerge, duration)
      : (bytes: null, estimated: true);

  final videoBuckets = <String, Map<String, dynamic>>{};
  final unheighted = <Map<String, dynamic>>[];

  for (final f in usable) {
    if (!_isVideo(f)) continue;
    final height = _parseHeight(f);
    if (height > 0) {
      final fps = (f['fps'] as num?)?.toDouble() ?? 0;
      final key = '${height}_${fps >= 50 ? 'hi' : 'std'}';
      final existing = videoBuckets[key];
      if (existing == null || _scoreVideo(f) > _scoreVideo(existing)) {
        videoBuckets[key] = f;
      }
    } else {
      unheighted.add(f);
    }
  }

  final sortedVideos = videoBuckets.values.toList()
    ..sort((a, b) {
      final hDiff = _parseHeight(b).compareTo(_parseHeight(a));
      if (hDiff != 0) return hDiff;
      return ((b['fps'] as num?)?.toDouble() ?? 0).compareTo(((a['fps'] as num?)?.toDouble() ?? 0));
    });

  final videoFormats = <MediaFormat>[];

  for (final f in sortedVideos) {
    final rawId = f['format_id'].toString();
    final height = _parseHeight(f);
    final needsMerge = f['acodec'] == 'none' && nativeAudios.isNotEmpty;
    final isHls = (f['protocol'] as String? ?? '').toLowerCase().contains('m3u8');
    final fps = (f['fps'] as num?)?.round();
    final vSize = _sizeInfo(f, duration);
    final totalBytes = vSize.bytes != null
        ? vSize.bytes! + (needsMerge && bestAudioSize.bytes != null ? bestAudioSize.bytes! : 0)
        : null;
    final estimated = vSize.estimated || (needsMerge && bestAudioSize.estimated);
    final tier = _videoTier(height);
    final qualityTag = (fps != null && fps >= 50) ? '${height}p$fps' : '${height}p';
    final bitrate = (f['tbr'] as num?)?.round() ?? (f['vbr'] as num?)?.round();
    final w = (f['width'] as num?)?.toInt();
    final h = (f['height'] as num?)?.toInt();

    final selector = needsMerge
        ? '$rawId+bestaudio[ext=m4a]/$rawId+bestaudio/best'
        : '$rawId/best';

    videoFormats.add(MediaFormat(
      formatId: needsMerge ? '${rawId}_merged' : (isHls ? '${rawId}_hls' : rawId),
      formatSelector: selector,
      quality: qualityTag,
      label: '${tier.label} ($qualityTag)',
      badge: tier.badge,
      resolution: (w != null && h != null) ? '${w}x$h' : '${height}p',
      height: height,
      fps: fps,
      bitrate: bitrate,
      ext: (needsMerge || isHls) ? 'mp4' : (f['ext'] as String? ?? 'mp4'),
      type: 'Video',
      vcodec: _friendlyCodec(f['vcodec'] as String?).isEmpty ? 'H.264' : _friendlyCodec(f['vcodec'] as String?),
      acodec: needsMerge
          ? (_friendlyCodec(bestAudioForMerge?['acodec'] as String?).isEmpty
              ? 'AAC'
              : _friendlyCodec(bestAudioForMerge?['acodec'] as String?))
          : (_friendlyCodec(f['acodec'] as String?).isEmpty ? 'AAC' : _friendlyCodec(f['acodec'] as String?)),
      filesize: totalBytes,
      filesizeEstimated: estimated,
      needsMerge: needsMerge,
      isHls: isHls,
      isMp3: false,
    ));
  }

  final seenUnheighted = <String>{};
  unheighted.sort((a, b) => _scoreVideo(b).compareTo(_scoreVideo(a)));
  for (int i = 0; i < unheighted.length; i++) {
    final f = unheighted[i];
    final rawId = f['format_id'].toString();
    final note = (f['format_note']?.toString() ?? '').trim();
    final res = (f['resolution']?.toString() ?? '').trim();
    final validNote = note.isNotEmpty && note.toLowerCase() != 'unknown' ? note : '';
    final validRes = res.isNotEmpty && res.toLowerCase() != 'unknown' ? res : '';
    final tbr = (f['tbr'] as num?)?.round();
    final labelBase = validNote.isNotEmpty
        ? validNote
        : (validRes.isNotEmpty ? validRes : (tbr != null && tbr > 0 ? '$rawId (${formatBitrate(tbr)})' : rawId));
    final dedupeKey = '${rawId.toLowerCase()}_${f['ext'] ?? 'mp4'}';
    if (!seenUnheighted.add(dedupeKey)) continue;

    final needsMerge = f['acodec'] == 'none' && nativeAudios.isNotEmpty;
    final isHls = (f['protocol'] as String? ?? '').toLowerCase().contains('m3u8');
    final sizeInfo = _sizeInfo(f, duration);
    final totalBytes = sizeInfo.bytes != null
        ? sizeInfo.bytes! + (needsMerge && bestAudioSize.bytes != null ? bestAudioSize.bytes! : 0)
        : null;

    videoFormats.add(MediaFormat(
      formatId: needsMerge ? '${rawId}_merged' : (isHls ? '${rawId}_hls' : rawId),
      formatSelector: needsMerge ? '$rawId+bestaudio[ext=m4a]/$rawId+bestaudio/best' : '$rawId/best',
      quality: labelBase,
      label: labelBase,
      badge: i == 0 ? 'HD' : (labelBase.toUpperCase() == 'SD' ? 'SD' : ''),
      resolution: (f['resolution'] as String?) ?? '',
      height: 0,
      fps: (f['fps'] as num?)?.round(),
      bitrate: (f['tbr'] as num?)?.round(),
      ext: (needsMerge || isHls) ? 'mp4' : (f['ext'] as String? ?? 'mp4'),
      type: 'Video',
      vcodec: _friendlyCodec(f['vcodec'] as String?).isEmpty ? 'H.264' : _friendlyCodec(f['vcodec'] as String?),
      acodec: needsMerge ? 'AAC' : (_friendlyCodec(f['acodec'] as String?).isEmpty ? 'AAC' : _friendlyCodec(f['acodec'] as String?)),
      filesize: totalBytes,
      filesizeEstimated: sizeInfo.estimated,
      needsMerge: needsMerge,
      isHls: isHls,
      isMp3: false,
    ));
  }

  if (videoFormats.length > 1) {
    final top = videoFormats.first;
    videoFormats.insert(
      0,
      MediaFormat(
        formatId: 'best_auto',
        formatSelector: 'bestvideo[vcodec^=avc1]+bestaudio[ext=m4a]/bestvideo[ext=mp4]+bestaudio[ext=m4a]/bestvideo+bestaudio/best',
        quality: 'Best (${top.quality})',
        label: 'Best Quality • ${top.label}',
        badge: 'Recommended',
        resolution: top.resolution,
        height: top.height,
        fps: top.fps,
        bitrate: top.bitrate,
        ext: 'mp4',
        type: 'Video',
        vcodec: top.vcodec,
        acodec: top.acodec,
        filesize: top.filesize,
        filesizeEstimated: top.filesizeEstimated,
        needsMerge: true,
        isHls: false,
        isMp3: false,
      ),
    );
  }

  int? estMp3(int kbps) => duration > 0 ? ((duration * kbps * 1000) / 8).round() : null;

  final audioFormats = <MediaFormat>[
    MediaFormat(
      formatId: 'mp3_320',
      formatSelector: 'bestaudio/best',
      quality: '320 kbps',
      label: 'MP3 Studio Quality (320 kbps)',
      badge: 'Best MP3',
      resolution: '',
      height: 0,
      fps: null,
      bitrate: 320,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: estMp3(320),
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 320,
    ),
    MediaFormat(
      formatId: 'mp3_256',
      formatSelector: 'bestaudio/best',
      quality: '256 kbps',
      label: 'MP3 Ultra High (256 kbps)',
      badge: 'High',
      resolution: '',
      height: 0,
      fps: null,
      bitrate: 256,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: estMp3(256),
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 256,
    ),
    MediaFormat(
      formatId: 'mp3_192',
      formatSelector: 'bestaudio/best',
      quality: '192 kbps',
      label: 'MP3 High Quality (192 kbps)',
      badge: 'Recommended',
      resolution: '',
      height: 0,
      fps: null,
      bitrate: 192,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: estMp3(192),
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 192,
    ),
    MediaFormat(
      formatId: 'mp3_128',
      formatSelector: 'bestaudio/best',
      quality: '128 kbps',
      label: 'MP3 Standard (128 kbps)',
      badge: 'Compact',
      resolution: '',
      height: 0,
      fps: null,
      bitrate: 128,
      ext: 'mp3',
      type: 'Audio',
      vcodec: '',
      acodec: 'MP3',
      filesize: estMp3(128),
      filesizeEstimated: true,
      needsMerge: false,
      isHls: false,
      isMp3: true,
      mp3Bitrate: 128,
    ),
  ];

  final seenAudio = <String>{};
  for (final a in nativeAudios) {
    final ext = (a['ext'] as String? ?? 'm4a').toLowerCase();
    final codec = _friendlyCodec(a['acodec'] as String?).isEmpty
        ? ext.toUpperCase()
        : _friendlyCodec(a['acodec'] as String?);
    final abr = (a['abr'] as num?)?.round() ?? (a['tbr'] as num?)?.round() ?? 0;
    final key = '${ext}_${codec}_${abr > 96 ? 'hi' : 'lo'}';
    if (!seenAudio.add(key)) continue;

    final sizeInfo = _sizeInfo(a, duration);
    final rawId = a['format_id'].toString();
    audioFormats.add(MediaFormat(
      formatId: rawId,
      formatSelector: rawId,
      quality: abr > 0 ? '$abr kbps' : 'Original',
      label: 'Original ${ext.toUpperCase()} Audio${abr > 0 ? ' ($abr kbps)' : ''}',
      badge: seenAudio.length == 1 ? 'Fastest' : 'Original',
      resolution: '',
      height: 0,
      fps: null,
      bitrate: abr > 0 ? abr : null,
      ext: ext,
      type: 'Audio',
      vcodec: '',
      acodec: codec,
      filesize: sizeInfo.bytes,
      filesizeEstimated: sizeInfo.estimated,
      needsMerge: false,
      isHls: false,
      isMp3: false,
    ));
  }

  final topReal = videoFormats.where((v) => v.formatId != 'best_auto').firstOrNull ??
      videoFormats.firstOrNull;
  final rawDesc = (data['description'] as String? ?? '').trim();
  final desc = rawDesc.length > 500 ? '${rawDesc.substring(0, 500).trim()}…' : (rawDesc.isEmpty ? null : rawDesc);

  return MediaInfo(
    url: originalUrl,
    webpageUrl: (data['webpage_url'] as String?) ?? originalUrl,
    id: data['id']?.toString(),
    title: (data['title'] as String?)?.trim().isNotEmpty == true
        ? (data['title'] as String).trim()
        : 'Untitled Media',
    thumbnail: _pickBestThumbnail(data),
    duration: duration,
    durationString: (data['duration_string'] as String?) ?? formatDuration(duration),
    uploader: (data['uploader'] as String?) ??
        (data['channel'] as String?) ??
        (data['creator'] as String?) ??
        '',
    channelUrl: (data['channel_url'] as String?) ?? (data['uploader_url'] as String?) ?? '',
    viewCount: (data['view_count'] as num?)?.toInt(),
    likeCount: (data['like_count'] as num?)?.toInt(),
    commentCount: (data['comment_count'] as num?)?.toInt(),
    uploadDate: data['upload_date']?.toString(),
    description: desc,
    maxResolution: topReal?.quality,
    platform: _normalizePlatform(data['extractor_key'] as String? ?? data['extractor'] as String?, originalUrl),
    videoFormats: videoFormats,
    audioFormats: audioFormats,
    subtitles: _parseSubtitles(data),
    language: _detectVideoLanguage(data),
    ageLimit: (data['age_limit'] as num?)?.toInt() ?? 0,
    tags: _extractMediaTags(data),
  );
}

List<String> _extractMediaTags(Map<String, dynamic> data) {
  final out = <String>[];
  for (final key in const ['tags', 'categories']) {
    final raw = data[key];
    if (raw is List) {
      for (final item in raw) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty) out.add(s);
        if (out.length >= 40) return out;
      }
    }
  }
  return out;
}

String? _detectVideoLanguage(Map<String, dynamic> data) {
  final direct = (data['language'] as String? ?? '').trim();
  if (direct.isNotEmpty) return direct.split(RegExp(r'[-_]')).first.toLowerCase();
  // Fallback: check if YouTube automatic_captions has a `*-orig` track (the true spoken language!)
  final auto = data['automatic_captions'];
  if (auto is Map) {
    for (final k in auto.keys) {
      final key = k.toString().toLowerCase();
      if (key.endsWith('-orig')) {
        return key.substring(0, key.length - 5).split(RegExp(r'[-_]')).first;
      }
    }
  }
  return null;
}

const Map<String, String> _subtitleLanguageNames = {
  'en': 'English',
  'si': 'Sinhala',
  'ta': 'Tamil',
  'hi': 'Hindi',
  'es': 'Spanish',
  'fr': 'French',
  'de': 'German',
  'ja': 'Japanese',
  'ko': 'Korean',
  'ar': 'Arabic',
  'pt': 'Portuguese',
  'ru': 'Russian',
  'zh': 'Chinese',
  'it': 'Italian',
  'tr': 'Turkish',
  'id': 'Indonesian',
  'ur': 'Urdu',
};

const List<String> _prioritySubLangs = [
  'en', 'si', 'ta', 'hi', 'es', 'fr', 'de', 'ja', 'ko', 'ar', 'pt', 'ru', 'zh', 'it', 'tr', 'id', 'ur',
];

List<SubtitleTrack> _parseSubtitles(Map<String, dynamic> data) {
  final found = <String, SubtitleTrack>{};

  void ingest(dynamic rawMap, {required bool isAuto}) {
    if (rawMap is! Map) return;
    for (final entry in rawMap.entries) {
      final code = entry.key.toString().trim();
      if (code.isEmpty || code == 'live_chat') continue;
      final base = code.split(RegExp(r'[-_]')).first.toLowerCase();
      if (found.containsKey(base) && !found[base]!.isAuto) continue;
      if (found.containsKey(base) && isAuto) continue;

      String name = _subtitleLanguageNames[base] ?? code.toUpperCase();
      final val = entry.value;
      if (val is List && val.isNotEmpty && val.first is Map) {
        final rawName = (val.first as Map)['name']?.toString().trim() ?? '';
        if (rawName.isNotEmpty && rawName.length <= 28) {
          name = rawName.replaceAll(RegExp(r'\s*\(.*?\)'), '').trim();
        }
      }
      found[base] = SubtitleTrack(code: code, name: name.isEmpty ? code : name, isAuto: isAuto);
    }
  }

  ingest(data['subtitles'], isAuto: false);
  ingest(data['automatic_captions'], isAuto: true);

  final list = found.values.toList();
  list.sort((a, b) {
    final baseA = a.code.split(RegExp(r'[-_]')).first.toLowerCase();
    final baseB = b.code.split(RegExp(r'[-_]')).first.toLowerCase();
    final idxA = _prioritySubLangs.indexOf(baseA);
    final idxB = _prioritySubLangs.indexOf(baseB);
    final rankA = idxA == -1 ? 999 : idxA;
    final rankB = idxB == -1 ? 999 : idxB;
    if (rankA != rankB) return rankA.compareTo(rankB);
    if (a.isAuto != b.isAuto) return a.isAuto ? 1 : -1;
    return a.name.compareTo(b.name);
  });

  return list.length > 18 ? list.sublist(0, 18) : list;
}

PlaylistInfo parsePlaylistJson(String rawJson, String originalUrl) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('Unexpected yt-dlp playlist JSON response');
  }
  final data = decoded;
  final rawEntries = data['entries'];
  final entries = <PlaylistEntry>[];

  if (rawEntries is List) {
    int displayIdx = 0;
    for (final raw in rawEntries) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final title = (item['title'] as String? ?? '').trim();
      final id = (item['id']?.toString() ?? '').trim();

      // Skip unavailable / deleted placeholders
      if (title == '[Deleted video]' || title == '[Private video]') continue;

      String entryUrl = (item['webpage_url'] as String? ?? item['url'] as String? ?? '').trim();
      if (entryUrl.isEmpty && id.isNotEmpty) {
        entryUrl = 'https://www.youtube.com/watch?v=$id';
      } else if (entryUrl.isNotEmpty && !entryUrl.startsWith('http')) {
        entryUrl = 'https://www.youtube.com/watch?v=$entryUrl';
      }
      if (entryUrl.isEmpty) continue;

      displayIdx++;
      final duration = (item['duration'] as num?)?.toInt() ?? 0;
      String? thumb = _pickBestThumbnail(item);
      if ((thumb == null || thumb.isEmpty) && id.isNotEmpty) {
        thumb = 'https://i.ytimg.com/vi/$id/hqdefault.jpg';
      }

      entries.add(PlaylistEntry(
        index: displayIdx,
        id: id.isNotEmpty ? id : 'item_$displayIdx',
        title: title.isNotEmpty ? title : 'Video #$displayIdx',
        url: entryUrl,
        thumbnail: thumb,
        duration: duration,
        durationString: (item['duration_string'] as String?) ?? formatDuration(duration),
        uploader: (item['uploader'] as String?) ??
            (item['channel'] as String?) ??
            (data['uploader'] as String?) ??
            (data['channel'] as String?) ??
            '',
      ));
    }
  }

  final playlistThumb = _pickBestThumbnail(data) ??
      (entries.isNotEmpty ? entries.first.thumbnail : null);

  return PlaylistInfo(
    url: originalUrl,
    id: (data['id']?.toString() ?? '').trim(),
    title: (data['title'] as String?)?.trim().isNotEmpty == true
        ? (data['title'] as String).trim()
        : 'YouTube Playlist',
    uploader: (data['uploader'] as String?) ??
        (data['channel'] as String?) ??
        '',
    platform: _normalizePlatform(
      data['extractor_key'] as String? ?? data['extractor'] as String?,
      originalUrl,
    ),
    thumbnail: playlistThumb,
    entries: entries,
  );
}
