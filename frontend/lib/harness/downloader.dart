/// Tangram 分片断点续传下载器 —— 纯 Dart 实现。
///
/// 移植自 `myniqx/downloadx`（分片 Range / 断点 sidecar / 空闲停滞恢复）的
/// 核心思路：先用 HEAD 探测 Content-Length 与 Accept-Ranges，再按分片并发
/// GET `Range: bytes=a-b`，每片独立写 `.partN` 临时文件并把已下载字节记入
/// `.tangram_dl.json` sidecar；中断后重启从 sidecar 记录的偏移续传，全部分片
/// 完成后原子合并成目标文件。所有进度来自真实落盘字节数，不编造百分比。


import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:tangram/harness/store.dart';

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

/// 是否为规范化（小写 64 位 hex）的 SHA-256 摘要。
bool isValidSha256(String value) => _sha256Pattern.hasMatch(value);

/// 流式计算文件真实 SHA-256，避免一次性把大模型文件读入内存。
Future<String> sha256OfFile(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}

class DownloadJob {
  DownloadJob({
    required this.id,
    required this.url,
    required this.target,
    required this.chunks,
    required this.totalBytes,
    required this.resumable,
  });

  final String id;
  final String url;
  final String target;
  final int chunks;
  final int totalBytes;
  final bool resumable;

  String status = 'running';
  String? error;
  String? expectedSha256;
  String? actualSha256;
  DateTime startedAt = DateTime.now();
  DateTime? finishedAt;

  /// 仅当提供了期望摘要且实际摘要与之相等时为 true。
  bool get verified =>
      expectedSha256 != null && expectedSha256 == actualSha256;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'job_id': id,
        'url': url,
        'target': target,
        'chunks': chunks,
        'total_bytes': totalBytes,
        'resumable': resumable,
        'status': status,
        if (error != null) 'error': error,
        if (actualSha256 != null) 'sha256': actualSha256,
        if (expectedSha256 != null) 'expected_sha256': expectedSha256,
        if (verified) 'verified': true,
        'started_at': startedAt.toIso8601String(),
        if (finishedAt != null) 'finished_at': finishedAt!.toIso8601String(),
      };
}

class DownloadManager {
  DownloadManager(this.store);

  final HarnessStore store;
  final Map<String, DownloadJob> _jobs = <String, DownloadJob>{};
  final Map<String, Set<HttpClient>> _activeClients =
      <String, Set<HttpClient>>{};
  int _seq = 0;

  DownloadJob? job(String id) => _jobs[id];

  List<Map<String, dynamic>> get all =>
      _jobs.values.map((DownloadJob j) => j.toJson()).toList(growable: false);

  /// 真实进度：统计各分片临时文件已落盘字节。
  Map<String, dynamic> progress(DownloadJob job) {
    var done = 0;
    final parts = <Map<String, dynamic>>[];
    for (var i = 0; i < job.chunks; i++) {
      final f = File('${job.target}.part$i');
      final int bytes = f.existsSync() ? f.lengthSync() : 0;
      done += bytes;
      parts.add(<String, dynamic>{'index': i, 'downloaded': bytes});
    }
    final total = job.totalBytes > 0 ? job.totalBytes : done;
    final percent = total > 0 ? (done * 100 / total).clamp(0, 100) : 0;
    return <String, dynamic>{
      'job_id': job.id,
      'status': job.status,
      'downloaded': done,
      'total': total,
      'percent': double.parse(percent.toStringAsFixed(1)),
      'parts': parts,
      'target': job.target,
      'error': job.error,
    };
  }

