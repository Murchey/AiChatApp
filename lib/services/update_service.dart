import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/platform_support.dart';

/// Gitee 仓库信息（国内下载源，更新时优先选择）
const String kGiteeOwner = 'Murchey';
const String kGiteeRepo = 'AiChatApp';
const String kGiteeRepoUrl = 'https://gitee.com/Murchey/AiChatApp';

/// GitHub 仓库信息（备用下载源）
const String kGitHubOwner = 'Murchey';
const String kGitHubRepo = 'AiChatApp';
const String kGitHubRepoUrl = 'https://github.com/Murchey/AiChatApp';

/// 角色卡社区项目地址（【我】页面底部展示）
const String kCharacterCommunityUrl =
    'https://github.com/Murchey/AiChatCharacterCommunity/';

/// Release 资产命名标准：AiChat-V1.0.0.apk
String kApkAssetName(String version) => 'AiChat-V$version.apk';

/// 内置的 GitHub 加速代理源（与学习项目 Example 保持一致）
const List<String> kProxySources = [
  'https://gh-proxy.org/',
  'https://v4.gh-proxy.org/',
  'https://cdn.gh-proxy.org/',
];

/// 更新信息（分别携带 Gitee / GitHub 两个下载源的直链）
class UpdateInfo {
  final String latestVersion;
  final String releaseNotes;
  final String giteeDownloadUrl; // 空串 = Gitee 源不可用
  final String githubDownloadUrl; // 空串 = GitHub 源不可用

  const UpdateInfo({
    required this.latestVersion,
    required this.releaseNotes,
    this.giteeDownloadUrl = '',
    this.githubDownloadUrl = '',
  });
}

/// 应用自动更新服务：
/// 1. 检查最新 Release 版本（Gitee 优先，GitHub 备用，见 [checkForUpdate]）
/// 2. 下载新版 APK 到应用外部文件目录（[downloadApk]，带进度回调）
/// 3. 通过原生 FileProvider 触发系统安装（[installApk]）
class UpdateService {
  static const MethodChannel _channel =
      MethodChannel('com.aichat.ai_chat/files');
  static const _ignoredVersionKey = 'update_ignored_version_v1';

