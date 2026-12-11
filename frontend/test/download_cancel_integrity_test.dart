import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/downloader.dart';
import 'package:tangram/harness/store.dart';

void main() {
  late Directory tmp;
  late HarnessStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tangram_download_test_');
    HarnessStore.overrideForTest(tmp);
    store = await HarnessStore.instance();
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('cancel 中断真实 HTTP 流，迟到数据不会把任务改成完成', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.contentLength = 1024 * 1024;
      await request.response.addStream(
        Stream<List<int>>.periodic(
          const Duration(milliseconds: 40),
          (i) => List<int>.filled(4096, i % 256),
        ).take(100),
      );
      try {
        await request.response.close();
      } on Object {
        // 客户端取消后连接关闭是预期路径。
      }
    });

    final manager = DownloadManager(store);
    final job = await manager.start(
      'http://127.0.0.1:${server.port}/slow.gguf',
      filename: 'slow.gguf',
    );
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (manager.progress(job)['downloaded'] == 0 &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(manager.progress(job)['downloaded'], greaterThan(0));

    manager.cancel(job.id);
    expect(job.status, 'cancelled');
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(job.status, 'cancelled');
    expect(job.finishedAt, isNotNull);
    expect(File(job.target).existsSync(), isFalse);
    expect(File('${job.target}.part0').existsSync(), isTrue);

    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(job.status, 'cancelled');
    expect(File(job.target).existsSync(), isFalse);
  });

  test('真实 Range 分片合并后长度与 SHA-256 均正确', () async {
    final bytes = List<int>.generate(2 * 1024 * 1024 + 17, (i) => i % 251);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final response = request.response;
      response.headers.set('accept-ranges', 'bytes');
      if (request.method == 'HEAD') {
        response.contentLength = bytes.length;
        await response.close();
        return;
      }
      final range = request.headers.value('range');
      final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range ?? '');
      if (match == null) {
        response.statusCode = 200;
        response.add(bytes);
        await response.close();
        return;
      }
      final start = int.parse(match.group(1)!);
      final end = int.parse(match.group(2)!);
      response.statusCode = 206;
      response.headers.contentLength = end - start + 1;
      response.headers.set('content-range', 'bytes $start-$end/${bytes.length}');
      response.add(bytes.sublist(start, end + 1));
      await response.close();
    });

    final manager = DownloadManager(store);
    final job = await manager.start(
      'http://127.0.0.1:${server.port}/range.gguf',
      filename: 'range.gguf',
      chunks: 4,
      expectedBytes: bytes.length,
    );
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (job.status == 'running' && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(job.status, 'done', reason: job.error);
    final file = File(job.target);
    expect(await file.length(), bytes.length);
    expect(
      await sha256OfFile(file),
      'b057f26faa652e9916aa08eed7e50906151f83de0e878173e9d06e359c0dd75e',
    );
  });

  test('分片下载失败时删除同名旧目标，不留下假完整 GGUF', () async {
    final List<int> bytes = List<int>.filled(2 * 1024 * 1024 + 17, 9);
    final HttpServer server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest request) async {
      final HttpResponse response = request.response;
      response.headers.set('accept-ranges', 'bytes');
      if (request.method == 'HEAD') {
        response.contentLength = bytes.length;
        await response.close();
        return;
      }
      final RegExpMatch? range = RegExp(
        r'bytes=(\d+)-(\d+)',
      ).firstMatch(request.headers.value('range') ?? '');
      final int start = int.parse(range!.group(1)!);
      int end = int.parse(range.group(2)!);
      // 让最后一片提前结束：服务端声明较短 content-length 并只写一半。
      if (start > 0 && end == bytes.length - 1) end = start + 10;
      response.statusCode = 206;
      response.headers.contentLength = end - start + 1;
      response.headers.set(
        'content-range',
        'bytes $start-$end/${bytes.length}',
      );
      response.add(bytes.sublist(start, end + 1));
      await response.close();
    });

    final File staleTarget = File('${store.sub('downloads').path}/bad-merge.gguf');
    await staleTarget.parent.create(recursive: true);
    await staleTarget.writeAsBytes(<int>[1, 2, 3]);

    final DownloadManager manager = DownloadManager(store);
    final DownloadJob job = await manager.start(
      'http://127.0.0.1:${server.port}/bad-merge.gguf',
      filename: 'bad-merge.gguf',
      chunks: 2,
      expectedBytes: bytes.length,
    );
    final DateTime deadline = DateTime.now().add(const Duration(seconds: 15));
    while (job.status == 'running' && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(job.status, 'failed', reason: job.error);
    expect(File(job.target).existsSync(), isFalse);
  });

  test('响应提前结束且无哈希时按总长度判失败，不保留完整目标', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.method == 'HEAD') {
        request.response.contentLength = 0;
        await request.response.close();
        return;
      }
      // 模拟未声明长度、但调用方已知模型应为 4096 B 的响应。
      request.response.contentLength = -1;
      request.response.add(List<int>.filled(1024, 7));
      await request.response.close();
    });

    final manager = DownloadManager(store);
    final job = await manager.start(
      'http://127.0.0.1:${server.port}/truncated.gguf',
      filename: 'truncated.gguf',
      expectedBytes: 4096,
    );
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (job.status == 'running' && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }

    expect(job.status, 'failed');
    expect(job.error, contains('下载长度不完整'));
    expect(job.totalBytes, 4096);
    expect(File(job.target).existsSync(), isFalse);
  });
}
