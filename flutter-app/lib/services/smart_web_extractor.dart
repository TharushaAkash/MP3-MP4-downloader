import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/media_info.dart';
import 'format_parser.dart';

/// Pure-Dart smart HTML/JSON + HLS (.m3u8) master playlist extractor.
/// Runs automatically as a fallback/enrichment when yt-dlp fails or returns
/// only an unknown-resolution generic stream (e.g. regional mirror domains
/// like xhaccess.com, xhamster mirrors, or sites exposing HLS master manifests).
class SmartWebExtractor {
  static const String browserUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// Returns true when yt-dlp returned no resolved video heights (typical of
  /// generic fallback on mirror domains).
  static bool needsEnrichment(MediaInfo info) {
    if (info.videoFormats.isEmpty) return true;
    return info.videoFormats.every((v) => v.height <= 0);
  }

  /// Highest resolved video height (0 if none).
  static int maxVideoHeight(MediaInfo info) {
    int maxH = 0;
    for (final v in info.videoFormats) {
      if (v.height > maxH) maxH = v.height;
    }
    return maxH;
  }

  /// Builds a full MediaInfo (expanding any master .m3u8 playlists) from streams
  /// captured by Android's silent Chromium WebView sniffer (e.g. Pornhub 720p/1080p).
  static Future<MediaInfo?> extractFromSniffedResult(
    String pageUrl,
    Map<String, dynamic> sniffed, {
    MediaInfo? fallbackMeta,
  }) async {
    final rawStreams = sniffed['streams'];
    if (rawStreams is! List || rawStreams.isEmpty) return null;

    final referer = (sniffed['referer'] as String?)?.trim().isNotEmpty == true
        ? (sniffed['referer'] as String).trim()
        : pageUrl;
    final ua = (sniffed['userAgent'] as String?)?.trim().isNotEmpty == true
        ? (sniffed['userAgent'] as String).trim()
        : browserUserAgent;
    final cookie = (sniffed['cookie'] as String?)?.trim() ?? '';
    final duration = fallbackMeta?.duration ?? 0;

    final foundFormats = <DiscoveredStream>[];
    final client = http.Client();
    try {
      for (final item in rawStreams) {
        if (item is! Map) continue;
        final u = (item['url']?.toString() ?? '').trim();
        if (!u.startsWith('http')) continue;
        final qualityStr = (item['quality']?.toString() ?? '').trim();
        final isHls = item['isHls'] == true || u.toLowerCase().contains('.m3u8');
        final isMaster = item['isMaster'] == true ||
            u.toLowerCase().contains('master.m3u8') ||
            (isHls && qualityStr.isEmpty);

        if (isHls && isMaster) {
          final masterUri = Uri.tryParse(u);
          if (masterUri != null) {
            try {
              final resp = await client.get(
                masterUri,
                headers: {
                  'User-Agent': ua,
                  'Referer': referer,
                  if (cookie.isNotEmpty) 'Cookie': cookie,
                  'Accept': '*/*',
                },
              ).timeout(const Duration(seconds: 12));
              if (resp.statusCode >= 200 && resp.statusCode < 400) {
                final text = utf8.decode(resp.bodyBytes, allowMalformed: true);
                if (text.contains('#EXTM3U')) {
                  final expanded = parseMasterM3u8(text, masterUri);
                  if (expanded.isNotEmpty) {
                    foundFormats.addAll(expanded);
                    continue;
                  }
                }
              }
            } catch (_) {}
          }
        }

        // Direct resolution stream (e.g., Pornhub get_media explicit 1080 / 720 / 480 entry)
        final qMatch = RegExp(r'(\d{3,4})').firstMatch(qualityStr) ??
            RegExp(r'(\d{3,4})p', caseSensitive: false).firstMatch(u);
        final height = qMatch != null ? (int.tryParse(qMatch.group(1)!) ?? 0) : 0;
        if (height >= 144) {
          foundFormats.add(DiscoveredStream(
            url: u,
            height: height,
            width: (height * 16) ~/ 9,
            bandwidthBps: null,
            fps: null,
            vcodec: _detectCodecFromUrl(u),
            isHls: isHls,
          ));
        }
      }
    } finally {
      client.close();
    }

    if (foundFormats.isEmpty) return null;

    final byHeight = <int, DiscoveredStream>{};
    for (final s in foundFormats) {
      final existing = byHeight[s.height];
      if (existing == null || _scoreStream(s) > _scoreStream(existing)) {
        byHeight[s.height] = s;
      }
    }
    final sorted = byHeight.values.toList()..sort((a, b) => b.height.compareTo(a.height));

    final videoFormats = <MediaFormat>[];
    for (int i = 0; i < sorted.length; i++) {
      final s = sorted[i];
      final tier = _tierForHeight(s.height);
      final qualityTag = s.height > 0 ? '${s.height}p' : 'HD';
      final resolution = (s.width > 0 && s.height > 0)
          ? '${s.width}x${s.height}'
          : qualityTag;
      final kbps = s.bandwidthBps != null && s.bandwidthBps! > 0
          ? (s.bandwidthBps! / 1000).round()
          : null;
      final estBytes = (s.bandwidthBps != null && s.bandwidthBps! > 0 && duration > 0)
          ? ((s.bandwidthBps! * duration) / 8).round()
          : null;

      videoFormats.add(MediaFormat(
        formatId: 'sniff_${s.height}_${s.isHls ? 'hls' : 'mp4'}_$i',
        formatSelector: 'best',
        quality: qualityTag,
        label: s.height > 0 ? '${tier.label} ($qualityTag)' : 'Direct Video',
        badge: tier.badge,
        resolution: resolution,
        height: s.height,
        fps: s.fps,
        bitrate: kbps,
        ext: 'mp4',
        type: 'Video',
        vcodec: s.vcodec,
        acodec: 'AAC',
        filesize: estBytes,
        filesizeEstimated: true,
        needsMerge: false,
        isHls: s.isHls,
        isMp3: false,
        directUrl: s.url,
      ));
    }

    if (videoFormats.length > 1) {
      final top = videoFormats.first;
      videoFormats.insert(
        0,
        MediaFormat(
          formatId: 'sniff_best_auto',
          formatSelector: 'best',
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
          filesizeEstimated: true,
          needsMerge: false,
          isHls: top.isHls,
          isMp3: false,
          directUrl: top.directUrl,
        ),
      );
    }

    final audioSource = sorted.last;
    int? estMp3(int kbps) => duration > 0 ? ((duration * kbps * 1000) / 8).round() : null;
    final audioFormats = (fallbackMeta != null && fallbackMeta.audioFormats.isNotEmpty)
        ? fallbackMeta.audioFormats
        : <MediaFormat>[
            for (final entry in const [
              (320, 'MP3 Studio Quality (320 kbps)', 'Best MP3'),
              (256, 'MP3 Ultra High (256 kbps)', 'High'),
              (192, 'MP3 High Quality (192 kbps)', 'Recommended'),
              (128, 'MP3 Standard (128 kbps)', 'Compact'),
            ])
              MediaFormat(
                formatId: 'sniff_mp3_${entry.$1}',
                formatSelector: 'bestaudio/best',
                quality: '${entry.$1} kbps',
                label: entry.$2,
                badge: entry.$3,
                resolution: '',
                height: 0,
                fps: null,
                bitrate: entry.$1,
                ext: 'mp3',
                type: 'Audio',
                vcodec: '',
                acodec: 'MP3',
                filesize: estMp3(entry.$1),
                filesizeEstimated: true,
                needsMerge: false,
                isHls: false,
                isMp3: true,
                mp3Bitrate: entry.$1,
                directUrl: audioSource.url,
              ),
          ];

    final topReal = videoFormats.where((v) => v.formatId != 'sniff_best_auto').firstOrNull ??
        videoFormats.firstOrNull;
    final host = Uri.tryParse(pageUrl)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? 'Web';

    final sniffTitle = (sniffed['title'] as String?)?.trim() ?? '';
    final sniffThumb = (sniffed['thumbnail'] as String?)?.trim() ?? '';

    return MediaInfo(
      url: pageUrl,
      webpageUrl: fallbackMeta?.webpageUrl ?? pageUrl,
      id: fallbackMeta?.id,
      title: (fallbackMeta?.title.isNotEmpty == true)
          ? fallbackMeta!.title
          : (sniffTitle.isNotEmpty ? sniffTitle : 'Untitled Video'),
      thumbnail: (fallbackMeta?.thumbnail?.isNotEmpty == true)
          ? fallbackMeta!.thumbnail
          : (sniffThumb.isNotEmpty ? sniffThumb : null),
      duration: duration,
      durationString: fallbackMeta?.durationString ?? formatDuration(duration),
      uploader: fallbackMeta?.uploader ?? '',
      channelUrl: fallbackMeta?.channelUrl ?? '',
      viewCount: fallbackMeta?.viewCount,
      likeCount: fallbackMeta?.likeCount,
      commentCount: fallbackMeta?.commentCount,
      uploadDate: fallbackMeta?.uploadDate,
      description: fallbackMeta?.description,
      maxResolution: topReal?.quality,
      platform: (fallbackMeta != null && fallbackMeta.platform.isNotEmpty) ? fallbackMeta.platform : host,
      videoFormats: videoFormats,
      audioFormats: audioFormats,
      referer: referer,
      userAgent: ua,
    );
  }

