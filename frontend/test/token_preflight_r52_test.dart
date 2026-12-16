import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/downloader.dart';
import 'package:tangram/harness/local_trainer.dart';
import 'package:tangram/harness/proot_sandbox.dart';
import 'package:tangram/harness/store.dart';

void main() {
  late Directory root;
  late HarnessStore store;
  late File model;
  late File corpus;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tga-preflight-r52-');
    HarnessStore.overrideForTest(root);
    store = HarnessStore.instanceSyncForTest();
    for (final String dir in <String>['models', 'training', 'sandbox/tools']) {
      Directory('${root.path}/$dir').createSync(recursive: true);
    }
    model = File('${root.path}/models/base.gguf');
    final bytes = Uint8List(32 * 1024)
      ..setAll(0, <int>[0x47, 0x47, 0x55, 0x46]);
    model.writeAsBytesSync(bytes);
    corpus = File('${root.path}/training/corpus.txt')
      ..writeAsStringSync('Q: hello\nA: world\n');
    // 故意不写 BUILD_INFO：纯 token 预检不应要求完整训练器已安装。
    File('${root.path}/sandbox/tools/llama-tokenize').writeAsStringSync('x');
    File('${root.path}/sandbox/tools/llama-finetune').writeAsStringSync('x');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('tokenCountOnly 只调用 tokenizer，不启动训练或生成权重', () async {
    final commands = <String>[];
    final trainer = LocalTrainer(
      store: store,
      sandbox: ProotSandbox(store, DownloadManager(store)),
      modelValidator: (_) async => null,
      commandRunner: (command, timeout, binds) async {
        commands.add(command);
        return <String, dynamic>{
          'ok': true,
          'exit_code': 0,
          'stdout': 'Total number of tokens: 18682\n',
          'stderr': '',
        };
      },
    );

    final result = await trainer.run(
      modelPath: model.path,
      corpusPath: corpus.path,
      contextSize: 256,
      tokenCountOnly: true,
    );
    expect(result['ok'], isTrue, reason: '$result');
    expect(result['token_count_only'], isTrue);
    expect(result['tokens'], 18682);
    expect(result['token_count_cache_hit'], isFalse);
    expect(commands, hasLength(1));
    expect(commands.single, contains('llama-tokenize'));
    expect(commands.single, isNot(contains('llama-finetune')));
    expect(
      store.scanFiles('models', extensions: <String>{'.gguf'}),
      hasLength(1),
    );

    final cached = await trainer.run(
      modelPath: model.path,
      corpusPath: corpus.path,
      contextSize: 256,
      tokenCountOnly: true,
    );
    expect(cached['ok'], isTrue);
    expect(cached['token_count_cache_hit'], isTrue);
    expect(commands, hasLength(1));
  });

  test('tokenizer 计数失败时明确失败且不进入训练', () async {
    var trainingCalls = 0;
    final trainer = LocalTrainer(
      store: store,
      sandbox: ProotSandbox(store, DownloadManager(store)),
      modelValidator: (_) async => null,
      commandRunner: (command, timeout, binds) async {
        if (command.contains('llama-finetune')) trainingCalls++;
        return <String, dynamic>{
          'ok': false,
          'exit_code': 1,
          'stdout': '',
          'stderr': 'tokenizer unavailable',
        };
      },
    );
    final result = await trainer.run(
      modelPath: model.path,
      corpusPath: corpus.path,
      tokenCountOnly: true,
    );
    expect(result['ok'], isFalse);
    expect(result['error'], contains('token 计数失败'));
    expect(trainingCalls, 0);
  });
}
