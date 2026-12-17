import 'dart:convert';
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
    final String helper = 'test/fixtures/memory_process_r97.dart';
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

  test('旧设备导出、新设备导入并在重启后召回，会话决策一并迁移', () async {
    final String helper = 'test/fixtures/memory_process_r97.dart';
    final String? flutterRoot = Platform.environment['FLUTTER_ROOT'];
    final String dart = flutterRoot == null
        ? 'dart'
        : '$flutterRoot/bin/cache/dart-sdk/bin/dart';
    final Directory oldDevice = await Directory.systemTemp.createTemp(
      'tga-memory-old-r97-',
    );
    final Directory newDevice = await Directory.systemTemp.createTemp(
      'tga-memory-new-r97-',
    );
    addTearDown(() async {
      await oldDevice.delete(recursive: true);
      await newDevice.delete(recursive: true);
    });

    final MemoryStore oldStore = MemoryStore(oldDevice);
    await oldStore.saveFact(
      '正在进行：跨会话记忆先完成换机迁移，再做摘要压缩。',
      source: 'ongoing-work',
      tags: const <String>['decision'],
    );
    await oldStore.learnTurn('migration-session', 'user', '下次直接沿用 SQLite 方案');
    final ProcessResult exported = await Process.run(dart, <String>[
      'run',
      helper,
      oldDevice.path,
      'export',
    ]);
    expect(exported.exitCode, 0, reason: exported.stderr.toString());
    final File snapshot = File('${root.path}/memory-switch.json');
    await snapshot.writeAsString(exported.stdout.toString().trim());

    final ProcessResult imported = await Process.run(dart, <String>[
      'run',
      helper,
      newDevice.path,
      'import',
      snapshot.path,
    ]);
    expect(imported.exitCode, 0, reason: imported.stderr.toString());
    expect(imported.stdout.toString(), contains('"added":1'));
    expect(imported.stdout.toString(), contains('"sessions":1'));

    final ProcessResult recalled = await Process.run(dart, <String>[
      'run',
      helper,
      newDevice.path,
      'read-any',
    ]);
    expect(recalled.exitCode, 0, reason: recalled.stderr.toString());
    expect(recalled.stdout.toString(), contains('正在进行'));
    final MemoryStore newStore = MemoryStore(newDevice);
    final List<String> points = await newStore.sessionSummary(
      'migration-session',
    );
    expect(points.single, contains('SQLite'));
    final List<MemoryFact> decisions = await newStore.searchFacts('换机 迁移 摘要');
    expect(decisions.single.text, contains('正在进行'));

    // 同一快照重复导入必须按 id 去重，不能复制记忆。
    final ProcessResult again = await Process.run(dart, <String>[
      'run',
      helper,
      newDevice.path,
      'import',
      snapshot.path,
    ]);
    expect(again.exitCode, 0);
    expect(again.stdout.toString(), contains('"added":0'));
    expect(again.stdout.toString(), contains('"sessions":0'));
    expect(await newStore.listFacts(), hasLength(1));
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('明确进展跨进程保留并在相关新会话沿用，完成后归档', () async {
    final MemoryStore store = MemoryStore(root);
    final MemorySaveResult? saved = await store.rememberProgressFromUser(
      '我们决定先用 SQLite WAL 完成跨会话记忆，再做摘要压缩。',
    );
    expect(saved?.ok, isTrue);
    expect(await store.listFacts(tags: const <String>['ongoing']), hasLength(1));
    expect(await store.activeProgressBlock('明天带伞吗'), isEmpty);
    expect(await store.activeProgressBlock('继续上次的数据库方案'), contains('SQLite WAL'));

    // 普通提问和一次性短指令不应进入长期进展。
    expect(await store.rememberProgressFromUser('SQLite 以后数据多了怎么办？'), isNull);
    expect(await store.rememberProgressFromUser('先跑测试'), isNull);
    expect(
      await store.rememberProgressFromUser('帮我决定先做缓存还是先做测试。'),
      isNull,
    );
    expect(await store.listFacts(tags: const <String>['ongoing']), hasLength(1));

    final MemoryStore restarted = MemoryStore(root);
    expect(await restarted.activeProgressBlock('继续记忆项目'), contains('SQLite WAL'));
    final MemorySaveResult? done = await restarted.rememberProgressFromUser(
      'SQLite WAL 跨会话记忆已经做完了',
    );
    expect(done?.ok, isTrue);
    expect(done?.reason, 'progress-completed');
    final MemoryStore afterDone = MemoryStore(root);
    expect(await afterDone.listFacts(tags: const <String>['ongoing']), isEmpty);
    expect(await afterDone.activeProgressBlock('继续上次的数据库方案'), isEmpty);
  });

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
    final MemoryImportResult importFailed = await failing.importSnapshot(
      <String, dynamic>{
        'format': 'tangram-memory',
        'version': 1,
        'facts': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'import-write-failure',
            'text': '这次导入不能只留在内存',
            'source': 'test',
            'tags': <String>['decision'],
            'created_at': 1.0,
          },
        ],
        'sessions': <String, dynamic>{},
      },
    );
    expect(importFailed.ok, isFalse);
    expect(importFailed.reason, 'write-failed');
    expect(await failing.listFacts(), isEmpty);
    await broken.delete(recursive: true);

    final MemoryStore privateStore = MemoryStore(root);
    await privateStore.learnTurn(
      'secret-session',
      'user',
      'token=sk-r97-not-a-real-secret-abcdefghijklmnop',
    );
    await privateStore.learnTurn('normal-session', 'user', '沿用 SQLite 方案');
    final Map<String, dynamic> snapshot = await privateStore.exportSnapshot();
    final String encoded = jsonEncode(snapshot);
    expect(encoded, isNot(contains('sk-r97-not-a-real-secret')));
    expect(encoded, contains('normal-session'));
    expect(encoded, contains('SQLite'));
  });
}