  /// 启动一次真实下载。返回 job_id；网络/文件失败如实写入 job.error。
  ///
  /// [expectedSha256] 非空时必须是 64 位 hex（大小写不敏感），下载完成后
  /// 校验真实文件摘要，不匹配则删除目标文件并标记失败。
  Future<DownloadJob> start(
    String url, {
    String? filename,
    int chunks = 4,
    String? expectedSha256,
    int expectedBytes = 0,
  }) async {
    final name = (filename?.isNotEmpty == true)
        ? filename!
        : _safeName(Uri.tryParse(url)?.pathSegments.last ?? 'model.gguf');
    final target = '${store.sub('downloads').path}/$name';
    final id = 'dl-${DateTime.now().millisecondsSinceEpoch}-${++_seq}';

    String? expected;
    if (expectedSha256 != null) {
      final normalized = expectedSha256.trim().toLowerCase();
      if (!isValidSha256(normalized)) {
        final job = DownloadJob(
          id: id,
          url: url,
          target: target,
          chunks: 1,
          totalBytes: 0,
          resumable: false,
        );
        job.status = 'failed';
        job.error = 'expected_sha256 不是合法 SHA-256';
        job.finishedAt = DateTime.now();
        _jobs[id] = job;
        return job;
      }
      expected = normalized;
    }

    // 先探测真实大小与是否支持 Range。
    int total = 0;
    var resumable = false;
    try {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      final req = await client.headUrl(Uri.parse(url));
      final resp = await req.close().timeout(const Duration(seconds: 15));
      total = resp.contentLength;
      resumable = resp.headers.value('accept-ranges')?.toLowerCase() == 'bytes';
      client.close(force: true);
    } on Object catch (e) {
      // HEAD 失败不阻断：退化为单流 GET，进度按实际落盘字节统计。
      resumable = false;
      total = 0;
      _lastProbeError = '$e';
    }
    // CDN 的 HEAD 有时返回错误/重定向页大小（例如 117MB），
    // 以目录里的真实文件大小为准，否则进度会假 100% 后连接断开。
    if (expectedBytes > total) {
      total = expectedBytes;
      // 已知预期大小不代表支持 Range；并行仍只信 HEAD 的 accept-ranges。
    }

    // 分片数自适应提速：大 GGUF 在弱网/高延迟 CDN 上单连接吞吐受限，
    // 8 路 Range 并行能显著提升聚合带宽。按已探测的真实文件大小上调分片，
    // 调用方给的 chunks 作为下限（默认 4），上限 8；小文件/不支持 Range 退单流。
    int n = 1;
    if (resumable && total > 1024 * 1024) {
      final int floor = chunks > 1 ? chunks : 4;
      int adaptive = floor;
      if (total >= 4 * 1024 * 1024 * 1024) {
        adaptive = 8; // >=4GB：顶格 8 路
      } else if (total >= 1024 * 1024 * 1024) {
        adaptive = floor >= 8 ? floor : 8; // >=1GB：8 路
      } else if (total >= 512 * 1024 * 1024) {
        adaptive = floor >= 6 ? floor : 6; // >=512MB：6 路
      }
      n = adaptive.clamp(1, 8);
    }
    final job = DownloadJob(
      id: id,
      url: url,
      target: target,
      chunks: n,
      totalBytes: total,
      resumable: resumable,
    );
    job.expectedSha256 = expected;
    _jobs[id] = job;
    unawaited(_setKeepAlive(true));
    unawaited(_run(job));
    return job;
  }

  String? _lastProbeError;
  String? get lastProbeError => _lastProbeError;

