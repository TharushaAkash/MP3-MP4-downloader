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
  final String? directUrl;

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
    this.directUrl,
  });

  bool get instant => !needsMerge && !isHls;
}

class SubtitleTrack {
  final String code;
  final String name;
  final bool isAuto;
  final String? url;

  const SubtitleTrack({
    required this.code,
    required this.name,
    this.isAuto = false,
    this.url,
  });

  String get displayLabel => isAuto ? '$name (Auto)' : name;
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
  final List<SubtitleTrack> subtitles;
  final String? language;
  final int ageLimit;
  final List<String> tags;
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
    this.subtitles = const [],
    this.language,
    this.ageLimit = 0,
    this.tags = const [],
    this.cached = false,
    this.referer,
    this.userAgent,
  });

  MediaInfo copyWith({
    String? title,
    bool? cached,
    String? referer,
    String? userAgent,
    List<SubtitleTrack>? subtitles,
  }) =>
      MediaInfo(
        url: url,
        webpageUrl: webpageUrl,
        id: id,
        title: title ?? this.title,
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
        subtitles: subtitles ?? this.subtitles,
        language: language,
        ageLimit: ageLimit,
        tags: tags,
        cached: cached ?? this.cached,
        referer: referer ?? this.referer,
        userAgent: userAgent ?? this.userAgent,
      );
}

class PlaylistEntry {
  final int index;
  final String id;
  final String title;
  final String url;
  final String? thumbnail;
  final int duration;
  final String durationString;
  final String uploader;

  const PlaylistEntry({
    required this.index,
    required this.id,
    required this.title,
    required this.url,
    required this.thumbnail,
    required this.duration,
    required this.durationString,
    required this.uploader,
  });
}

class PlaylistInfo {
  final String url;
  final String id;
  final String title;
  final String uploader;
  final String platform;
  final String? thumbnail;
  final List<PlaylistEntry> entries;
  final bool cached;

  const PlaylistInfo({
    required this.url,
    required this.id,
    required this.title,
    required this.uploader,
    required this.platform,
    required this.thumbnail,
    required this.entries,
    this.cached = false,
  });

  PlaylistInfo copyWith({bool? cached}) => PlaylistInfo(
        url: url,
        id: id,
        title: title,
        uploader: uploader,
        platform: platform,
        thumbnail: thumbnail,
        entries: entries,
        cached: cached ?? this.cached,
      );
}

enum DownloadStatus { queued, downloading, processing, paused, completed, failed, cancelled }

class DownloadTask {
  final String id;
  final String url;
  final String title;
  final String? thumbnail;
  final String platform;
  final String formatLabel;
  final String ext;
  final String durationString;
  final String resolution;
  final String outputDir;
  final String fileName;
  final String formatSelector;
  final bool isMp3;
  final int mp3Bitrate;
  final bool needsMerge;
  final bool isHls;
  final String? referer;
  final String? userAgent;
  final String? subtitleLang;
  final String? subtitleUrl;
  final bool embedSubtitles;
  final bool generateAiSubtitles;
  final String? aiSubtitleLang;
  final String? sourceLanguage;
  final int? trimStartSec;
  final int? trimEndSec;

  bool isPrivate;
  DateTime? scheduledAt;
  DownloadStatus status;
  double progress; // 0.0 to 100.0
  String speed;
  String eta;
  String downloadedText;
  String totalSizeText;
  String statusLine;
  String? filePath;
  String? subtitlePath;
  int fileSize;
  String? sha256;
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
    this.durationString = '',
    this.resolution = '',
    this.outputDir = '',
    this.fileName = '',
    this.formatSelector = 'best',
    this.isMp3 = false,
    this.mp3Bitrate = 192,
    this.needsMerge = false,
    this.isHls = false,
    this.referer,
    this.userAgent,
    this.subtitleLang,
    this.subtitleUrl,
    this.embedSubtitles = false,
    this.generateAiSubtitles = false,
    this.aiSubtitleLang,
    this.sourceLanguage,
    this.trimStartSec,
    this.trimEndSec,
    this.isPrivate = false,
    this.scheduledAt,
    this.status = DownloadStatus.downloading,
    this.progress = 0,
    this.speed = '',
    this.eta = '',
    this.downloadedText = '',
    this.totalSizeText = '',
    this.statusLine = 'Starting...',
    this.filePath,
    this.subtitlePath,
    this.fileSize = 0,
    this.sha256,
    this.error,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get isVerified => sha256 != null && sha256!.length == 64;

  bool get hasTrim =>
      trimStartSec != null && trimEndSec != null && trimEndSec! > trimStartSec!;

  bool get isScheduled =>
      status == DownloadStatus.queued &&
      scheduledAt != null &&
      scheduledAt!.isAfter(DateTime.now());

  bool get isActive =>
      status == DownloadStatus.queued ||
      status == DownloadStatus.downloading ||
      status == DownloadStatus.processing;

  bool get isPaused => status == DownloadStatus.paused;

