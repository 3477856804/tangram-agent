import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/memory_store.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('tga-memory-r95-');
  });
  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('两个独立进程写入、退出、重启后召回', () async {
    final String helper = 'test/fixtures/memory_process_r95.dart';
    final String? flutterRoot = Platform.environment['FLUTTER_ROOT'];
    final String dart = flutterRoot == null
        ? 'dart'
        : '$flutterRoot/bin/cache/dart-sdk/bin/dart';
    final ProcessResult write = await Process.run(dart, <String>[
      'run',
      helper,
      root.path,
      'write',
    ]);
    expect(write.exitCode, 0, reason: '${write.stdout}\n${write.stderr}');
    final String raw = await File(
      '${root.path}/memory_layers.json',
    ).readAsString();
    expect(raw, contains('先给结论'));

    final ProcessResult read = await Process.run(dart, <String>[
      'run',
      helper,
      root.path,
      'read',
    ]);
    expect(read.exitCode, 0, reason: '${read.stdout}\n${read.stderr}');
    expect(read.stdout.toString(), contains('recalled:'));
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('密钥拒存；关闭记忆不保存；写盘失败回滚', () async {
    final MemoryStore store = MemoryStore(root);
    final MemorySaveResult secret = await store.saveFact(
      'api_key=NOT_A_REAL_SECRET_R95',
    );
    expect(secret.ok, isFalse);
    expect(secret.reason, 'secret-rejected');
    expect(await store.listFacts(), isEmpty);

    await store.setRemember(false);
    final MemorySaveResult off = await store.saveFact('以后简短回答');
    expect(off.reason, 'remember-off');
    await store.setRemember(true);

    final Directory broken = await Directory.systemTemp.createTemp(
      'tga-memory-broken-r95-',
    );
    final Directory blocker = Directory(
      '${broken.path}/memory_layers.json.tmp',
    );
    await blocker.create(recursive: true);
    final MemoryStore failing = MemoryStore(broken);
    final MemorySaveResult failed = await failing.saveFact('必须回滚的事实');
    expect(failed.ok, isFalse);
    expect(failed.reason, 'write-failed');
    expect(await failing.listFacts(), isEmpty);
    await broken.delete(recursive: true);
  });
}