  Future<void> _run(DownloadJob job) async {
    // 进度上报定时器：Android 上每 400ms 把真实落盘字节刷到通知栏，
    // 让「模型名 + 百分比 + 已下载/总量」在下拉通知里实时可见。
    Timer? notifyTimer;
    if (Platform.isAndroid) {
      unawaited(_reportNotification(job));
      notifyTimer = Timer.periodic(const Duration(milliseconds: 400), (_) {
        if (job.status == 'running') unawaited(_reportNotification(job));
      });
    }
    try {
      // overrideForTest 或被清理过的工作区可能尚未创建 downloads/。
      final Directory targetDirectory = File(job.target).parent;
      if (!await targetDirectory.exists()) {
        await targetDirectory.create(recursive: true);
      }
      final sidecar = File('${job.target}.tangram_dl.json');
      // 恢复断点：sidecar 存在且 url/size 一致时保留 .partN 续传。
      if (sidecar.existsSync()) {
        try {
          final m = jsonDecode(await sidecar.readAsString()) as Map<String, dynamic>;
          if (m['url'] != job.url || m['total_bytes'] != job.totalBytes) {
            await _cleanParts(job);
          }
        } on Object {
          await _cleanParts(job);
        }
      }
      await sidecar.writeAsString(jsonEncode(<String, dynamic>{
        'url': job.url,
        'total_bytes': job.totalBytes,
        'chunks': job.chunks,
        'target': job.target,
        'started_at': DateTime.now().toIso8601String(),
      }), flush: true);

      if (job.chunks <= 1) {
        await _downloadWhole(job);
      } else {
        final futures = <Future<void>>[];
        final size = job.totalBytes ~/ job.chunks;
        for (var i = 0; i < job.chunks; i++) {
          final start = i * size;
          final end = (i == job.chunks - 1) ? job.totalBytes - 1 : (start + size - 1);
          futures.add(_downloadChunk(job, i, start, end));
        }
        await Future.wait(futures);
        _throwIfCancelled(job);
        await _merge(job);
      }
      _throwIfCancelled(job);
      final targetFile = File(job.target);
      if (job.totalBytes > 0) {
        final int actualBytes = await targetFile.length();
        if (actualBytes != job.totalBytes) {
          await targetFile.delete();
          throw HttpException(
            '下载长度不完整：应为 ${job.totalBytes} B，实际 $actualBytes B',
            uri: Uri.parse(job.url),
          );
        }
      }
      job.actualSha256 = await sha256OfFile(targetFile);
      _throwIfCancelled(job);
      if (job.expectedSha256 != null &&
          job.expectedSha256 != job.actualSha256) {
        await targetFile.delete();
        job.status = 'failed';
        job.error = 'SHA-256 校验失败：期望 ${job.expectedSha256}，'
            '实际 ${job.actualSha256}';
        job.finishedAt = DateTime.now();
        return;
      }
      job.status = 'done';
      job.finishedAt = DateTime.now();
    } on Object catch (e) {
      final bool wasCancelled = job.status == 'cancelled';
      if (!wasCancelled) job.error = '$e';
      // 网络中断、分片缺失或合并失败时，target 可能已被创建/部分写入。
      // 模型扫描只认 .gguf 文件名，绝不能让这种半成品被当成完整权重。
      // .partN 不受影响，仍可在下次任务中按 offset 续传。
      final File target = File(job.target);
      if (await target.exists()) {
        try {
          await target.delete();
        } on Object {
          // 删除失败时保留原错误；下次同目标下载会以 write 模式截断合并。
        }
      }
      // 清理完成后再发布 failed，避免轮询方先看到失败终态、随后又看到
      // 尚未删除的坏目标。若清理期间用户取消，则保留取消终态。
      if (!wasCancelled && job.status != 'cancelled') {
        job.status = 'failed';
      }
    } finally {
      final List<HttpClient> remaining =
          List<HttpClient>.of(_activeClients[job.id] ?? <HttpClient>{});
      for (final HttpClient client in remaining) {
        client.close(force: true);
      }
      _activeClients.remove(job.id);
      notifyTimer?.cancel();
      if (job.status != 'running') {
        job.finishedAt ??= DateTime.now();
      }
      // 终态刷新：仅当没有其它仍在下载的任务时，才把通知栏更新为「完成/失败」，
      // 避免多任务并行时先完成的任务把正在下载的任务的通知覆盖成「完成」。
      final bool othersRunning = _jobs.values.any(
          (DownloadJob j) => j.id != job.id && j.status == 'running');
      if (!othersRunning) {
        await _reportNotification(job, done: true);
      }
    }
    if (!_jobs.values.any((DownloadJob j) => j.status == 'running')) {
      unawaited(_setKeepAlive(false));
    }
  }

  /// Android 前台服务保活：让 Dart 下载在退到后台后继续跑。
  static const MethodChannel _keepAlive =
      MethodChannel('tga/model_download');