  /// Fetches the webpage HTML, parses embedded metadata + video streams,
  /// expands any master .m3u8 playlists into selectable HD/4K resolutions,
  /// and returns a MediaInfo ready for direct yt-dlp/FFmpeg download.
  static Future<MediaInfo?> extract(
    String pageUrl, {
    MediaInfo? fallbackMeta,
  }) async {
    final uri = Uri.tryParse(pageUrl.trim());
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      return null;
    }

    final client = http.Client();
    try {
      final response = await client.get(
        uri,
        headers: const {
          'User-Agent': browserUserAgent,
          'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'Accept-Language': 'en-US,en;q=0.9',
        },
      ).timeout(const Duration(seconds: 20));

      if (response.statusCode < 200 || response.statusCode >= 400) {
        return null;
      }

      final html = utf8.decode(response.bodyBytes, allowMalformed: true);
      if (html.trim().isEmpty) return null;

      final meta = _extractPageMeta(html, pageUrl, fallbackMeta);
      final foundFormats = <DiscoveredStream>[];

      // 1. Collect all .m3u8 URLs AND <source type="application/x-mpegURL"> HLS URLs
      //    (e.g. teenxy.com serves an HLS master playlist from .../12633_360p.mp4/?res=360p,720p)
      final m3u8Urls = _findMediaUrls(html, ext: 'm3u8')
        ..addAll(_findHtml5HlsSourceUrls(html, uri));
      // 2. Collect any direct .mp4 URLs (non-m3u8)
      final mp4Urls = _findMediaUrls(html, ext: 'mp4');
      if (meta.ldContentUrl != null && meta.ldContentUrl!.isNotEmpty) {
        if (meta.ldContentUrl!.toLowerCase().contains('.m3u8')) {
          m3u8Urls.add(meta.ldContentUrl!);
        } else if (meta.ldContentUrl!.toLowerCase().contains('.mp4')) {
          mp4Urls.add(meta.ldContentUrl!);
        }
      }

      // Expand up to 3 unique .m3u8 manifests
      for (final m3u8Url in m3u8Urls.take(3)) {
        final variants = await _parseM3u8Variants(
          client,
          m3u8Url,
          referer: pageUrl,
          duration: meta.duration,
        );
        foundFormats.addAll(variants);
      }

      // Also inspect direct MP4 links only when no HLS master variants were found,
      // avoiding short hover-preview/teaser .mp4 thumbnails overriding full HLS streams.
      if (foundFormats.isEmpty) {
        for (final mp4Url in mp4Urls.take(12)) {
          final lower = mp4Url.toLowerCase();
          if (lower.contains('preview') ||
              lower.contains('sprite') ||
              lower.contains('thumb') ||
              lower.contains('trailer') ||
              lower.contains('_t.mp4')) {
            continue;
          }
          final hMatch = RegExp(r'(\d{3,4})p', caseSensitive: false).firstMatch(mp4Url);
          final height = hMatch != null ? (int.tryParse(hMatch.group(1)!) ?? 0) : 0;
          if (height >= 144 || foundFormats.isEmpty) {
            foundFormats.add(DiscoveredStream(
              url: mp4Url,
              height: height,
              width: height > 0 ? ((height * 16) ~/ 9) : 0,
              bandwidthBps: null,
              fps: null,
              vcodec: _detectCodecFromUrl(mp4Url),
              isHls: false,
            ));
          }
        }
      }

      if (foundFormats.isEmpty) return null;

      // Deduplicate by height (prefer non-HLS MP4 or H.264 over AV1, then higher bandwidth)
      final byHeight = <int, DiscoveredStream>{};
      for (final s in foundFormats) {
        final existing = byHeight[s.height];
        if (existing == null || _scoreStream(s) > _scoreStream(existing)) {
          byHeight[s.height] = s;
        }
      }

      final sorted = byHeight.values.toList()
        ..sort((a, b) => b.height.compareTo(a.height));

      final videoFormats = <MediaFormat>[];
      for (int i = 0; i < sorted.length; i++) {
        final s = sorted[i];
        final tier = _tierForHeight(s.height);
        final qualityTag = s.height > 0 ? '${s.height}p' : 'HD';
        final resolution = (s.width > 0 && s.height > 0)
            ? '${s.width}x${s.height}'
            : (s.height > 0 ? '${s.height}p' : '');
        final kbps = s.bandwidthBps != null && s.bandwidthBps! > 0
            ? (s.bandwidthBps! / 1000).round()
            : null;
        final estBytes = (s.bandwidthBps != null && s.bandwidthBps! > 0 && meta.duration > 0)
            ? ((s.bandwidthBps! * meta.duration) / 8).round()
            : null;

        videoFormats.add(MediaFormat(
          formatId: 'smart_${s.height}_${s.isHls ? 'hls' : 'mp4'}_$i',
          formatSelector: 'best',
          quality: qualityTag,
          label: s.height > 0 ? '${tier.label} ($qualityTag)' : 'Direct Video',
          badge: tier.badge,
          resolution: resolution,
          height: s.height,
          fps: s.fps,
          bitrate: kbps,
          ext: 'mp4',
          type: 'Video',
          vcodec: s.vcodec,
          acodec: 'AAC',
          filesize: estBytes,
          filesizeEstimated: true,
          needsMerge: false,
          isHls: s.isHls,
          isMp3: false,
          directUrl: s.url,
        ));
      }

      if (videoFormats.length > 1) {
        final top = videoFormats.first;
        videoFormats.insert(
          0,
          MediaFormat(
            formatId: 'smart_best_auto',
            formatSelector: 'best',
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
            filesizeEstimated: true,
            needsMerge: false,
            isHls: top.isHls,
            isMp3: false,
            directUrl: top.directUrl,
          ),
        );
      }

      // Use lowest-res stream (fastest to download) for MP3 audio extraction
      final audioSourceStream = sorted.last;
      int? estMp3(int kbps) =>
          meta.duration > 0 ? ((meta.duration * kbps * 1000) / 8).round() : null;

      final audioFormats = <MediaFormat>[
        for (final entry in const [
          (320, 'MP3 Studio Quality (320 kbps)', 'Best MP3'),
          (256, 'MP3 Ultra High (256 kbps)', 'High'),
          (192, 'MP3 High Quality (192 kbps)', 'Recommended'),
          (128, 'MP3 Standard (128 kbps)', 'Compact'),
        ])
          MediaFormat(
            formatId: 'smart_mp3_${entry.$1}',
            formatSelector: 'bestaudio/best',
            quality: '${entry.$1} kbps',
            label: entry.$2,
            badge: entry.$3,
            resolution: '',
            height: 0,
            fps: null,
            bitrate: entry.$1,
            ext: 'mp3',
            type: 'Audio',
            vcodec: '',
            acodec: 'MP3',
            filesize: estMp3(entry.$1),
            filesizeEstimated: true,
            needsMerge: false,
            isHls: false,
            isMp3: true,
            mp3Bitrate: entry.$1,
            directUrl: audioSourceStream.url,
          ),
      ];

      final topReal = videoFormats.where((v) => v.formatId != 'smart_best_auto').firstOrNull ??
          videoFormats.firstOrNull;

      return MediaInfo(
        url: pageUrl,
        webpageUrl: pageUrl,
        id: fallbackMeta?.id,
        title: meta.title,
        thumbnail: meta.thumbnail,
        duration: meta.duration,
        durationString: formatDuration(meta.duration),
        uploader: meta.uploader,
        channelUrl: fallbackMeta?.channelUrl ?? '',
        viewCount: meta.viewCount ?? fallbackMeta?.viewCount,
        likeCount: meta.likeCount ?? fallbackMeta?.likeCount,
        commentCount: fallbackMeta?.commentCount,
        uploadDate: fallbackMeta?.uploadDate,
        description: meta.description ?? fallbackMeta?.description,
        maxResolution: topReal?.quality,
        platform: meta.platform,
        videoFormats: videoFormats,
        audioFormats: audioFormats,
        referer: pageUrl,
        userAgent: browserUserAgent,
      );
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Parses an HLS master or media playlist and extracts all resolution variants.
  static Future<List<DiscoveredStream>> _parseM3u8Variants(
    http.Client client,
    String m3u8Url, {
    required String referer,
    required int duration,
  }) async {
    final masterUri = Uri.tryParse(m3u8Url);
    if (masterUri == null) return const [];

    try {
      final resp = await client.get(
        masterUri,
        headers: {
          'User-Agent': browserUserAgent,
          'Referer': referer,
          'Accept': '*/*',
        },
      ).timeout(const Duration(seconds: 15));

      if (resp.statusCode < 200 || resp.statusCode >= 400) return const [];
      final text = utf8.decode(resp.bodyBytes, allowMalformed: true);
      if (!text.contains('#EXTM3U')) return const [];

      return parseMasterM3u8(text, masterUri);
    } catch (_) {
      return const [];
    }
  }

  /// Pure parser for HLS master playlist text (exposed for unit testing).
  static List<DiscoveredStream> parseMasterM3u8(String content, Uri baseUri) {
    final lines = const LineSplitter().convert(content);
    final variants = <DiscoveredStream>[];

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF:')) continue;

      final attrs = line.substring('#EXT-X-STREAM-INF:'.length);
      // Find next non-empty, non-comment URI line
      String? variantLine;
      for (int j = i + 1; j < lines.length; j++) {
        final candidate = lines[j].trim();
        if (candidate.isEmpty) continue;
        if (candidate.startsWith('#')) continue;
        variantLine = candidate;
        i = j;
        break;
      }
      if (variantLine == null) continue;

      final resolvedUrl = baseUri.resolve(variantLine).toString();
      final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)', caseSensitive: false).firstMatch(attrs);
      int width = resMatch != null ? (int.tryParse(resMatch.group(1)!) ?? 0) : 0;
      int height = resMatch != null ? (int.tryParse(resMatch.group(2)!) ?? 0) : 0;
      if (height == 0) {
        final hFromUrl = RegExp(r'(\d{3,4})p', caseSensitive: false).firstMatch(resolvedUrl);
        if (hFromUrl != null) {
          height = int.tryParse(hFromUrl.group(1)!) ?? 0;
        }
      }

      final avgBwMatch = RegExp(r'AVERAGE-BANDWIDTH=(\d+)', caseSensitive: false).firstMatch(attrs);
      final bwMatch = RegExp(r'(?:^|,)BANDWIDTH=(\d+)', caseSensitive: false).firstMatch(attrs);
      final bandwidth = int.tryParse(avgBwMatch?.group(1) ?? bwMatch?.group(1) ?? '');

      final fpsMatch = RegExp(r'FRAME-RATE=([\d.]+)', caseSensitive: false).firstMatch(attrs);
      final fps = fpsMatch != null ? double.tryParse(fpsMatch.group(1)!)?.round() : null;

      final codecsMatch = RegExp(r'CODECS="([^"]+)"', caseSensitive: false).firstMatch(attrs);
      final vcodec = _detectCodecFromString(codecsMatch?.group(1) ?? resolvedUrl);

      variants.add(DiscoveredStream(
        url: resolvedUrl,
        height: height,
        width: width,
        bandwidthBps: bandwidth,
        fps: fps,
        vcodec: vcodec,
        isHls: true,
      ));
    }

