
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;
import 'package:tangram/app_version.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

class UpdateInfo {
  const UpdateInfo({
    required this.available,
    required this.current,
    this.latest,
    this.apkUrl,
    this.size,
    this.notes,
    this.error,
    this.assetName,
    this.sumsUrl,
    this.sha256,
  });

  final bool available;

  final String current;

  final String? latest;

  final String? apkUrl;

  final String? assetName;

  final String? sumsUrl;

  final String? sha256;

  final int? size;

  final String? notes;

  final String? error;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'available': available,
        'current': current,
        'latest': latest,
        'apk_url': apkUrl,
        'asset_name': assetName,
        'size': size,
        'sha256': sha256,
        'notes': notes,
        'error': error,
      };
}

class InstallOutcome {
  const InstallOutcome({
    required this.ok,
    this.pendingPermission = false,
    this.apkPath,
    this.error,
  });

  final bool ok;

  final bool pendingPermission;

  final String? apkPath;
  final String? error;
}

class UpdateService {
  UpdateService();

  static const String repoOwner = '3477856804';

  static const String repoName = 'tangram-agent-releases';

  static const String githubToken =
      String.fromEnvironment('TANGRAM_GITHUB_TOKEN', defaultValue: '');

  static const String releaseNotes = '已修复已知问题';

  static const String fallbackVersion = kAppVersion;

  static Future<String> installedVersion() async {
    try {
      final PackageInfo info = await PackageInfo.fromPlatform();
      final String v = info.version.trim();
      if (v.isNotEmpty) return v.split('+').first;
    } on Object {

    }
    return fallbackVersion;
  }

  static String get currentVersion => fallbackVersion;

  static const MethodChannel _channel = MethodChannel('tangram/update');
  static const FlutterSecureStorage _secure = FlutterSecureStorage();
  static const String _autoKey = 'tangram.auto_update_check';

  Uri get _latestReleaseUri => Uri.parse(
      'https://api.github.com/repos/$repoOwner/$repoName/releases/latest');

  Future<UpdateInfo> checkLatest() async {
    final String current = await installedVersion();
    http.Client? client;
    try {
      client = http.Client();
      final Map<String, String> headers = <String, String>{
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
        if (githubToken.isNotEmpty) 'Authorization': 'Bearer $githubToken',
      };
      final http.Response resp =
          await client.get(_latestReleaseUri, headers: headers)
              .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 404) {
        return UpdateInfo(
            available: false,
            current: current,
            error: '仓库 $repoOwner/$repoName 尚无已发布的 Release（API 404）');
      }
      if (resp.statusCode != 200) {
        return UpdateInfo(
            available: false,
            current: current,
            error: 'GitHub Releases API 返回 HTTP ${resp.statusCode}');
      }
      final dynamic decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is! Map) {
        return UpdateInfo(
            available: false, current: current, error: 'Releases API 响应结构异常');
      }
      final String tag = (decoded['tag_name'] ?? '').toString();
      if (tag.isEmpty) {
        return UpdateInfo(
            available: false, current: current, error: '最新 Release 缺少 tag_name');
      }
      final String latest = tag.replaceFirst(RegExp(r'^[vV]'), '');
      String? apkUrl;
      String? assetName;
      String? sumsUrl;
      String? sha256;
      int? size;
      final dynamic assets = decoded['assets'];
      if (assets is List) {
        for (final dynamic a in assets) {
          if (a is! Map) continue;
          final String name = (a['name'] ?? '').toString();
          final String url = (a['browser_download_url'] ?? '').toString();
          if (url.isEmpty) continue;
          if (name.toLowerCase() == 'sha256sums.txt') {
            sumsUrl = url;
            continue;
          }
          if (assetName == null && _matchesPlatform(name)) {
            assetName = name;
            apkUrl = url;
            final dynamic s = a['size'];
            size = s is num ? s.toInt() : null;

            final dynamic dg = a['digest'];
            if (dg is String && dg.startsWith('sha256:')) {
              sha256 = dg.substring(7).toLowerCase();
            }
          }
        }
      }

