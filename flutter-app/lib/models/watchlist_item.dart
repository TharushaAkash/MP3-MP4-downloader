class WatchlistVideo {
  final String id;
  final String title;
  final String url;
  final String? thumbnail;
  final String durationString;
  final String uploader;

  const WatchlistVideo({
    required this.id,
    required this.title,
    required this.url,
    required this.thumbnail,
    required this.durationString,
    required this.uploader,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'url': url,
        'thumbnail': thumbnail,
        'durationString': durationString,
        'uploader': uploader,
      };

  factory WatchlistVideo.fromJson(Map<String, dynamic> json) => WatchlistVideo(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? 'Video',
        url: json['url']?.toString() ?? '',
        thumbnail: json['thumbnail']?.toString(),
        durationString: json['durationString']?.toString() ?? '',
        uploader: json['uploader']?.toString() ?? '',
      );
}

class WatchlistItem {
  final String id;
  final String url;
  String title;
  String uploader;
  String? thumbnail;
  final String kind; // 'Channel' or 'Playlist'
  final DateTime addedAt;
  DateTime? lastCheckedAt;
  final List<String> seenVideoIds;
  List<WatchlistVideo> latestVideos;

  WatchlistItem({
    required this.id,
    required this.url,
    required this.title,
    required this.uploader,
    required this.thumbnail,
    required this.kind,
    DateTime? addedAt,
    this.lastCheckedAt,
    List<String>? seenVideoIds,
    List<WatchlistVideo>? latestVideos,
  })  : addedAt = addedAt ?? DateTime.now(),
        seenVideoIds = seenVideoIds ?? <String>[],
        latestVideos = latestVideos ?? <WatchlistVideo>[];

  List<WatchlistVideo> get newVideos =>
      latestVideos.where((v) => v.id.isNotEmpty && !seenVideoIds.contains(v.id)).toList();

  int get newCount => newVideos.length;

  /// Normalizes a YouTube channel or playlist URL so `yt-dlp --flat-playlist` fetches
  /// the video uploads feed cleanly and deduplicates cleanly.
  static ({String normalizedUrl, String kind}) normalizeSourceUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return (normalizedUrl: trimmed, kind: 'Playlist');

    final host = uri.host.toLowerCase();
    final path = uri.path;
    final lowerPath = path.toLowerCase();

    if (uri.queryParameters.containsKey('list') &&
        (uri.queryParameters['list']?.trim().isNotEmpty ?? false)) {
      final listId = uri.queryParameters['list']!.trim();
      final isMusic = host.startsWith('music.');
      return (
        normalizedUrl: 'https://${isMusic ? 'music' : 'www'}.youtube.com/playlist?list=$listId',
        kind: 'Playlist',
      );
    }

    if (host.contains('youtube.com')) {
      final isChannelPath = lowerPath.startsWith('/@') ||
          lowerPath.startsWith('/channel/') ||
          lowerPath.startsWith('/c/') ||
          lowerPath.startsWith('/user/');
      if (isChannelPath) {
        final cleanPath = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
        final hasTab = lowerPath.endsWith('/videos') ||
            lowerPath.endsWith('/shorts') ||
            lowerPath.endsWith('/streams') ||
            lowerPath.endsWith('/playlists');
        final targetPath = hasTab ? cleanPath : '$cleanPath/videos';
        return (
          normalizedUrl: 'https://www.youtube.com$targetPath',
          kind: 'Channel',
        );
      }
    }

    return (normalizedUrl: trimmed, kind: 'Playlist');
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'title': title,
        'uploader': uploader,
        'thumbnail': thumbnail,
        'kind': kind,
        'addedAt': addedAt.toIso8601String(),
        'lastCheckedAt': lastCheckedAt?.toIso8601String(),
        'seenVideoIds': seenVideoIds.take(250).toList(),
        'latestVideos': latestVideos.take(20).map((v) => v.toJson()).toList(),
      };

  factory WatchlistItem.fromJson(Map<String, dynamic> json) => WatchlistItem(
        id: json['id']?.toString() ?? '',
        url: json['url']?.toString() ?? '',
        title: json['title']?.toString() ?? 'Watchlist',
        uploader: json['uploader']?.toString() ?? '',
        thumbnail: json['thumbnail']?.toString(),
        kind: json['kind']?.toString() ?? 'Playlist',
        addedAt: DateTime.tryParse(json['addedAt']?.toString() ?? '') ?? DateTime.now(),
        lastCheckedAt: DateTime.tryParse(json['lastCheckedAt']?.toString() ?? ''),
        seenVideoIds: (json['seenVideoIds'] is List)
            ? (json['seenVideoIds'] as List).map((e) => e.toString()).toList()
            : <String>[],
        latestVideos: (json['latestVideos'] is List)
            ? (json['latestVideos'] as List)
                .whereType<Map>()
                .map((m) => WatchlistVideo.fromJson(Map<String, dynamic>.from(m)))
                .toList()
            : <WatchlistVideo>[],
      );
}
