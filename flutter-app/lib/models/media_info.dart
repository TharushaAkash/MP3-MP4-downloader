class EngineStatus {
  final bool ready;
  final String ytDlpVersion;
  final bool hasYtDlp;
  final bool hasFfmpeg;
  final bool hasDeno;
  final String defaultDownloadDir;
  final String platformName;
  final String? errorMessage;

  const EngineStatus({
    required this.ready,
    required this.ytDlpVersion,
    required this.hasYtDlp,
    required this.hasFfmpeg,
    required this.hasDeno,
    required this.defaultDownloadDir,
    required this.platformName,
    this.errorMessage,
  });

  List<String> get missingTools {
    final missing = <String>[];
    if (!hasYtDlp) missing.add('yt-dlp');
    if (!hasFfmpeg) missing.add('ffmpeg');
    return missing;
  }
}

class SniffedStream {
  final String url;
  final String kind;
  final String referer;
  final String userAgent;
  final bool isMaster;

  const SniffedStream({
    required this.url,
    required this.kind,
    this.referer = '',
    this.userAgent = '',
    this.isMaster = false,
  });

  factory SniffedStream.fromJson(Map<String, dynamic> json) => SniffedStream(
        url: json['url']?.toString() ?? '',
        kind: json['kind']?.toString() ?? 'Stream',
        referer: json['referer']?.toString() ?? '',
        userAgent: json['userAgent']?.toString() ?? '',
        isMaster: json['isMaster'] == true,
      );
}

class MediaFormat {
  final String formatId;
  final String formatSelector;
  final String quality;
  final String label;
  final String badge;
  final String resolution;
  final int height;
  final int? fps;
  final int? bitrate;
  final String ext;
  final String type; // 'Video' or 'Audio'
  final String vcodec;
  final String acodec;
  final int? filesize;
  final bool filesizeEstimated;
  final bool needsMerge;
  final bool isHls;
  final bool isMp3;
  final int mp3Bitrate;

  const MediaFormat({
    required this.formatId,
    required this.formatSelector,
    required this.quality,
    required this.label,
    required this.badge,
    required this.resolution,
    required this.height,
    required this.fps,
    required this.bitrate,
    required this.ext,
    required this.type,
    required this.vcodec,
    required this.acodec,
    required this.filesize,
    required this.filesizeEstimated,
    required this.needsMerge,
    required this.isHls,
    required this.isMp3,
    this.mp3Bitrate = 192,
  });

  bool get instant => !needsMerge && !isHls;
}

class MediaInfo {
  final String url;
  final String webpageUrl;
  final String? id;
  final String title;
  final String? thumbnail;
  final int duration;
  final String durationString;
  final String uploader;
  final String channelUrl;
  final int? viewCount;
  final int? likeCount;
  final int? commentCount;
  final String? uploadDate;
  final String? description;
  final String? maxResolution;
  final String platform;
  final List<MediaFormat> videoFormats;
  final List<MediaFormat> audioFormats;
  final bool cached;
  final String? referer;
  final String? userAgent;

  const MediaInfo({
    required this.url,
    required this.webpageUrl,
    required this.id,
    required this.title,
    required this.thumbnail,
    required this.duration,
    required this.durationString,
    required this.uploader,
    required this.channelUrl,
    required this.viewCount,
    required this.likeCount,
    required this.commentCount,
    required this.uploadDate,
    required this.description,
    required this.maxResolution,
    required this.platform,
    required this.videoFormats,
    required this.audioFormats,
    this.cached = false,
    this.referer,
    this.userAgent,
  });

  MediaInfo copyWith({
    bool? cached,
    String? referer,
    String? userAgent,
  }) =>
      MediaInfo(
        url: url,
        webpageUrl: webpageUrl,
        id: id,
        title: title,
        thumbnail: thumbnail,
        duration: duration,
        durationString: durationString,
        uploader: uploader,
        channelUrl: channelUrl,
        viewCount: viewCount,
        likeCount: likeCount,
        commentCount: commentCount,
        uploadDate: uploadDate,
        description: description,
        maxResolution: maxResolution,
        platform: platform,
        videoFormats: videoFormats,
        audioFormats: audioFormats,
        cached: cached ?? this.cached,
        referer: referer ?? this.referer,
        userAgent: userAgent ?? this.userAgent,
      );
}

enum DownloadStatus { queued, downloading, processing, completed, failed, cancelled }

class DownloadTask {
  final String id;
  final String url;
  final String title;
  final String? thumbnail;
  final String platform;
  final String formatLabel;
  final String ext;
  DownloadStatus status;
  double progress; // 0.0 to 100.0
  String speed;
  String eta;
  String downloadedText;
  String totalSizeText;
  String statusLine;
  String? filePath;
  int fileSize;
  String? error;
  final DateTime createdAt;

  DownloadTask({
    required this.id,
    required this.url,
    required this.title,
    required this.thumbnail,
    required this.platform,
    required this.formatLabel,
    required this.ext,
    this.status = DownloadStatus.downloading,
    this.progress = 0,
    this.speed = '',
    this.eta = '',
    this.downloadedText = '',
    this.totalSizeText = '',
    this.statusLine = 'Starting...',
    this.filePath,
    this.fileSize = 0,
    this.error,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get isActive =>
      status == DownloadStatus.queued ||
      status == DownloadStatus.downloading ||
      status == DownloadStatus.processing;

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'title': title,
        'thumbnail': thumbnail,
        'platform': platform,
        'formatLabel': formatLabel,
        'ext': ext,
        'status': status.name,
        'progress': progress,
        'filePath': filePath,
        'fileSize': fileSize,
        'error': error,
        'createdAt': createdAt.toIso8601String(),
      };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final rawStatus = json['status'] as String? ?? 'completed';
    final parsedStatus = DownloadStatus.values.firstWhere(
      (s) => s.name == rawStatus,
      orElse: () => DownloadStatus.completed,
    );
    return DownloadTask(
      id: json['id'] as String? ?? '',
      url: json['url'] as String? ?? '',
      title: json['title'] as String? ?? 'Media',
      thumbnail: json['thumbnail'] as String?,
      platform: json['platform'] as String? ?? 'Web',
      formatLabel: json['formatLabel'] as String? ?? '',
      ext: json['ext'] as String? ?? 'mp4',
      status: parsedStatus == DownloadStatus.downloading || parsedStatus == DownloadStatus.processing
          ? DownloadStatus.failed
          : parsedStatus,
      progress: (json['progress'] as num?)?.toDouble() ?? 100.0,
      filePath: json['filePath'] as String?,
      fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
      error: json['error'] as String?,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    );
  }
}

class DownloadProgressEvent {
  final String processId;
  final double progress;
  final String speed;
  final String eta;
  final String downloadedText;
  final String totalSizeText;
  final String line;

  const DownloadProgressEvent({
    required this.processId,
    required this.progress,
    this.speed = '',
    this.eta = '',
    this.downloadedText = '',
    this.totalSizeText = '',
    this.line = '',
  });
}

class DownloadResult {
  final String filePath;
  final int fileSize;

  const DownloadResult({required this.filePath, required this.fileSize});
}
