import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/local_inference.dart';
import 'package:tangram/harness/store.dart';

/// 验证 train_sft → model_route.activate → last_run 回写。
/// 复用已安装训练器：TGA_LIVE=1 TGA_LIVE_STORE=/path/to/harness
/// TGA_LIVE_TRAIN_MODEL=/workspace/models/base.gguf
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('训练 action 成功后登记、选中并回写同一份报告', () async {
    if (Platform.environment['TGA_LIVE'] != '1') {
      markTestSkipped('需要真实 proot 与 GGUF；默认跳过');
      return;
    }
    final String root = Platform.environment['TGA_LIVE_STORE'] ?? '';
    final String model = Platform.environment['TGA_LIVE_TRAIN_MODEL'] ?? '';
    expect(root, isNotEmpty);
    expect(File(model).existsSync(), isTrue);
    HarnessStore.overrideForTest(Directory(root));
    final store = await HarnessStore.instance();
    final backend = EmbeddedBackend.forTest(store);
    addTearDown(backend.dispose);
    final inference = LocalInference.instance;
    addTearDown(inference.dispose);
    final loadError = await inference.load(model);
    expect(loadError, isNull, reason: loadError);
    expect(inference.loadedPath, model);

    final samples = List<Map<String, dynamic>>.generate(24, (i) {
      return <String, dynamic>{
        'prompt': 'Question $i about a brave little animal?',
        'completion':
            'Answer $i: the animal followed the bright path home safely.',
      };
    });
    final reply = await backend.dispatch('distill', <String, dynamic>{
      'action': 'train_sft',
      'model_path': model,
      'samples': samples,
      'epochs': 1,
      'context_size': 256,
      'batch_size': 16,
      'activate': true,
      'timeout_seconds': 600,
      'install_timeout_seconds': 1800,
    });
    final payload = reply.payload;
    expect(payload['ok'], isTrue, reason: '$payload');
    expect(payload['activated'], isTrue, reason: '$payload');
    expect(inference.loadedPath, isNull,
        reason: '激活新权重后必须释放旧 GGUF，不能继续复用旧引擎');
    final reloadError = await inference.load(payload['model_path'] as String);
    expect(reloadError, isNull, reason: reloadError);
    final switched = await inference.infer(
      'Answer with exactly OK.',
      maxTokens: 8,
    );
    expect(switched.ok, isTrue, reason: switched.error);
    expect(switched.modelPath, payload['model_path']);
    expect(inference.loadedPath, payload['model_path']);
    final report = await store.readJson('training/last_run.json');
    expect(report['activated'], isTrue);
    expect(report['model_path'], payload['model_path']);
    expect(report['selected_id'], payload['selected_id']);
    final registry = await store.readJson('model_registry.json');
    expect(registry['selected_id'], payload['selected_id']);
    expect(registry['selected_path'], payload['model_path']);
    stdout.writeln(
      'TGA_ACTIVATION_OK ${payload['model_path']} ${payload['selected_id']} '
      'switch_infer_ms=${switched.metrics['elapsed_ms']} '
      'switch_tokens=${switched.metrics['completion_tokens']} '
      'switch_tps=${switched.metrics['generation_tokens_per_second']}',
    );
  }, timeout: const Timeout(Duration(minutes: 30)));
}
