
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:tangram/harness/download_race_core.dart' as race
    show assignSpeedIndices, deriveMirrors;
import 'package:tangram/harness/store.dart';

final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

bool isValidSha256(String value) => _sha256Pattern.hasMatch(value);

Future<String> sha256OfFile(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}

/// 一条下载通道：一个可达的镜像 URL + 实测吞吐（字节/秒）。
/// 竞速阶段并发探测各通道，随后把分片优先分配给快通道。
class DownloadChannel {
  DownloadChannel(this.url, {this.label = '', this.speed = 0});

  final String url;
  final String label;
  double speed;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'url': url,
        'label': label,
        'speed_bps': speed,
      };
}

class DownloadJob {
  DownloadJob({
    required this.id,
    required this.url,
    required this.target,
    required this.chunks,
    required this.totalBytes,
    required this.resumable,
    List<DownloadChannel>? channels,
  }) : channels = channels ?? <DownloadChannel>[DownloadChannel(url)];

  final String id;
  final String url;
  final String target;
  final int chunks;
  final int totalBytes;
  final bool resumable;

  /// 参与竞速的通道；第一个为主 URL，始终存在。
  final List<DownloadChannel> channels;

  String status = 'running';
  String? error;
  String? expectedSha256;
  String? actualSha256;
  DateTime startedAt = DateTime.now();
  DateTime? finishedAt;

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
        if (channels.length > 1)
          'channels': channels.map((DownloadChannel c) => c.toJson()).toList(),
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

  /// 开始下载。
  ///
  /// [urls] 为可选镜像列表（可与 [url] 不同源），竞速阶段并发探测每条通道的
  /// 实测吞吐，随后按速度加权把分片分配给快通道，实现「多通道竞速 + 分片
  /// 聚合 + 断点续传」。未传 [urls] 时行为与旧版单 URL 完全一致。
  Future<DownloadJob> start(
    String url, {
    String? filename,
    int chunks = 4,
    String? expectedSha256,
    int expectedBytes = 0,
    List<String>? urls,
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

    // 自动镜像推导：HuggingFace 官方 ↔ hf-mirror 国内镜像互为候选，
    // ModelScope 的 www 变体互为候选。仅在默认 urls 未显式给出时补充，
    // 这样所有模型下载入口无需改动即可获得多通道竞速能力。
    final List<String> autoMirrors = race.deriveMirrors(url);
    final List<String> rawUrls = <String>[
      url,
      ...autoMirrors,
      ...?urls,
    ];
    final List<String> uniqueUrls = <String>[];
    for (final String u in rawUrls) {
      if (u.trim().isNotEmpty && !uniqueUrls.contains(u)) uniqueUrls.add(u);
    }
    final List<DownloadChannel> candidates = <DownloadChannel>[
      for (int i = 0; i < uniqueUrls.length; i++)
        DownloadChannel(uniqueUrls[i], label: i == 0 ? 'primary' : 'mirror$i'),
    ];

    int total = 0;
    var resumable = false;
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 10);
      final req = await client.headUrl(Uri.parse(url));
      final resp = await req.close().timeout(const Duration(seconds: 15));
      total = resp.contentLength;
      resumable = resp.headers.value('accept-ranges')?.toLowerCase() == 'bytes';
      client.close(force: true);
    } on Object catch (e) {

      resumable = false;
      total = 0;
      _lastProbeError = '$e';
    }

    if (expectedBytes > total) {
      total = expectedBytes;

    }

