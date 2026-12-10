import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/local_trainer.dart';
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
}
