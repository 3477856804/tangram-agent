import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/local_inference.dart';
import 'package:tangram/harness/store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final weights = Platform.environment['TGA_TEST_GGUF'];
  test('用本机 GGUF 生成文本并释放原生引擎', () async {
    final dir = await Directory.systemTemp.createTemp('tga-native-test-');
    final engine = LocalInference.instance;
    try {
      HarnessStore.overrideForTest(dir);
      final store = await HarnessStore.instance();
      await store.writeJson('run_config.json', {
        'threads': 1, 'gpu_layers': 0, 'context_size': 512,
      });
      expect(await engine.load(weights!), isNull);
      expect(engine.planner.threads, 1);
      final result = await engine.infer('Once upon a time', system: '', maxTokens: 24);
      expect(result.ok, isTrue, reason: result.error);
      expect(result.text.trim(), isNotEmpty);
    } finally {
      await engine.dispose();
      await dir.delete(recursive: true);
    }
    expect(engine.isLoaded, isFalse);
  }, skip: weights == null ? '设置 TGA_TEST_GGUF 指向本地模型以验证原生推理' : false);
}