    // 多通道竞速：并发探测每条可达通道的实测吞吐，快的通道优先参与分片。
    // HEAD 拿不到长度时，用 Range 探测从第一条可用通道补回真实总长。
    if (candidates.length > 1) {
      await _raceChannels(candidates, total);
      final fastest = candidates.where((DownloadChannel c) => c.speed > 0).toList()
        ..sort((DownloadChannel a, DownloadChannel b) =>
            b.speed.compareTo(a.speed));
      if (total <= 0 && fastest.isNotEmpty) {
        final probed = await _probeTotal(fastest.first.url);
        if (probed > 0) total = probed;
        if (total > 0 && expectedBytes <= 0) resumable = true;
      }
      // 只保留可用通道；主 URL 即使探测失败也保留作为最后兜底。
      final List<DownloadChannel> alive = <DownloadChannel>[
        ...fastest,
        if (!fastest.any((DownloadChannel c) => c.url == url))
          candidates.first,
      ];
      candidates
        ..clear()
        ..addAll(alive);
    }

    int n = 1;
    if (resumable && total > 1024 * 1024) {
      final int floor = chunks > 1 ? chunks : 4;
      int adaptive = floor;
      if (total >= 4 * 1024 * 1024 * 1024) {
        adaptive = 8;
      } else if (total >= 1024 * 1024 * 1024) {
        adaptive = floor >= 8 ? floor : 8;
      } else if (total >= 512 * 1024 * 1024) {
        adaptive = floor >= 6 ? floor : 6;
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
      channels: candidates,
    );
    job.expectedSha256 = expected;
    _jobs[id] = job;
    unawaited(_setKeepAlive(true));
    unawaited(_run(job));
    return job;
  }

  String? _lastProbeError;
  String? get lastProbeError => _lastProbeError;

  /// 并发探测每条通道的实测吞吐（字节/秒）。探测失败或明显不可达的通道
  /// speed 保持 0，后续分片分配会自动跳过。
  static const int _probeBytes = 128 * 1024;

  Future<void> _raceChannels(List<DownloadChannel> channels, int total) async {
    await Future.wait<void>(channels.map(
      (DownloadChannel c) => _probeChannel(c),
    ));
  }