      final bool newer = compareVersions(latest, current) > 0;
      if (newer && apkUrl == null) {
        return UpdateInfo(
          available: false,
          current: current,
          latest: latest,
          notes: releaseNotes,
          error: '发现新版本 v$latest，但该 Release 未附带本平台的安装包资产',
        );
      }
      return UpdateInfo(
        available: newer,
        current: current,
        latest: latest,
        apkUrl: apkUrl,
        assetName: assetName,
        sumsUrl: sumsUrl,
        sha256: sha256,
        size: size,
        notes: releaseNotes,
      );
    } on TimeoutException {
      return UpdateInfo(
          available: false,
          current: current,
          error: '检查更新超时（15s）：网络不可达或 GitHub 响应缓慢');
    } on http.ClientException catch (e) {
      return UpdateInfo(
          available: false, current: current, error: '网络请求失败：$e');
    } on Object catch (e) {
      return UpdateInfo(
          available: false,
          current: current,
          error: '检查更新失败：${e.runtimeType}: $e');
    } finally {
      client?.close();
    }
  }

  static bool _matchesPlatform(String name) {
    final String n = name.toLowerCase();
    if (Platform.isAndroid) return n.endsWith('.apk');
    if (Platform.isWindows) {
      return n.contains('windows') && (n.endsWith('.exe') || n.endsWith('.zip'));
    }
    if (Platform.isLinux) {
      return n.contains('linux') &&
          (n.endsWith('.appimage') ||
              n.endsWith('.deb') ||
              n.endsWith('.tar.gz'));
    }
    if (Platform.isMacOS) {
      return n.contains('macos') && (n.endsWith('.dmg') || n.endsWith('.tar.gz'));
    }
    return false;
  }

  static String? _sha256FromNotes(String? notes, String? assetName) {
    if (notes == null || assetName == null) return null;
    final RegExp line = RegExp(
        r'([0-9a-f]{64})\s+\S*' + RegExp.escape(assetName) + r'\S*');
    final RegExpMatch? m = line.firstMatch(notes);
    return m?.group(1);
  }

  Future<InstallOutcome> downloadAndInstall(
    UpdateInfo info, {
    void Function(int received, int total)? onProgress,
  }) async {
    final String? url = info.apkUrl;
    if (url == null || url.isEmpty) {
      return const InstallOutcome(
          ok: false, error: '没有可用的安装包下载链接（Release 未附带本平台资产）');
    }
    try {
      final Directory dir = await _otaDir();
      final String fileName = info.assetName ??
          (Platform.isAndroid
              ? 'tangram-v${info.latest ?? 'latest'}.apk'
              : 'tangram-update-v${info.latest ?? 'latest'}');
      final File file = File('${dir.path}/$fileName');
      final int? expected = info.size;
      bool alreadyComplete = false;
      if (file.existsSync()) {
        if (expected != null && expected > 0 && file.lengthSync() == expected) {
          alreadyComplete = true;
        } else {

          await file.delete();
        }
      }
      if (alreadyComplete) {
        final int len = file.lengthSync();
        onProgress?.call(len, expected ?? len);
      } else {
        await _downloadResilient(
            url, file, expected, onProgress, info.assetName);
      }

      if (!await _looksLikeApk(file)) {
        try {
          await file.delete();
        } on Object {

        }
        return const InstallOutcome(
            ok: false, error: '安装包不是有效 APK（可能下载到错误页面或被截断），请重试');
      }

      String? verifyError = await _verifyAgainstExpected(
          info.sha256 ?? _sha256FromNotes(info.notes, info.assetName), file);
      if (verifyError == null &&
          info.sumsUrl != null &&
          info.sumsUrl!.isNotEmpty) {
        verifyError = await _verifySha256(info.sumsUrl!, fileName, file);
      }
      if (verifyError != null) {
        try {
          await file.delete();
        } on Object {

        }
        return InstallOutcome(ok: false, error: verifyError);
      }
      if (!Platform.isAndroid) {
        return await _applyDesktopUpdate(file);
      }
      final Map<Object?, Object?>? res =
          await _channel.invokeMethod<Map<Object?, Object?>>(
        'installApk',
        <String, Object>{
          'filePath': file.path,
          'fileType': 'application/vnd.android.package-archive',
        },
      );
      final bool pending = res?['pendingPermission'] == true;
      final bool started = res?['ok'] == true;
      if (!started && !pending) {
        return InstallOutcome(
          ok: false,
          apkPath: file.path,
          error: (res?['error'] ?? '调起系统安装器失败（原生侧未返回 ok）').toString(),
        );
      }
      return InstallOutcome(
          ok: started, pendingPermission: pending, apkPath: file.path);
    } on MissingPluginException {
      return const InstallOutcome(
          ok: false,
          error: '当前平台未实现 installApk（MethodChannel tangram/update 仅 Android）');
    } on Object catch (e) {
      return InstallOutcome(ok: false, error: describeInstallError(e));
    }
  }

  String describeInstallError(Object e) {
    final String raw = e.toString();
    final String type = e.runtimeType.toString();

    String first = raw.split(RegExp(r'\r?\n')).first.trim();
    if (first.isEmpty) first = type;

    if (raw.contains('ClassNotFoundException') ||
        raw.contains('Landroid/content/Context;') ||
        raw.contains('Exception in Java')) {
      return '系统组件暂时不可用（$first）。请稍后重试，'
          '或到 GitHub Releases 页面手动下载最新 APK 安装。';
    }

    if (first.length > 200) first = '${first.substring(0, 200)}…';
    return '$type: $first';
  }

  Future<bool> _looksLikeApk(File file) async {
    try {
      if (!await file.exists() || await file.length() < 1024) return false;
      final RandomAccessFile raf = await file.open();
      try {
        final List<int> head = await raf.read(4);
        return head.length == 4 &&
            head[0] == 0x50 &&
            head[1] == 0x4B &&
            head[2] == 0x03 &&
            head[3] == 0x04;
      } finally {
        await raf.close();
      }
    } on Object {
      return false;
    }
  }

  Future<String?> _verifyAgainstExpected(String? expected, File file) async {
    if (expected == null || expected.isEmpty) return null;
    try {
      final crypto.Digest d = await crypto.sha256.bind(file.openRead()).first;
      if (d.toString() != expected.toLowerCase()) {
        return 'SHA256 校验不通过：安装包可能被篡改（期望 $expected，实际 $d）';
      }
      return null;
    } on Object catch (e) {
      return '校验失败：$e';
    }
  }

  Future<String?> _verifySha256(
      String sumsUrl, String assetName, File file) async {
    try {
      final http.Client c = http.Client();
      String sums;
      try {
        final http.Response r =
            await c.get(Uri.parse(sumsUrl)).timeout(const Duration(seconds: 20));
        if (r.statusCode != 200) return '无法获取校验清单（HTTP ${r.statusCode}）';
        sums = utf8.decode(r.bodyBytes);
      } finally {
        c.close();
      }
      String? want;
      for (final String line in sums.split('\n')) {
        final List<String> parts = line.trim().split(RegExp(r'\s+'));
        if (parts.length >= 2 && parts.sublist(1).join(' ').contains(assetName)) {
          want = parts[0].toLowerCase();
          break;
        }
      }
      if (want == null) return null;
      final crypto.Hash h = crypto.sha256;
      final crypto.Digest d = await h.bind(file.openRead()).first;
      if (d.toString() != want) {
        return 'SHA256 校验不通过：安装包可能被篡改（期望 $want，实际 $d）';
      }
      return null;
    } on Object {

      return null;
    }
  }

  Future<InstallOutcome> _applyDesktopUpdate(File pkg) async {
    final Directory dir = pkg.parent;
    final String exe = Platform.resolvedExecutable;
    final String v = pkg.path;
    final String lower = v.toLowerCase();
    final String script;
    final List<String> cmd;
    if (Platform.isWindows) {
      script = '${dir.path}\\update.bat';
      final String tmp = '${dir.path}\\update_new';
      final String appDir = File(exe).parent.path;
      final String exeName = exe.split('\\').last;
      final bool portable = lower.endsWith('.exe');

      final String installStep = portable
          ? '"$v"\r\n'
          : 'rmdir /s /q "$tmp" >nul 2>&1\r\n'
              'powershell -NoProfile -Command "Expand-Archive -LiteralPath \'$v\' -DestinationPath \'$tmp\' -Force"\r\n'
              'robocopy "$tmp" "$appDir" /E /IS /IT >nul\r\n';
      File(script).writeAsStringSync(
        '@echo off\r\n'
        'timeout /t 3 /nobreak >nul\r\n'
        'taskkill /f /im "$exeName" >nul 2>&1\r\n'
        '$installStep'
        '${portable ? '' : 'start "" "$exe"\r\n'}'
        'del "%~f0"\r\n',
      );
      cmd = <String>['cmd.exe', '/c', script];
    } else {
      script = '${dir.path}/update.sh';
      final String tmp = '${dir.path}/update_new';
      String target;
      String relaunch;
      String unpack;
      if (Platform.isLinux) {
        if (lower.endsWith('.appimage')) {

          unpack = 'chmod +x "$v"\n';
          relaunch = '"$v" >/dev/null 2>&1 &\n';
          target = '';
        } else {
          target = File(exe).parent.path;
          relaunch = '"$exe"';
          unpack = lower.endsWith('.deb')
              ? '(cd "$tmp" && ar x "$v")\n'
                  'tar -xf "$tmp"/data.tar.* -C "$tmp"\n'
                  'cp -a "$tmp"/opt/tangram/. "$target/"\n'
              : 'tar -xzf "$v" -C "$tmp"\n' 'cp -a "$tmp"/. "$target/"\n';
        }
      } else {

        target = File(exe).parent.parent.parent.parent.path;
        relaunch = 'open "$target/tangram.app"';
        unpack = lower.endsWith('.dmg')
            ? 'hdiutil attach "$v" -nobrowse -mountpoint "$tmp/mnt" >/dev/null\n'
                'rm -rf "$target/tangram.app"\n'
                'cp -R "$tmp/mnt/tangram.app" "$target/"\n'
                'hdiutil detach "$tmp/mnt" >/dev/null || true\n'
            : 'tar -xzf "$v" -C "$tmp"\n'
                'rm -rf "$target/tangram.app" && mv "$tmp/tangram.app" "$target/"\n';
      }
      File(script).writeAsStringSync(
        '#!/bin/sh\n'
        'sleep 3\n'
        'rm -rf "$tmp"\n'
        'mkdir -p "$tmp"\n'
        '$unpack'
        '$relaunch\n'
        'rm -f "$script"\n',
      );
      Process.runSync('chmod', <String>['+x', script]);
      cmd = <String>['sh', script];
    }
    await Process.start(
      cmd.first,
      cmd.skip(1).toList(),
      mode: ProcessStartMode.detached,
    );

    Future<void>.delayed(const Duration(seconds: 2), () => exit(0));
    return InstallOutcome(
      ok: true,
      apkPath: pkg.path,
      error: null,
    );
  }

  Future<bool> loadAutoCheck() async {
    try {
      final String? v = await _secure.read(key: _autoKey);
      return v == '1' || v == 'true';
    } on Object {

      return false;
    }
  }

  Future<void> saveAutoCheck(bool enabled) async {
    await _secure.write(key: _autoKey, value: enabled ? '1' : '0');
  }

  static int compareVersions(String a, String b) {
    final List<int> pa = _semverParts(a);
    final List<int> pb = _semverParts(b);
    final int n = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < n; i++) {
      final int x = i < pa.length ? pa[i] : 0;
      final int y = i < pb.length ? pb[i] : 0;
      if (x != y) return x.compareTo(y);
    }
    return 0;
  }

  static List<int> _semverParts(String v) {
    String s = v.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    s = s.split('+').first.split('-').first;
    return s
        .split('.')
        .map((String p) => int.tryParse(p.trim()) ?? 0)
        .toList(growable: false);
  }

  static String formatSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '大小未知';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<Directory> _otaDir() async {

    Directory? ext;
    if (Platform.isAndroid) {
      try {
        ext = await getExternalStorageDirectory();
      } on Object {
        ext = null;
      }
    }
    Directory? docs;
    try {
      docs = await getApplicationDocumentsDirectory();
    } on Object {
      docs = null;
    }

    final Directory base = ext ?? docs ?? Directory.systemTemp;
    final Directory dir = Directory('${base.path}/ota');
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  static const List<String> _mirrors = <String>[
    '',
    'https://gh-proxy.com/',
    'https://ghfast.top/',
    'https://ghproxy.net/',
  ];

  /// 官网边缘节点（Cloudflare Pages Functions /dl/*）。
  ///
  /// 这是国内最快的通道：CF 边缘就近回源 GitHub，实测 ~2.9 MB/s，
  /// 而直连 GitHub release 资源只有 ~32 KB/s（差约 90 倍）。
  /// 这里只是候选之一，任一通道失败都会自动降级到其它通道。
  static const String _edgeBase = 'https://xiaoling-4o6.pages.dev/dl/';

  /// 统一的浏览器 UA。
  ///
  /// Cloudflare 边缘会对部分非浏览器 UA（脚本工具默认 UA）返回 403，
  /// App 内 Dart HttpClient 必须带 UA 才能正常取到文件。
  static const String _browserUA =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  /// 根据安装包名推导官网 /dl/ 的平台键。
  static String? _edgePlatformKey(String assetName) {
    final String n = assetName.toLowerCase();
    if (n.contains('android')) return 'android';
    if (n.contains('windows')) return 'windows';
    if (n.contains('linux')) return 'linux';
    if (n.contains('macos') || n.contains('mac')) return 'macos';
    if (n.contains('ios') || n.endsWith('.ipa')) return 'ios';
    return null;
  }

  /// 构造候选通道：官网边缘 + 直连 + 三个镜像。
  static List<_Channel> _channelsFor(String originalUrl, String assetName) {
    final List<_Channel> list = <_Channel>[];
    final String? key = _edgePlatformKey(assetName);
    if (key != null) {
      list.add(_Channel('edge', '$_edgeBase$key'));
    }
    for (final String prefix in _mirrors) {
      list.add(
        _Channel(prefix.isEmpty ? 'direct' : prefix, '$prefix$originalUrl'),
      );
    }
    return list;
  }

  /// 并发探测所有通道是否可用，并记录实测吞吐。
  ///
  /// 旧实现只判断「能否拿到 256KB」，慢通道同样会被选中，
  /// 随后所有分片都压在同一条慢链路上——并发再高也无济于事。
  ///
  /// 注意样本量的取舍：小样本（192KB）会被边缘节点的冷启动开销严重
  /// 拉低——实测 192KB 探到 0.067 MB/s，而整段实测有 12 MB/s，
  /// 所以探测只用来判断「通不通」，真正的快慢靠下载过程实测。
  Future<List<_Channel>> _raceChannels(List<_Channel> channels) async {
    await Future.wait(channels.map((_Channel c) => _probeChannel(c)));
    final List<_Channel> alive = channels
        .where((_Channel c) => c.speed > 0)
        .toList(growable: false);
    // 官网边缘通道固定优先：它命中 CF 缓存时单连接即可跑满，
    // 是唯一能稳定提供 10MB+ 吞吐的通道。
    alive.sort((_Channel a, _Channel b) {
      if (a.name == 'edge') return -1;
      if (b.name == 'edge') return 1;
      return b.speed.compareTo(a.speed);
    });
    return alive;
  }

  Future<void> _probeChannel(_Channel channel) async {
    const int probeBytes = 256 * 1024;
    final HttpClient c = HttpClient()
      ..connectionTimeout = const Duration(seconds: 5);
    final Stopwatch sw = Stopwatch()..start();
    try {
      final HttpClientRequest req = await c.openUrl('GET', Uri.parse(channel.url));
      req.headers.set('Range', 'bytes=0-${probeBytes - 1}');
      // 边缘节点会对部分非浏览器 UA 返回 403，统一带上浏览器 UA
      req.headers.set('User-Agent', _browserUA);
      if (githubToken.isNotEmpty && channel.name == 'direct') {
        req.headers.set('Authorization', 'Bearer $githubToken');
      }
      final HttpClientResponse resp =
          await req.close().timeout(const Duration(seconds: 7));
      if (resp.statusCode != HttpStatus.partialContent &&
          resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return;
      }
      int got = 0;
      await for (final List<int> chunk
          in resp.timeout(const Duration(seconds: 7))) {
        got += chunk.length;
        if (got >= probeBytes) break;
      }
      sw.stop();
      if (got > 0 && sw.elapsedMilliseconds > 0) {
        channel.speed = got / (sw.elapsedMilliseconds / 1000);
      }
    } on Object {
      // 探测失败即该通道不可用，speed 保持 0
    } finally {
      c.close(force: true);
    }
  }

  Future<void> _downloadResilient(
    String url,
    File file,
    int? expectedSize,
    void Function(int received, int total)? onProgress,
    String? assetName,
  ) async {
    final List<_Channel> channels = _channelsFor(url, assetName ?? '');
    final List<_Channel> alive = await _raceChannels(channels);
    if (alive.isEmpty) {
      throw StateError('所有下载通道均不可用（官网边缘 + 直连 + 3 个加速镜像）');
    }
    Object? lastError;
    // 逐条通道尝试（按实测速度从快到慢）。
    //
    // 关键：官网边缘通道命中 CF 缓存后单连接就能跑满带宽
    //（实测 81MB / 6.7s ≈ 12 MB/s），此时分片并发反而会互相抢带宽
    //（实测 4 路并发只有 3.2 MB/s），所以边缘通道走整段单连接下载。
    // 直连/镜像通道单连接很慢，才用分片并发聚合带宽。
    for (final _Channel ch in alive) {
      final List<_Channel> pool = <_Channel>[
        ch,
        for (final _Channel other in alive)
          if (other != ch) other,
      ];
      try {
        if (ch.name == 'edge') {
          await _downloadWhole(url: ch.url, file: file, onProgress: onProgress);
        } else {
          await _downloadChunked(pool, file, expectedSize, onProgress);
        }
        return;
      } on Object catch (e) {
        lastError = e;
      }
    }
    throw StateError('所有下载通道均失败（官网边缘 + 直连 + 3 个加速镜像）：$lastError');
  }

  /// 整段单连接下载（支持 Range 断点续传）。
  ///
  /// 官网边缘命中缓存后这条路径最快：实测 81MB / 6.7s ≈ 12 MB/s，
  /// 而分片并发只有 3.2 MB/s——并发在缓存命中的单源上是负优化。
  Future<void> _downloadWhole({
    required String url,
    required File file,
    void Function(int received, int total)? onProgress,
  }) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      // 断点续传：已有部分文件时从当前长度继续
      final int have = file.existsSync() ? file.lengthSync() : 0;
      final HttpClientRequest req =
          await client.openUrl('GET', Uri.parse(url));
      req.headers.set('User-Agent', _browserUA);
      if (have > 0) {
        req.headers.set('Range', 'bytes=$have-');
      }
      if (githubToken.isNotEmpty && url.startsWith('https://github.com/')) {
        req.headers.set('Authorization', 'Bearer $githubToken');
        req.headers.set('Accept', 'application/octet-stream');
      }
      final HttpClientResponse resp =
          await req.close().timeout(const Duration(seconds: 40));
      if (resp.statusCode != HttpStatus.ok &&
          resp.statusCode != HttpStatus.partialContent) {
        await resp.drain<void>();
        throw StateError('下载失败：HTTP ${resp.statusCode}（$url）');
      }
      final int total = resp.contentLength;
      final IOSink sink = file.openWrite(
          mode: have > 0 && resp.statusCode == HttpStatus.partialContent
              ? FileMode.append
              : FileMode.write);
      var received = have;
      try {
        await resp.timeout(const Duration(seconds: 60)).map((List<int> chunk) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total > 0 ? total : received);
          return chunk;
        }).drain<void>();
        await sink.flush();
      } finally {
        await sink.close();
      }
      if (total > 0 && received != total) {
        throw StateError('下载不完整：$received/$total 字节（连接中断），请重试');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _downloadChunked(
    List<_Channel> pool,
    File file,
    int? expectedSize,
    void Function(int received, int total)? onProgress,
  ) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {

      int total = expectedSize ?? 0;
      bool rangeOk = true;
      if (total <= 0) {
        // 不用 HEAD 探测大小：部分边缘节点对 HEAD 不走下载函数，会返回 HTML 页面。
        // 改用 Range: bytes=0-0 探测，从 Content-Range 里解析真实总长。
        final HttpClientRequest probeSize =
            await client.openUrl('GET', Uri.parse(pool.first.url));
        probeSize.headers.set('Range', 'bytes=0-0');
        probeSize.headers.set('User-Agent', _browserUA);
        if (githubToken.isNotEmpty && pool.first.name == 'direct') {
          probeSize.headers.set('Authorization', 'Bearer $githubToken');
        }
        final HttpClientResponse probeResp =
            await probeSize.close().timeout(const Duration(seconds: 10));
        await probeResp.drain<void>();
        final String range = probeResp.headers.value('content-range') ?? '';
        final Match? m = RegExp(r'/(\d+)\s*$').firstMatch(range);
        if (m != null) {
          total = int.parse(m.group(1)!);
        } else if (probeResp.contentLength > 1) {
          total = probeResp.contentLength;
        }
      }
      if (total <= 0) rangeOk = false;
      if (rangeOk) {
        final HttpClientRequest probe =
            await client.openUrl('GET', Uri.parse(pool.first.url));
        probe.headers.set('Range', 'bytes=0-0');
        probe.headers.set('User-Agent', _browserUA);
        final HttpClientResponse probeResp =
            await probe.close().timeout(const Duration(seconds: 8));
        rangeOk = probeResp.statusCode == HttpStatus.partialContent;
        await probeResp.drain<void>();
      }
      if (!rangeOk) {
        await _downloadSingle(client, pool.first.url, file, onProgress);
        return;
      }

      const int kChunks = 12;
      final int chunkSize = (total / kChunks).ceil();
      final Directory dir = file.parent;
      final String base = file.uri.pathSegments.last;
      final List<Future<void>> jobs = <Future<void>>[];
      final List<File> parts = <File>[];

      // 按通道速度加权分配分片：快通道多分片，整体吞吐≈各通道之和。
      final List<_Channel> assign = _assignChannels(pool, kChunks);

      final List<int> received = <int>[];
      void report() => onProgress?.call(
          math.min(received.fold<int>(0, (int s, int n) => s + n), total), total);
      for (int i = 0; i < kChunks; i++) {
        final int start = i * chunkSize;
        if (start >= total) break;
        final int end = math.min(start + chunkSize - 1, total - 1);
        final File part = File('${dir.path}/$base.part$i');
        parts.add(part);
        received.add(part.existsSync() ? part.lengthSync() : 0);
        jobs.add(_fetchRange(client, assign[i], part, start, end, (int n) {
          received[i] += n;
          report();
        }));
      }
      report();
      await Future.wait(jobs);

      final IOSink sink = file.openWrite();
      try {
        for (final File p in parts) {
          await sink.addStream(p.openRead());
        }
        await sink.flush();
      } finally {
        await sink.close();
      }
      for (final File p in parts) {
        try {
          await p.delete();
        } on Object {

        }
      }
      if (file.lengthSync() != total) {
        throw StateError(
            '下载不完整：${file.lengthSync()}/$total 字节（连接中断），请重试');
      }
    } finally {
      client.close(force: true);
    }
  }

  /// 按通道速度把 kChunks 个分片分配到各通道。
  ///
  /// 分配规则：按速度占比给每条通道至少 1 片，余下按占比补齐，
  /// 慢通道最多 1 片（避免它拖慢整体）。
  static List<_Channel> _assignChannels(List<_Channel> pool, int kChunks) {
    final List<_Channel> out = List<_Channel>.filled(kChunks, pool.first);
    if (pool.length == 1) return out;

    final double totalSpeed =
        pool.fold<double>(0, (double s, _Channel c) => s + c.speed);
    if (totalSpeed <= 0) return out;

    // 先给每条通道保底 1 片
    int assigned = 0;
    for (final _Channel c in pool) {
      if (assigned >= kChunks) break;
      out[assigned++] = c;
    }
    // 余下的按速度占比分配（最大权重优先，慢通道不再追加）
    final List<_Channel> fastOnly = pool
        .where((_Channel c) => c.speed > 0 && c.speed >= pool.first.speed * 0.25)
        .toList(growable: false);
    if (fastOnly.isEmpty) fastOnly.add(pool.first);
    final double fastSpeed =
        fastOnly.fold<double>(0, (double s, _Channel c) => s + c.speed);
    while (assigned < kChunks) {
      double acc = 0;
      _Channel chosen = fastOnly.first;
      for (final _Channel c in fastOnly) {
        acc += c.speed;
        if (acc / fastSpeed * kChunks >= assigned) {
          chosen = c;
          break;
        }
      }
      out[assigned++] = chosen;
    }
    return out;
  }

  Future<void> _fetchRange(HttpClient client, _Channel channel, File part,
      int start, int end, void Function(int n) onBytes) async {
    Object? lastError;
    for (int attempt = 0; attempt < 3; attempt++) {
      try {
        final int have = part.existsSync() ? part.lengthSync() : 0;
        final int from = start + have;
        if (from > end) return;
        final HttpClientRequest req =
            await client.openUrl('GET', Uri.parse(channel.url));
        req.headers.set('Range', 'bytes=$from-$end');
        req.headers.set('User-Agent', _browserUA);
        if (githubToken.isNotEmpty && channel.name == 'direct') {
          req.headers.set('Authorization', 'Bearer $githubToken');
        }
        final HttpClientResponse resp =
            await req.close().timeout(const Duration(seconds: 20));
        if (resp.statusCode != HttpStatus.partialContent) {
          await resp.drain<void>();
          throw StateError(
              '分片请求未得到 206（HTTP ${resp.statusCode}，通道 ${channel.name}）');
        }
        final IOSink sink =
            part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
        try {
          await resp
              .timeout(const Duration(seconds: 30))
              .map((List<int> chunk) {
            sink.add(chunk);
            onBytes(chunk.length);
            return chunk;
          }).drain<void>();
          await sink.flush();
        } finally {
          await sink.close();
        }
        final int nowHave = part.lengthSync();
        if (start + nowHave - 1 < end) {
          throw StateError('分片中断：$nowHave/${end - start + 1}');
        }
        return;
      } on Object catch (e) {
        lastError = e;
      }
    }
    throw StateError('分片 $start-$end 重试 3 次仍失败：$lastError');
  }

  Future<void> _downloadSingle(
    HttpClient client,
    String url,
    File file,
    void Function(int received, int total)? onProgress,
  ) async {
    final HttpClientRequest req =
        await client.openUrl('GET', Uri.parse(url));
    req.headers.set('User-Agent', _browserUA);
    if (githubToken.isNotEmpty && url.startsWith('https://github.com/')) {
      req.headers.set('Authorization', 'Bearer $githubToken');
      req.headers.set('Accept', 'application/octet-stream');
    }
    final HttpClientResponse resp =
        await req.close().timeout(const Duration(seconds: 30));
    if (resp.statusCode != HttpStatus.ok) {
      await resp.drain<void>();
      throw StateError('下载失败：HTTP ${resp.statusCode}（$url）');
    }
    final int total = resp.contentLength;
    final IOSink sink = file.openWrite();
    var received = 0;
    try {
      await resp.timeout(const Duration(seconds: 30)).map((List<int> chunk) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total > 0 ? total : received);
        return chunk;
      }).drain<void>();
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (total > 0 && received != total) {
      throw StateError('下载不完整：$received/$total 字节（连接中断），请重试');
    }
  }
}

/// 一条下载通道（顶层类，供 UpdateService 内部各下载方法共享）。
class _Channel {
  _Channel(this.name, this.url);

  final String name;
  final String url;

  /// 探测得到的吞吐（字节/秒），0 表示不可用。
  double speed = 0;
}
