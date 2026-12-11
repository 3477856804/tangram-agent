import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/deep_infer.dart';
import 'package:tangram/harness/downloader.dart';
import 'package:tangram/harness/local_inference.dart';
import 'package:tangram/harness/local_trainer.dart';
import 'package:tangram/harness/proot_sandbox.dart';
import 'package:tangram/harness/store.dart';

void main() {
  test('训练命令使用真实文件参数、受限线程和无验证集', () {
    final command = LocalTrainer.buildCommand(
      model: '/mnt/tga-data/downloads/a.gguf',
      corpus: "/mnt/tga-data/training/a'b.txt",
      output: '/mnt/tga-data/models/sft.gguf',
      threads: 1,
      contextSize: 256,
      batchSize: 16,
      epochs: 1,
      learningRate: 0.0001,
    );
    expect(command, contains("'/mnt/tga-data/downloads/a.gguf'"));
    expect(command, contains("'/mnt/tga-data/training/a'\\''b.txt'"));
    expect(command, contains("--epochs 1"));
    expect(command, contains("--val-split 0"));
    expect(command, contains("--threads 1"));
    expect(command, contains("--output-file '/mnt/tga-data/models/sft.gguf'"));
    expect(command, contains("--learning-rate 0.0001"));
    expect(command, isNot(contains('--no-warmup')));
    expect(command, isNot(contains('torch')));
  });

  test('自定义学习率不被默认值覆盖，非法值明确拒绝', () async {
    final command = LocalTrainer.buildCommand(
      model: '/m.gguf',
      corpus: '/c.txt',
      output: '/o.gguf',
      threads: 1,
      contextSize: 128,
      batchSize: 16,
      epochs: 1,
      learningRate: 0.00003,
    );
    expect(command, contains('--learning-rate 0.00003'));
    final install = LocalTrainer.buildInstallCommand();
    expect(install, contains('--cache-dir /workspace/cache/apk'));
    expect(install, contains('CCACHE_DIR=/workspace/cache/ccache'));
    expect(install, contains('if command -v ccache'));
    expect(install, contains(r'$TGA_CCACHE_ARGS'));
    expect(install, contains('CMAKE_C_COMPILER_LAUNCHER=ccache'));
    expect(install, contains('CMAKE_CXX_COMPILER_LAUNCHER=ccache'));

    final tmp = await Directory.systemTemp.createTemp('tga_lr_test_');
    addTearDown(() => tmp.delete(recursive: true));
    final model = File('${tmp.path}/m.gguf');
    await model.writeAsBytes(<int>[0x47, 0x47, 0x55, 0x46, ...List<int>.filled(1024, 0)]);
    final corpus = File('${tmp.path}/c.txt')..writeAsStringSync('真实语料');
    HarnessStore.overrideForTest(tmp);
    final store = await HarnessStore.instance();
    final trainer = LocalTrainer(
      store: store,
      sandbox: ProotSandbox(store, DownloadManager(store)),
    );
    for (final double rate in <double>[0, -0.1, 0.11, double.nan]) {
      final result = await trainer.run(
        modelPath: model.path,
        corpusPath: corpus.path,
        learningRate: rate,
      );
      expect(result['ok'], isFalse);
      expect(result['error'], contains('学习率'));
    }
  });

  test('安装器优先使用实测快源并显式构建训练示例', () {
    final command = LocalTrainer.buildInstallCommand();
    final codeload = command.indexOf('https://codeload.github.com/');
    final github = command.indexOf(
      'https://github.com/ggml-org/llama.cpp/archive/',
    );
    final proxy = command.indexOf('https://ghproxy.net/');
    expect(codeload, greaterThanOrEqualTo(0));
    expect(codeload, lessThan(github));
    expect(github, lessThan(proxy));
    expect(command, contains('-DLLAMA_BUILD_EXAMPLES=ON'));
    expect(command, contains('--target llama-finetune llama-completion'));
  });

  test('训练前 token 门槛按 256 对齐上下文计算', () {
    expect(LocalTrainer.minimumTokenCount(128), 385);
    expect(LocalTrainer.minimumTokenCount(256), 385);
    expect(LocalTrainer.minimumTokenCount(512), 769);
    expect(LocalTrainer.parseTokenCount('Total number of tokens: 529'), 529);
    expect(LocalTrainer.parseTokenCount('no count'), isNull);
    final command = LocalTrainer.tokenizerCommand(
      model: '/mnt/tga-data/models/a.gguf',
      corpus: '/mnt/tga-data/training/a.txt',
    );
    expect(command, contains('llama-tokenize'));
    expect(command, contains('--show-count'));
    expect(command, contains("'/mnt/tga-data/models/a.gguf'"));
  });

  test('真实日志解析只提取实际 loss，不虚构峰值内存', () {
    final parsed = LocalTrainer.parseLog(
      'train: data=0000016/0000032 loss=2.3456±0.2 acc=50%\n'
      'train: data=0000032/0000032 loss=1.875e0±0.1 acc=60%\n'
      'maximum resident set size (kbytes): 262144\n',
    );
    expect(parsed['losses'], <double>[2.3456, 1.875]);
    expect(parsed['final_loss'], 1.875);
    expect(parsed['peak_rss_kib'], 262144);
    expect(LocalTrainer.parseLog('no metrics')['final_loss'], isNull);
  });

  test('语料生成拒绝空样本，保留真实问答文本', () async {
    final tmp = await Directory.systemTemp.createTemp('tga_corpus_test_');
    addTearDown(() => tmp.delete(recursive: true));
    HarnessStore.overrideForTest(tmp);
    final store = await HarnessStore.instance();
    await store.sub('training').create(recursive: true);
    final file = await writeTrainingCorpus(store, <Map<String, dynamic>>[
      <String, dynamic>{'prompt': '你好', 'completion': '你好，有什么可以帮你？'},
      <String, dynamic>{'prompt': '', 'completion': '不能编造问题'},
    ]);
    final text = await file.readAsString();
    expect(text, contains('### Instruction:\n你好'));
    expect(text, contains('### Response:\n你好，有什么可以帮你？'));
    expect(text, isNot(contains('不能编造问题')));
    await expectLater(
      writeTrainingCorpus(store, <Map<String, dynamic>>[]),
      throwsFormatException,
    );
  });

  test('上下文裁剪保留系统开头和最新对话尾部', () async {
    final String system = fitTextToTokenBudget('核心指令。${'旧规则' * 1000}', 48);
    final String history = fitTextToTokenBudget('${'旧消息' * 500}最新问题：请回答', 48, keepTail: true);
    expect(system, startsWith('核心指令'));
    expect(system, contains('已裁剪'));
    expect(history, endsWith('最新问题：请回答'));
    expect(DeepInferPlanner.estimateTokens(system), lessThanOrEqualTo(60));
    expect(DeepInferPlanner.estimateTokens(history), lessThanOrEqualTo(60));
    expect(fitTextToTokenBudget('short', 48), 'short');
    final exact = await fitTextToExactTokenBudget(
      '${'中文内容' * 200}最新',
      60,
      (value) async => value.runes.length * 3,
      keepTail: true,
    );
    expect(exact, endsWith('最新'));
    expect(exact.runes.length * 3, lessThanOrEqualTo(60));
  });

  test('预算裁剪结果直接成为实际引擎消息，超长用户输入不再原文发送', () async {
    const system = '你是严谨助手。';
    final originalUser = '${'无关旧上下文' * 300}最后只回答：OK';
    final prepared = await prepareLocalPrompt(
      system: system,
      user: originalUser,
      contextSize: 512,
      maxTokens: 48,
      countTokens: (value) async => value.runes.length * 3,
    );
    expect(prepared.userTrimmed, isTrue);
    expect(prepared.user, endsWith('最后只回答：OK'));
    expect('无关旧上下文'.allMatches(prepared.user).length, lessThan(30));

    final messages = buildLocalChatMessages(
      system: prepared.system,
      user: prepared.user,
    );
    expect(messages, hasLength(2));
    expect(messages[0].content, prepared.system);
    expect(messages[1].content, prepared.user);
    expect(messages[1].content, isNot(originalUser));
  });

  test('128 上下文也会收缩预留并限制系统与用户总 token', () async {
    final prepared = await prepareLocalPrompt(
      system: '${'系统规则' * 100}\n\n【此前对话（按时间顺序）】\n${'旧历史' * 200}',
      user: '${'长用户输入' * 200}最新问题',
      contextSize: 128,
      maxTokens: 64,
      countTokens: (value) async => value.runes.length,
    );
    final used = '${prepared.system}\n${prepared.user}'.runes.length;
    expect(prepared.responseReserve, 32);
    expect(prepared.promptTokenBudget, 64);
    expect(used, lessThanOrEqualTo(prepared.promptTokenBudget));
  });

  test('激活回写只更新同一路径的成功训练报告', () async {
    final tmp = await Directory.systemTemp.createTemp('tga_activation_test_');
    addTearDown(() => tmp.delete(recursive: true));
    HarnessStore.overrideForTest(tmp);
    final store = await HarnessStore.instance();
    final sandbox = ProotSandbox(store, DownloadManager(store));
    final trainer = LocalTrainer(store: store, sandbox: sandbox);
    await store.writeJson('training/last_run.json', <String, dynamic>{
      'ok': true,
      'model_path': '/data/models/sft-new.gguf',
      'activated': false,
    });

    expect(
      await trainer.markActivated(modelPath: '/data/models/sft-old.gguf', selectedId: 'old'),
      isFalse,
    );
    expect((await store.readJson('training/last_run.json'))['activated'], isFalse);
    expect(
      await trainer.markActivated(modelPath: '/data/models/sft-new.gguf', selectedId: 'local-sft-new'),
      isTrue,
    );
    final updated = await store.readJson('training/last_run.json');
    expect(updated['activated'], isTrue);
    expect(updated['selected_id'], 'local-sft-new');
    expect(updated['activated_at'], isNotEmpty);
    expect(updated['model_path'], '/data/models/sft-new.gguf');
  });
}