  Future<void> _probeChannel(DownloadChannel c) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    final Stopwatch sw = Stopwatch()..start();
    try {
      final HttpClientRequest req =
          await client.getUrl(Uri.parse(c.url)).timeout(const Duration(seconds: 8));
      req.headers.set('range', 'bytes=0-${_probeBytes - 1}');
      req.followRedirects = true;
      final HttpClientResponse resp =
          await req.close().timeout(const Duration(seconds: 10));
      if (resp.statusCode != HttpStatus.partialContent &&
          resp.statusCode != HttpStatus.ok) {
        await resp.drain<void>();
        return;
      }
      int got = 0;
      await for (final List<int> chunk in resp.timeout(const Duration(seconds: 10))) {
        got += chunk.length;
        if (got >= _probeBytes) break;
      }
      sw.stop();
      if (got > 0 && sw.elapsedMicroseconds > 0) {
        c.speed = got * 1000000 / sw.elapsedMicroseconds;
      }
    } on Object {
      // 探测失败即视为该通道不可用（speed = 0）。
    } finally {
      client.close(force: true);
    }
  }

  /// 用 Range: bytes=0-0 从 Content-Range 解析真实总长，避免 HEAD 被拦。
  Future<int> _probeTotal(String url) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8);
    try {
      final HttpClientRequest req =
          await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 10));
      req.headers.set('range', 'bytes=0-0');
      req.followRedirects = true;
      final HttpClientResponse resp =
          await req.close().timeout(const Duration(seconds: 12));
      await resp.drain<void>();
      final String range = resp.headers.value('content-range') ?? '';
      final Match? m = RegExp(r'/(\d+)\s*$').firstMatch(range);
      if (m != null) return int.parse(m.group(1)!);
      if (resp.contentLength > 1) return resp.contentLength;
      return 0;
    } on Object {
      return 0;
    } finally {
      client.close(force: true);
    }
  }

  /// 按实测速度把 n 个分片分配到通道：快通道保底 1 片，其余按速度占比
  /// 加权；不可达通道不参与。单通道时全部落在该通道，行为兼容旧版。
  /// 具体分配算法在 download_race_core.dart，可脱离 Flutter 独立测试。
  static List<DownloadChannel> assignChannels(
    List<DownloadChannel> pool,
    int n,
  ) {
    if (pool.isEmpty) return const <DownloadChannel>[];
    final List<int> idx = race.assignSpeedIndices(
      pool.map((DownloadChannel c) => c.speed.toDouble()).toList(),
      n,
    );
    return List<DownloadChannel>.generate(
      idx.length,
      (int i) => pool[idx[i]],
      growable: false,
    );
  }

  Future<void> _run(DownloadJob job) async {

    Timer? notifyTimer;
    if (Platform.isAndroid) {
      unawaited(_reportNotification(job));
      notifyTimer = Timer.periodic(const Duration(milliseconds: 400), (_) {
        if (job.status == 'running') unawaited(_reportNotification(job));
      });
    }
    try {

      final Directory targetDirectory = File(job.target).parent;
      if (!await targetDirectory.exists()) {
        await targetDirectory.create(recursive: true);
      }
      final sidecar = File('${job.target}.tangram_dl.json');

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
        'channels': job.channels.map((DownloadChannel c) => c.url).toList(),
        'started_at': DateTime.now().toIso8601String(),
      }), flush: true);

      if (job.chunks <= 1) {
        await _downloadWhole(job);
      } else {
        final futures = <Future<void>>[];
        final size = job.totalBytes ~/ job.chunks;
        // 按竞速结果把分片加权分配到各通道；快通道承担更多字节。
        final List<DownloadChannel> assign = assignChannels(job.channels, job.chunks);
        for (var i = 0; i < job.chunks; i++) {
          final start = i * size;
          final end = (i == job.chunks - 1) ? job.totalBytes - 1 : (start + size - 1);
          futures.add(_downloadChunk(job, i, start, end, assign[i]));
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

      final File target = File(job.target);
      if (await target.exists()) {
        try {
          await target.delete();
        } on Object {

        }
      }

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

  static const MethodChannel _keepAlive =
      MethodChannel('tga/model_download');

  Future<void> _setKeepAlive(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      await _keepAlive.invokeMethod<void>(
          on ? 'startKeepAlive' : 'stopKeepAlive');
    } on Object {

    }
  }

  Future<void> _reportNotification(DownloadJob job, {bool done = false}) async {
    if (!Platform.isAndroid) return;
    try {
      final prog = progress(job);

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
    // 单分片也优先走竞速最快的通道，失败再回退主 URL。
    final List<DownloadChannel> ranked = job.channels
        .where((DownloadChannel c) => c.speed > 0)
        .toList()
      ..sort((DownloadChannel a, DownloadChannel b) =>
          b.speed.compareTo(a.speed));
    if (!ranked.any((DownloadChannel c) => c.url == job.channels.first.url)) {
      ranked.add(job.channels.first);
    }
    Object? lastError;
    for (final DownloadChannel channel in ranked) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      _registerClient(job, client);
      IOSink? sink;
      try {
        _throwIfCancelled(job);
        final req = await client.getUrl(Uri.parse(channel.url));
        req.followRedirects = true;
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          throw HttpException('HTTP ${resp.statusCode}', uri: Uri.parse(channel.url));
        }
        sink = File('${job.target}.part0').openWrite(mode: FileMode.write);

        await sink.addStream(resp.timeout(const Duration(seconds: 30)));
        await sink.close();
        sink = null;
        _throwIfCancelled(job);
        await File('${job.target}.part0').rename(job.target);
        return;
      } on Object catch (e) {
        lastError = e;
        try {
          await sink?.close();
        } on Object {

        }
        if (job.status == 'cancelled') {
          _throwIfCancelled(job);
        }
      } finally {
        client.close(force: true);
        _unregisterClient(job, client);
      }
    }
    throw HttpException('整段下载失败：$lastError', uri: Uri.parse(job.url));
  }

  Future<void> _downloadChunk(
    DownloadJob job,
    int index,
    int start,
    int end,
    DownloadChannel primary,
  ) async {
    final part = File('${job.target}.part$index');
    final int expectedBytes = end - start + 1;
    int offset = start;
    if (part.existsSync()) {
      final existing = part.lengthSync();
      if (existing == expectedBytes) return;
      if (existing > expectedBytes) {
        await part.delete();
        offset = start;
      } else {
        offset = start + existing;
      }
    }

    // 轮转通道：首选竞速分配给本片的快通道，失败则切到其它镜像。
    // 每条通道最多重试 2 次，避免单源抖动拖垮整片。
    final List<DownloadChannel> rotation = <DownloadChannel>[
      primary,
      ...job.channels.where(
        (DownloadChannel c) => c.url != primary.url && c.speed > 0,
      ),
      if (job.channels.any((DownloadChannel c) => c.url == job.url) &&
          primary.url != job.url)
        job.channels.firstWhere((DownloadChannel c) => c.url == job.url),
    ];
    Object? lastError;
    for (int attempt = 0; attempt < 6; attempt++) {
      final DownloadChannel channel = rotation[attempt % rotation.length];
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15);
      _registerClient(job, client);
      IOSink? sink;
      try {
        _throwIfCancelled(job);
        final req = await client.getUrl(Uri.parse(channel.url));
        req.headers.set('range', 'bytes=$offset-$end');
        req.followRedirects = true;
        final resp = await req.close().timeout(const Duration(seconds: 30));
        if (resp.statusCode != 206 && resp.statusCode != 200) {
          throw HttpException('分片 $index HTTP ${resp.statusCode}',
              uri: Uri.parse(channel.url));
        }

        // 服务端忽略 Range 返回整段（200）时，必须从分片起点重写，
        // 否则续传会把整文件追加到已有分片之后造成长度错误。
        if (resp.statusCode == 200 && offset > start) {
          offset = start;
          if (part.existsSync()) await part.delete();
        }
        sink = part.openWrite(mode: FileMode.append);
        await sink.addStream(resp);
        await sink.close();
        sink = null;
        final int actualBytes = await part.length();
        if (actualBytes != expectedBytes) {
          throw HttpException(
            '分片 $index 长度不完整：应为 $expectedBytes B，实际 $actualBytes B',
            uri: Uri.parse(channel.url),
          );
        }
        _throwIfCancelled(job);
        return;
      } on Object catch (e) {
        lastError = e;
        try {
          await sink?.close();
        } on Object {

        }
        if (job.status == 'cancelled') {
          _throwIfCancelled(job);
        }
        // 切换通道后立即重试，无需退避（换源已规避同一故障点）。
        // 只有把所有通道都轮过一遍后，才做指数退避。
        if (attempt >= rotation.length - 1) {
          final int backoff = 1 << (attempt - rotation.length + 1);
          await Future<void>.delayed(Duration(seconds: backoff));
        }
      } finally {
        client.close(force: true);
        _unregisterClient(job, client);
      }
      // 重新读取断点，下一轮从新通道续传。
      final existing = part.existsSync() ? part.lengthSync() : 0;
      if (existing == expectedBytes) return;
      if (existing > expectedBytes) await part.delete();
      offset = start + (existing > expectedBytes ? 0 : existing);
    }
    throw HttpException('分片 $index 下载失败：$lastError', uri: Uri.parse(job.url));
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

  bool cancel(String id) {
    final job = _jobs[id];
    if (job == null || job.status != 'running') return false;
    job.status = 'cancelled';

    for (final HttpClient client in _activeClients[id] ?? <HttpClient>{}) {
      client.close(force: true);
    }
    return true;
  }

  static String _safeName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return cleaned.isEmpty ? 'model.gguf' : cleaned;
  }

  /// 从主 URL 推导同构镜像（委托至 download_race_core.dart）。
  static List<String> deriveMirrors(String url) => race.deriveMirrors(url);
}