    // If it was already a single media playlist (not master), return it directly
    if (variants.isEmpty && content.contains('#EXTINF:')) {
      final hFromUrl = RegExp(r'(\d{3,4})p', caseSensitive: false).firstMatch(baseUri.toString());
      final height = hFromUrl != null ? (int.tryParse(hFromUrl.group(1)!) ?? 0) : 0;
      variants.add(DiscoveredStream(
        url: baseUri.toString(),
        height: height,
        width: height > 0 ? ((height * 16) ~/ 9) : 0,
        bandwidthBps: null,
        fps: null,
        vcodec: _detectCodecFromUrl(baseUri.toString()),
        isHls: true,
      ));
    }

    return variants;
  }

  static Set<String> _findMediaUrls(String html, {required String ext}) {
    final regex = RegExp(
      r'''https?:\\?/\\?/[^"'\s<>\\()]+?\.''' + ext + r'''(?:[^"'\s<>\\()]*)''',
      caseSensitive: false,
    );
    final results = <String>{};
    for (final m in regex.allMatches(html)) {
      final raw = m.group(0)!;
      final cleaned = raw
          .replaceAll(r'\/', '/')
          .replaceAll('&amp;', '&')
          .replaceAll(RegExp(r'\\+$'), '')
          .trim();
      if (cleaned.startsWith('http://') || cleaned.startsWith('https://')) {
        results.add(cleaned);
      }
    }
    return results;
  }

  /// Finds HTML5 `<source src="..." type="application/x-mpegURL">` or
  /// `application/vnd.apple.mpegurl` URLs even when the URL doesn't end in `.m3u8`.
  static Set<String> _findHtml5HlsSourceUrls(String html, Uri baseUri) {
    final results = <String>{};
    final sourceTagRegex = RegExp(r'<source\b[^>]*>', caseSensitive: false);
    final hlsTypeRegex = RegExp(r'''type\s*=\s*["'][^"']*(?:x-mpegurl|mpegurl)[^"']*["']''', caseSensitive: false);
    final srcRegex = RegExp(r'''src\s*=\s*["']([^"']+)["']''', caseSensitive: false);

    for (final tagMatch in sourceTagRegex.allMatches(html)) {
      final tag = tagMatch.group(0)!;
      if (!hlsTypeRegex.hasMatch(tag)) continue;
      final srcMatch = srcRegex.firstMatch(tag);
      final rawSrc = srcMatch?.group(1)?.replaceAll('&amp;', '&').trim() ?? '';
      if (rawSrc.isEmpty) continue;
      final resolved = baseUri.resolve(rawSrc).toString();
      if (resolved.startsWith('http://') || resolved.startsWith('https://')) {
        results.add(resolved);
      }
    }
    return results;
  }

  static _PageMeta _extractPageMeta(String html, String pageUrl, MediaInfo? fallback) {
    String title = fallback?.title ?? '';
    String? thumbnail = fallback?.thumbnail;
    int duration = fallback?.duration ?? 0;
    String uploader = fallback?.uploader ?? '';
    int? viewCount = fallback?.viewCount;
    int? likeCount = fallback?.likeCount;
    String? description = fallback?.description;
    String? ldContentUrl;

    // 1. Try JSON-LD VideoObject
    final ldRegex = RegExp(
      r'<script[^>]*type=["' "'" r']application/ld\+json["' "'" r'][^>]*>([\s\S]*?)</script>',
      caseSensitive: false,
    );
    for (final m in ldRegex.allMatches(html)) {
      final body = m.group(1)?.trim() ?? '';
      if (body.isEmpty) continue;
      try {
        final decoded = jsonDecode(body);
        final objects = decoded is List ? decoded : [decoded];
        for (final obj in objects) {
          if (obj is! Map) continue;
          final type = obj['@type']?.toString().toLowerCase() ?? '';
          if (type.contains('video')) {
            if (title.isEmpty || title == 'Untitled Media') {
              title = obj['name']?.toString().trim() ?? title;
            }
            if (thumbnail == null || thumbnail.isEmpty) {
              final t = obj['thumbnailUrl'];
              if (t is String) thumbnail = t;
              if (t is List && t.isNotEmpty) thumbnail = t.first?.toString();
            }
            if (duration <= 0 && obj['duration'] is String) {
              duration = _parseIsoDuration(obj['duration'] as String);
            }
            if (description == null || description.isEmpty) {
              description = obj['description']?.toString().trim();
            }
            final cu = obj['contentUrl']?.toString().trim();
            if (cu != null && cu.startsWith('http')) {
              ldContentUrl = cu;
            }
          }
        }
      } catch (_) {}
    }

    // 2. Try xHamster / mirror window.initials videoModel hints
    if (duration <= 0) {
      final durMatch = RegExp(r'"duration"\s*:\s*(\d{2,6})').firstMatch(html);
      if (durMatch != null) {
        duration = int.tryParse(durMatch.group(1)!) ?? 0;
      }
    }
    if (viewCount == null) {
      final viewsMatch = RegExp(r'"views"\s*:\s*(\d+)').firstMatch(html);
      if (viewsMatch != null) {
        viewCount = int.tryParse(viewsMatch.group(1)!);
      }
    }
    if (uploader.isEmpty) {
      final authorMatch = RegExp(r'"author"\s*:\s*\{[^}]*"name"\s*:\s*"([^"]+)"').firstMatch(html);
      if (authorMatch != null) {
        uploader = _unescapeJsonString(authorMatch.group(1)!);
      }
    }

    // 3. OpenGraph meta tags fallback
    if (title.isEmpty || title == 'Untitled Media') {
      title = _extractMetaTag(html, 'og:title') ??
          _extractHtmlTitle(html) ??
          'Untitled Video';
    }
    if (thumbnail == null || thumbnail.isEmpty) {
      thumbnail = _extractMetaTag(html, 'og:image');
    }
    if (description == null || description.isEmpty) {
      description = _extractMetaTag(html, 'og:description');
    }

    final host = Uri.tryParse(pageUrl)?.host.replaceFirst(RegExp(r'^www\.'), '') ?? 'Web';
    final platform = (fallback != null && fallback.platform.isNotEmpty && fallback.platform != 'Web')
        ? fallback.platform
        : host;

    return _PageMeta(
      title: _decodeHtmlEntities(title).trim(),
      thumbnail: thumbnail,
      duration: duration,
      uploader: _decodeHtmlEntities(uploader).trim(),
      viewCount: viewCount,
      likeCount: likeCount,
      description: description != null ? _decodeHtmlEntities(description).trim() : null,
      platform: platform,
      ldContentUrl: ldContentUrl,
    );
  }

  static String? _extractMetaTag(String html, String property) {
    final patterns = [
      RegExp('<meta[^>]+(?:property|name)=["\']$property["\'][^>]+content="([^"]+)"', caseSensitive: false),
      RegExp("<meta[^>]+(?:property|name)=[\"']$property[\"'][^>]+content='([^']+)'", caseSensitive: false),
      RegExp('<meta[^>]+content="([^"]+)"[^>]+(?:property|name)=["\']$property["\']', caseSensitive: false),
      RegExp("<meta[^>]+content='([^']+)'[^>]+(?:property|name)=[\"']$property[\"']", caseSensitive: false),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(html);
      if (m != null && (m.group(1)?.trim().isNotEmpty == true)) {
        return m.group(1)!.trim();
      }
    }
    return null;
  }

  static String? _extractHtmlTitle(String html) {
    final m = RegExp(r'<title[^>]*>([\s\S]*?)</title>', caseSensitive: false).firstMatch(html);
    return m?.group(1)?.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static int _parseIsoDuration(String iso) {
    final m = RegExp(r'PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?', caseSensitive: false).firstMatch(iso);
    if (m == null) return 0;
    final h = int.tryParse(m.group(1) ?? '0') ?? 0;
    final min = int.tryParse(m.group(2) ?? '0') ?? 0;
    final s = int.tryParse(m.group(3) ?? '0') ?? 0;
    return h * 3600 + min * 60 + s;
  }

  static String _decodeHtmlEntities(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
  }

  static String _unescapeJsonString(String input) {
    try {
      return jsonDecode('"$input"').toString();
    } catch (_) {
      return input;
    }
  }

  static String _detectCodecFromUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.av1.') || lower.contains('av01')) return 'AV1';
    if (lower.contains('h265') || lower.contains('hevc')) return 'HEVC';
    if (lower.contains('vp9')) return 'VP9';
    return 'H.264';
  }

  static String _detectCodecFromString(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('avc1') || lower.contains('h264')) return 'H.264';
    if (lower.contains('av01') || lower.contains('.av1.')) return 'AV1';
    if (lower.contains('hev1') || lower.contains('hvc1') || lower.contains('hevc')) return 'HEVC';
    if (lower.contains('vp9') || lower.contains('vp09')) return 'VP9';
    return 'H.264';
  }

  static double _scoreStream(DiscoveredStream s) {
    double score = 0;
    if (!s.isHls) score += 20;
    if (s.vcodec == 'H.264') score += 30;
    if (s.vcodec == 'HEVC') score += 15;
    if (s.vcodec == 'AV1') score += 10;
    if (s.bandwidthBps != null) score += (s.bandwidthBps! / 1000000.0).clamp(0, 15);
    return score;
  }

  static ({String label, String badge}) _tierForHeight(int height) {
    if (height >= 4320) return (label: '8K Ultra HD', badge: '8K');
    if (height >= 2160) return (label: '4K Ultra HD', badge: '4K');
    if (height >= 1440) return (label: '2K Quad HD', badge: '2K');
    if (height >= 1080) return (label: 'Full HD', badge: 'Full HD');
    if (height >= 720) return (label: 'HD', badge: 'HD');
    if (height >= 480) return (label: 'Standard', badge: 'SD');
    if (height > 0) return (label: 'Data Saver', badge: 'Low');
    return (label: 'Video', badge: '');
  }
}

class DiscoveredStream {
  final String url;
  final int height;
  final int width;
  final int? bandwidthBps;
  final int? fps;
  final String vcodec;
  final bool isHls;

  const DiscoveredStream({
    required this.url,
    required this.height,
    required this.width,
    required this.bandwidthBps,
    required this.fps,
    required this.vcodec,
    required this.isHls,
  });
}

class _PageMeta {
  final String title;
  final String? thumbnail;
  final int duration;
  final String uploader;
  final int? viewCount;
  final int? likeCount;
  final String? description;
  final String platform;
  final String? ldContentUrl;

  const _PageMeta({
    required this.title,
    required this.thumbnail,
    required this.duration,
    required this.uploader,
    required this.viewCount,
    required this.likeCount,
    required this.description,
    required this.platform,
    required this.ldContentUrl,
  });
}
