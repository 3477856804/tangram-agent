import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/downloader.dart';
import 'package:tangram/harness/local_trainer.dart';
import 'package:tangram/harness/proot_sandbox.dart';
import 'package:tangram/harness/store.dart';

/// 真实 proot 沙箱训练 opt-in：
/// TGA_LIVE=1 TGA_LIVE_STORE=/path/to/harness \
/// TGA_LIVE_TRAIN_MODEL=/path/in/store/models/base.gguf \
/// TGA_LIVE_TRAIN_CORPUS=/path/in/store/training/corpus.txt \
/// flutter test test/sandbox_training_live_test.dart
void main() {
  test('项目训练器在真实沙箱完成 token 校验、SFT 和 GGUF 落盘', () async {
    if (Platform.environment['TGA_LIVE'] != '1') {
      markTestSkipped('设置 TGA_LIVE=1 与训练路径后运行');
      return;
    }
    final String root = Platform.environment['TGA_LIVE_STORE'] ?? '';
    final String model = Platform.environment['TGA_LIVE_TRAIN_MODEL'] ?? '';
    final String corpus = Platform.environment['TGA_LIVE_TRAIN_CORPUS'] ?? '';
    if (root.isEmpty || model.isEmpty || corpus.isEmpty) {
      fail('需要 TGA_LIVE_STORE / TGA_LIVE_TRAIN_MODEL / TGA_LIVE_TRAIN_CORPUS');
    }
    HarnessStore.overrideForTest(Directory(root));
    final store = await HarnessStore.instance();
    final sandbox = ProotSandbox(store, DownloadManager(store));
    expect(sandbox.installed, isTrue, reason: '请先准备可用 proot rootfs');
    final trainer = LocalTrainer(store: store, sandbox: sandbox);
    final result = await trainer.run(
      modelPath: model,
      corpusPath: corpus,
      epochs: int.tryParse(Platform.environment['TGA_LIVE_TRAIN_EPOCHS'] ?? '') ?? 1,
      contextSize: int.tryParse(Platform.environment['TGA_LIVE_TRAIN_CONTEXT'] ?? '') ?? 256,
      batchSize: int.tryParse(Platform.environment['TGA_LIVE_TRAIN_BATCH'] ?? '') ?? 16,
      learningRate: double.tryParse(Platform.environment['TGA_LIVE_TRAIN_LR'] ?? '') ?? 0.0001,
      timeoutSeconds: 900,
      installTimeoutSeconds: 1800,
      activate: Platform.environment['TGA_LIVE_TRAIN_ACTIVATE'] != '0',
    );
    stdout.writeln('TGA_TRAIN_METRICS_BEGIN');
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(result));
    stdout.writeln('TGA_TRAIN_METRICS_END');
    expect(result['ok'], isTrue, reason: '${result['error']}\n${result['stderr']}');
    expect(result['model_path'], isNotEmpty);
    expect(File('${result['model_path']}').lengthSync(), greaterThan(32 * 1024));
    expect(result['final_loss'], isNotNull);
  }, timeout: const Timeout(Duration(minutes: 45)));
}
