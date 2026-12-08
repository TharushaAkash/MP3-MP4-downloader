import 'dart:convert';
import 'package:http/http.dart' as http;
import '../ui/app_theme.dart';

class AppUpdateInfo {
  final String currentVersion;
  final String latestVersion;
  final bool hasUpdate;
  final String releaseUrl;
  final String releaseName;
  final String releaseNotes;

  const AppUpdateInfo({
    required this.currentVersion,
    required this.latestVersion,
    required this.hasUpdate,
    required this.releaseUrl,
    this.releaseName = '',
    this.releaseNotes = '',
  });
}

/// Compares two semantic version strings (e.g. "v1.2.0" vs "1.0.5").
/// Returns > 0 if [a] is newer than [b], 0 if equal, < 0 if older.
int compareSemVer(String a, String b) {
  List<int> parse(String raw) {
    final cleaned = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[-+]')).first;
    final parts = cleaned.split('.').map((p) => int.tryParse(p.trim()) ?? 0).toList();
    while (parts.length < 3) {
      parts.add(0);
    }
    return parts;
  }

  final pa = parse(a);
  final pb = parse(b);
  final len = pa.length > pb.length ? pa.length : pb.length;
  for (int i = 0; i < len; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

class UpdateChecker {
  static Future<AppUpdateInfo> checkForUpdate({
    String currentVersion = AppMeta.appVersion,
  }) async {
    final resp = await http.get(
      Uri.parse(AppMeta.githubLatestReleaseApi),
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': '${AppMeta.appName}/${AppMeta.appVersion}',
      },
    ).timeout(const Duration(seconds: 12));

    // Repo has no GitHub Releases published yet -> treat cleanly as up-to-date
    if (resp.statusCode == 404) {
      return AppUpdateInfo(
        currentVersion: currentVersion,
        latestVersion: currentVersion,
        hasUpdate: false,
        releaseUrl: '${AppMeta.githubRepoUrl}/releases',
      );
    }

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('GitHub API returned HTTP ${resp.statusCode}');
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Unexpected GitHub release response');
    }

    final tag = (decoded['tag_name'] as String? ?? currentVersion).trim();
    final cleanLatest = tag.replaceFirst(RegExp(r'^[vV]'), '');
    final htmlUrl = (decoded['html_url'] as String?)?.trim().isNotEmpty == true
        ? (decoded['html_url'] as String).trim()
        : '${AppMeta.githubRepoUrl}/releases';
    final name = (decoded['name'] as String? ?? tag).trim();
    final rawBody = (decoded['body'] as String? ?? '').trim();
    final notes = rawBody.length > 350 ? '${rawBody.substring(0, 350).trim()}…' : rawBody;

    return AppUpdateInfo(
      currentVersion: currentVersion,
      latestVersion: cleanLatest,
      hasUpdate: compareSemVer(cleanLatest, currentVersion) > 0,
      releaseUrl: htmlUrl,
      releaseName: name,
      releaseNotes: notes,
    );
  }
}