  bool get canPause =>
      platform != 'Wi-Fi Beam' &&
      !isScheduled &&
      (status == DownloadStatus.downloading || status == DownloadStatus.queued);

  bool get canResume => status == DownloadStatus.paused && url.isNotEmpty;

  bool get canRetry =>
      (status == DownloadStatus.failed || status == DownloadStatus.cancelled) &&
      url.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'title': title,
        'thumbnail': thumbnail,
        'platform': platform,
        'formatLabel': formatLabel,
        'ext': ext,
        'durationString': durationString,
        'resolution': resolution,
        'outputDir': outputDir,
        'fileName': fileName,
        'formatSelector': formatSelector,
        'isMp3': isMp3,
        'mp3Bitrate': mp3Bitrate,
        'needsMerge': needsMerge,
        'isHls': isHls,
        'referer': referer,
        'userAgent': userAgent,
        'subtitleLang': subtitleLang,
        'subtitleUrl': subtitleUrl,
        'embedSubtitles': embedSubtitles,
        'generateAiSubtitles': generateAiSubtitles,
        'aiSubtitleLang': aiSubtitleLang,
        'sourceLanguage': sourceLanguage,
        'trimStartSec': trimStartSec,
        'trimEndSec': trimEndSec,
        'isPrivate': isPrivate,
        'scheduledAt': scheduledAt?.toIso8601String(),
        'status': status.name,
        'progress': progress,
        'downloadedText': downloadedText,
        'totalSizeText': totalSizeText,
        'filePath': filePath,
        'subtitlePath': subtitlePath,
        'fileSize': fileSize,
        'sha256': sha256,
        'error': error,
        'createdAt': createdAt.toIso8601String(),
      };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final rawStatus = json['status'] as String? ?? 'completed';
    final parsedStatus = DownloadStatus.values.firstWhere(
      (s) => s.name == rawStatus,
      orElse: () => DownloadStatus.completed,
    );
    final selector = json['formatSelector'] as String? ?? 'best';
    final parsedScheduledAt = DateTime.tryParse(json['scheduledAt'] as String? ?? '');
    final isFutureScheduled = parsedStatus == DownloadStatus.queued &&
        parsedScheduledAt != null &&
        parsedScheduledAt.isAfter(DateTime.now());
    final restoredStatus = isFutureScheduled
        ? DownloadStatus.queued
        : (parsedStatus == DownloadStatus.downloading ||
                parsedStatus == DownloadStatus.processing ||
                parsedStatus == DownloadStatus.queued)
            ? (selector.isNotEmpty ? DownloadStatus.paused : DownloadStatus.failed)
            : parsedStatus;

    return DownloadTask(
      id: json['id'] as String? ?? '',
      url: json['url'] as String? ?? '',
      title: json['title'] as String? ?? 'Media',
      thumbnail: json['thumbnail'] as String?,
      platform: json['platform'] as String? ?? 'Web',
      formatLabel: json['formatLabel'] as String? ?? '',
      ext: json['ext'] as String? ?? 'mp4',
      durationString: json['durationString'] as String? ?? '',
      resolution: json['resolution'] as String? ?? '',
      outputDir: json['outputDir'] as String? ?? '',
      fileName: json['fileName'] as String? ?? '',
      formatSelector: selector,
      isMp3: json['isMp3'] == true,
      mp3Bitrate: (json['mp3Bitrate'] as num?)?.toInt() ?? 192,
      needsMerge: json['needsMerge'] == true,
      isHls: json['isHls'] == true,
      referer: json['referer'] as String?,
      userAgent: json['userAgent'] as String?,
      subtitleLang: json['subtitleLang'] as String?,
      subtitleUrl: json['subtitleUrl'] as String?,
      embedSubtitles: json['embedSubtitles'] == true,
      generateAiSubtitles: json['generateAiSubtitles'] == true,
      aiSubtitleLang: json['aiSubtitleLang'] as String?,
      sourceLanguage: json['sourceLanguage'] as String?,
      trimStartSec: (json['trimStartSec'] as num?)?.toInt(),
      trimEndSec: (json['trimEndSec'] as num?)?.toInt(),
      isPrivate: json['isPrivate'] == true,
      scheduledAt: isFutureScheduled ? parsedScheduledAt : null,
      status: restoredStatus,
      progress: (json['progress'] as num?)?.toDouble() ??
          (restoredStatus == DownloadStatus.completed ? 100.0 : 0.0),
      downloadedText: json['downloadedText'] as String? ?? '',
      totalSizeText: json['totalSizeText'] as String? ?? '',
      filePath: json['filePath'] as String?,
      subtitlePath: json['subtitlePath'] as String?,
      fileSize: (json['fileSize'] as num?)?.toInt() ?? 0,
      sha256: json['sha256'] as String?,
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
  final String? subtitlePath;

  const DownloadResult({
    required this.filePath,
    required this.fileSize,
    this.subtitlePath,
  });
}