  Future<void> _setKeepAlive(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _keepAlive.invokeMethod<void>(
          on ? 'startKeepAlive' : 'stopKeepAlive');
    } on Object {
      // 原生层缺失时退化为普通前台下载，不阻断任务。
    }
  }

  /// 把真实下载进度上报到 Android 前台服务通知栏：标题=模型名，
  /// 内容=百分比 + 已下载/总量。非 Android / 原生层缺失时静默忽略。
  Future<void> _reportNotification(DownloadJob job, {bool done = false}) async {
    if (!Platform.isAndroid) return;
    try {
      final prog = progress(job);
      // 模型名优先用目标文件名（去掉 .gguf/.bin 后缀），比 URL 更可读。
      final base = job.target.split(RegExp(r'[\\/]')).last;
      final name = base.replaceFirst(RegExp(r'\.(gguf|bin)$', caseSensitive: false), '');
      await _keepAlive.invokeMethod<void>('updateProgress', <String, dynamic>{
        'job_id': job.id,
        'model_name': name,
        'percent': prog['percent'],
        'downloaded': prog['downloaded'],
        'total': prog['total'],
        'done': done || job.status == 'done' || job.status == 'failed',
      });
    } on Object {
      // 通知刷新失败不影响下载本身。
    }
  }

  void _registerClient(DownloadJob job, HttpClient client) {
    _activeClients.putIfAbsent(job.id, () => <HttpClient>{}).add(client);
  }

  void _unregisterClient(DownloadJob job, HttpClient client) {
    _activeClients[job.id]?.remove(client);
  }

  void _throwIfCancelled(DownloadJob job) {
    if (job.status == 'cancelled') {
      throw const HttpException('下载已由用户取消');
    }
  }

  Future<void> _downloadWhole(DownloadJob job) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    _registerClient(job, client);
    IOSink? sink;
    try {
      _throwIfCancelled(job);
      final req = await client.getUrl(Uri.parse(job.url));
      req.followRedirects = true;
      final resp = await req.close().timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        throw HttpException('HTTP ${resp.statusCode}', uri: Uri.parse(job.url));
      }
      sink = File('${job.target}.part0').openWrite();
      // 空闲 30s 才判停滞：慢但持续推进的下载不被误杀；连接假死则抛错。
      await sink.addStream(resp.timeout(const Duration(seconds: 30)));
      await sink.close();
      sink = null;
      _throwIfCancelled(job);
      await File('${job.target}.part0').rename(job.target);
    } finally {
      try {
        await sink?.close();
      } on Object {
        // 异常路径保留已经落盘的部分；关闭失败不覆盖原始网络错误。
      }
      client.close(force: true);
      _unregisterClient(job, client);
    }
  }

  Future<void> _downloadChunk(
    DownloadJob job,
    int index,
    int start,
    int end,
  ) async {
    final part = File('${job.target}.part$index');
    int offset = start;
    if (part.existsSync()) {
      final existing = part.lengthSync();
      if (existing == end - start + 1) return; // 该分片已完成
      if (existing > end - start + 1) {
        await part.delete();
        offset = start;
      } else {
        offset = start + existing; // 从真实落盘字节续传
      }
    }
    for (var attempt = 0; attempt < 4; attempt++) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      _registerClient(job, client);
      IOSink? sink;
      try {
        _throwIfCancelled(job);
        final req = await client.getUrl(Uri.parse(job.url));
        req.headers.set('range', 'bytes=$offset-$end');
        req.followRedirects = true;
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.statusCode != 206 && resp.statusCode != 200) {
          throw HttpException('分片 $index HTTP ${resp.statusCode}',
              uri: Uri.parse(job.url));
        }
        // 服务器忽略 Range 返回 200 时，不能在旧分片后追加，必须重写。
        if (resp.statusCode == 200 && offset > start) {
          offset = start;
          if (part.existsSync()) await part.delete();
        }
        sink = part.openWrite(mode: FileMode.append);
        await sink.addStream(resp);
        await sink.close();
        sink = null;
        final int expectedBytes = end - start + 1;
        final int actualBytes = await part.length();
        if (actualBytes != expectedBytes) {
          throw HttpException(
            '分片 $index 长度不完整：应为 $expectedBytes B，实际 $actualBytes B',
            uri: Uri.parse(job.url),
          );
        }
        _throwIfCancelled(job);
        return;
      } on Object catch (e) {
        try {
          await sink?.close();
        } on Object {
          // 关闭失败继续重试。
        }
        if (job.status == 'cancelled') {
          _throwIfCancelled(job);
        }
        if (attempt >= 3) {
          throw HttpException('分片 $index 下载失败：$e',
              uri: Uri.parse(job.url));
        }
        // 连接被 CDN 提前关闭时，等 1/2/4 秒后从已落盘字节继续。
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
        final existing = part.existsSync() ? part.lengthSync() : 0;
        if (existing == end - start + 1) return;
        if (existing > end - start + 1) await part.delete();
        offset = start + (existing > end - start + 1 ? 0 : existing);
      } finally {
        client.close(force: true);
        _unregisterClient(job, client);
      }
    }
  }

  Future<void> _merge(DownloadJob job) async {
    final out = File(job.target).openWrite();
    for (var i = 0; i < job.chunks; i++) {
      final part = File('${job.target}.part$i');
      if (!part.existsSync()) {
        await out.close();
        throw StateError('分片 $i 缺失，无法合并');
      }
      await out.addStream(part.openRead());
    }
    await out.close();
    await _cleanParts(job);
  }

  Future<void> _cleanParts(DownloadJob job) async {
    for (var i = 0; i < job.chunks; i++) {
      final f = File('${job.target}.part$i');
      if (await f.exists()) await f.delete();
    }
  }

  /// 取消任务：标记状态（已落盘分片保留，供下次续传）。
  bool cancel(String id) {
    final job = _jobs[id];
    if (job == null || job.status != 'running') return false;
    job.status = 'cancelled';
    // 仅改状态无法中断 HttpClient 的响应流，后台仍可能落盘甚至完成。
    // 强制关闭该任务的所有连接，catch 会保留 cancelled 终态和已下载分片。
    for (final HttpClient client in _activeClients[id] ?? <HttpClient>{}) {
      client.close(force: true);
    }
    return true;
  }

  static String _safeName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'model.gguf' : cleaned;
  }
}