  /// 记住忽略的版本号（用户点「不再提醒」后，该版本不再弹更新提示）
  static Future<void> ignoreVersion(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ignoredVersionKey, version);
  }

  static Future<bool> _isVersionIgnored(String version) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_ignoredVersionKey) == version;
  }

  /// 检查最新 Release 是否有新版本，无更新/失败返回 null。
  ///
  /// 检测顺序：Gitee（国内直连，首选）→ GitHub（备用）。
  /// 版本检测均直连官方 API；[proxyUrl] 仅用于下载新版 APK 时加速。
  /// 两个源都返回各自 Release 的 APK 直链，由更新弹窗的"下载源"选项卡选择。
  ///
  /// [giteeRepoUrl] / [githubRepoUrl] 可在设置中持久化自定义，
  /// 为空时回落到内置默认仓库。
  static Future<UpdateInfo?> checkForUpdate({
    String proxyUrl = '',
    String? giteeRepoUrl,
    String? githubRepoUrl,
    bool includeCurrentRelease = false,
  }) async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      final currentVersion = packageInfo.version; // 例如 1.0.0

      final giteeUrl = _normalizeRepoUrl(giteeRepoUrl, kGiteeRepoUrl);
      final githubUrl = _normalizeRepoUrl(githubRepoUrl, kGitHubRepoUrl);
      final gitee = _parseRepoUrl(giteeUrl);
      final github = _parseRepoUrl(githubUrl);

      // 1. Gitee 最新 Release（无需代理）
      final giteeRelease = gitee == null
          ? null
          : await _fetchRelease(
              apiUrl:
                  'https://gitee.com/api/v5/repos/${gitee.owner}/${gitee.repo}/releases/latest',
              downloadPrefix: '$giteeUrl/releases/download',
            );
      // 2. GitHub 最新 Release（版本检测直连 API，代理仅用于后续 APK 下载加速）
      final githubRelease = github == null
          ? null
          : await _fetchRelease(
              apiUrl:
                  'https://api.github.com/repos/${github.owner}/${github.repo}/releases/latest',
              downloadPrefix: '$githubUrl/releases/download',
            );

      if (giteeRelease == null && githubRelease == null) return null;

      final latestVersion = giteeRelease?.version ?? githubRelease!.version;
      // 更新说明优先抓取 GitHub 仓库 Release 的说明内容
      final releaseNotes = (githubRelease?.notes.isNotEmpty ?? false)
          ? githubRelease!.notes
          : (giteeRelease?.notes ?? '');

      if (!includeCurrentRelease &&
          !isNewerVersion(latestVersion, currentVersion)) {
        return null;
      }
      // 用户点过「不再提醒」的版本不再弹出
      if (!includeCurrentRelease && await _isVersionIgnored(latestVersion)) {
        return null;
      }
      return UpdateInfo(
        latestVersion: latestVersion,
        releaseNotes: releaseNotes,
        giteeDownloadUrl: giteeRelease?.downloadUrl ?? '',
        githubDownloadUrl: githubRelease?.downloadUrl ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  static String _normalizeRepoUrl(String? input, String fallback) {
    final s = input?.trim() ?? '';
    return s.isEmpty ? fallback : s.replaceAll(RegExp(r'/+$'), '');
  }

  /// 解析 `https://github.com/owner/repo` / `owner/repo` 为 owner/repo。
  static ({String owner, String repo})? _parseRepoUrl(String url) {
    var p = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (p.isEmpty) return null;
    final uri = Uri.tryParse(p);
    if (uri != null && uri.host.isNotEmpty) {
      p = uri.path.replaceAll(RegExp(r'^/+'), '');
    }
    final segs = p.split('/').where((s) => s.isNotEmpty).toList();
    if (segs.length < 2) return null;
    return (owner: segs[0], repo: segs[1]);
  }

  /// 请求单个源的最新 Release，解析出版本号、更新说明与 APK 直链。
  /// 通过官方 API 直连（代理仅用于 APK 下载，不用于版本检测）。
  /// 失败（网络/非 200/无 tag）返回 null。
  static Future<({String version, String notes, String downloadUrl})?>
      _fetchRelease({
    required String apiUrl,
    required String downloadPrefix,
  }) async {
    try {
      final resp = await http.get(Uri.parse(apiUrl), headers: {
        'Accept': 'application/json'
      }).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;

      final json = jsonDecode(resp.body) as Map<String, dynamic>;
      final tagName = (json['tag_name'] as String?) ?? '';
      if (tagName.isEmpty) return null;
      final version = tagName.replaceFirst(RegExp(r'^[vV]'), '');
      final notes = (json['body'] as String?) ?? '';
      final expectedName = kApkAssetName(version);

      // 优先取符合命名标准（AiChat-V1.0.0.apk）的资产，其次任意 .apk 资产
      String? downloadUrl;
      final assets = json['assets'] as List? ?? [];
      for (final asset in assets) {
        final a = asset as Map<String, dynamic>;
        final name = a['name']?.toString() ?? '';
        if (name.toLowerCase() == expectedName.toLowerCase()) {
          downloadUrl = a['browser_download_url']?.toString();
          break;
        }
      }
      if (downloadUrl == null) {
        for (final asset in assets) {
          final a = asset as Map<String, dynamic>;
          final name = a['name']?.toString() ?? '';
          if (name.toLowerCase().endsWith('.apk')) {
            downloadUrl = a['browser_download_url']?.toString();
            break;
          }
        }
      }
      // 无资产时按命名标准拼接直链
      downloadUrl ??= '$downloadPrefix/$tagName/$expectedName';

      return (version: version, notes: notes, downloadUrl: downloadUrl);
    } catch (_) {
      return null;
    }
  }

  /// 下载 APK 到 外部文件目录/updates 下，实时回报进度（0.0~1.0）。
  /// [proxyUrl] 非空时通过加速代理前缀下载。
  /// 返回 APK 绝对路径，失败返回 null。
  static Future<String?> downloadApk({
    required String downloadUrl,
    required String version,
    String proxyUrl = '',
    void Function(double progress)? onProgress,
  }) async {
    try {
      final dir = await getExternalStorageDirectory();
      final updatesDir = Directory('${dir?.path}/updates');
      if (!updatesDir.existsSync()) updatesDir.createSync(recursive: true);
      final fileName = kApkAssetName(version);
      final file = File('${updatesDir.path}/$fileName');

      // 已存在完整文件则跳过下载
      if (file.existsSync() && file.lengthSync() > 0) return file.path;

      final finalUrl =
          proxyUrl.isNotEmpty ? '$proxyUrl$downloadUrl' : downloadUrl;
      final request = http.Request('GET', Uri.parse(finalUrl));
      final resp = await http.Client().send(request);
      if (resp.statusCode != 200) return null;

      // 先写入 .part 临时文件，下载完整后再改名发布；
      // 避免上次中断留下的半截安装包被误判为"已完整"而跳过重新下载
      final tmp = File('${updatesDir.path}/$fileName.part');
      final total = resp.contentLength;
      var received = 0;
      final sink = tmp.openWrite();
      try {
        await for (final chunk in resp.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total != null && total > 0 && onProgress != null) {
            onProgress((received / total).clamp(0.0, 1.0));
          }
        }
      } finally {
        await sink.close();
      }

      if (tmp.lengthSync() == 0) {
        tmp.deleteSync();
        return null;
      }
      // 覆盖旧文件并发布为正式安装包
      if (file.existsSync()) file.deleteSync();
      tmp.renameSync(file.path);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// 触发系统安装（原生 FileProvider + ACTION_VIEW）
  static Future<void> installApk(String path) async {
    if (!PlatformSupport.supportsApkInstall) {
      throw UnsupportedError('当前平台不支持安装 APK');
    }
    try {
      await _channel.invokeMethod('installApk', {'path': path});
    } catch (e) {
      debugPrint('[UpdateService] 触发系统安装失败: $e');
    }
  }

  /// 清理更新目录中残留的安装包（.apk 与中断下载的 .part）。
  /// 在应用每次启动时兜底调用，避免安装包长期占用缓存空间。
  /// 注意：不要在启动系统安装后立即清理——安装器在用户确认时才会读取
  /// 文件，提前删除会导致"找不到文件"安装失败。
  static Future<void> cleanupDownloadedApks() async {
    try {
      final dir = await getExternalStorageDirectory();
      if (dir == null) return;
      final updatesDir = Directory('${dir.path}/updates');
      if (!updatesDir.existsSync()) return;
      for (final entry in updatesDir.listSync()) {
        if (entry is! File) continue;
        final name = entry.path.toLowerCase();
        if (!name.endsWith('.apk') && !name.endsWith('.part')) continue;
        try {
          entry.deleteSync();
        } catch (_) {
          // 个别文件被占用时忽略，等下次启动再清
        }
      }
    } catch (_) {}
  }

  /// 语义化版本号比较（SemVer 2.0）：latest > current 返回 true。
  ///
  /// 支持 `1.7.8`、`1.7.8-beta.1`、`1.7.8+2` 等格式；预发布版本低于同核心
  /// 的正式版（`1.7.8-beta.1` < `1.7.8`），预发布标识按 SemVer 规则比较
  /// （数字标识按数值比较，数字标识低于字母标识）。
  static bool isNewerVersion(String latest, String current) {
    final l = _parseSemver(latest);
    final c = _parseSemver(current);
    for (var i = 0; i < 3; i++) {
      if (l.core[i] != c.core[i]) return l.core[i] > c.core[i];
    }
    if (l.prerelease.isEmpty && c.prerelease.isEmpty) return false;
    if (l.prerelease.isEmpty) return true; // 正式版 > 同核心预发布版
    if (c.prerelease.isEmpty) return false;
    final len = l.prerelease.length > c.prerelease.length
        ? l.prerelease.length
        : c.prerelease.length;
    for (var i = 0; i < len; i++) {
      if (i >= l.prerelease.length) return false;
      if (i >= c.prerelease.length) return true;
      final a = l.prerelease[i];
      final b = c.prerelease[i];
      final an = int.tryParse(a);
      final bn = int.tryParse(b);
      if (an != null && bn != null) {
        if (an != bn) return an > bn;
      } else if (an != null) {
        return false; // 数字标识 < 字母标识
      } else if (bn != null) {
        return true;
      } else if (a != b) {
        return a.compareTo(b) > 0;
      }
    }
    return false;
  }

  /// 解析 SemVer：返回前 3 段核心版本与预发布标识；忽略 build metadata。
  static ({List<int> core, List<String> prerelease}) _parseSemver(
      String version) {
    var v = version.trim();
    if (v.startsWith('v') || v.startsWith('V')) v = v.substring(1);
    final plus = v.indexOf('+');
    if (plus >= 0) v = v.substring(0, plus);
    final dash = v.indexOf('-');
    final corePart = dash >= 0 ? v.substring(0, dash) : v;
    final prereleasePart = dash >= 0 ? v.substring(dash + 1) : '';
    final core = corePart.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    while (core.length < 3) {
      core.add(0);
    }
    return (
      core: core.sublist(0, 3),
      prerelease:
          prereleasePart.isEmpty ? const <String>[] : prereleasePart.split('.'),
    );
  }
}
