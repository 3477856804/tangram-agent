import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/local_inference.dart';
import 'package:tangram/harness/store.dart';

/// 真实模型 opt-in 集成测试：
/// `TGA_LIVE=1 TGA_LIVE_MODEL=/path/model.gguf flutter test test/local_inference_live_test.dart`
/// 可选 TGA_LIVE_MODEL_2 用于比较两个线程/量化配置。
void main() {
  test('真实 GGUF 逐块推理并输出性能基线', () async {
    if (Platform.environment['TGA_LIVE'] != '1') {
      markTestSkipped('设置 TGA_LIVE=1 与 TGA_LIVE_MODEL 后运行真实模型');
      return;
    }
    final String modelPath = Platform.environment['TGA_LIVE_MODEL'] ?? '';
    if (!File(modelPath).existsSync()) {
      fail('TGA_LIVE_MODEL 不存在：$modelPath');
    }
    final String? root = Platform.environment['TGA_LIVE_STORE'];
    if (root != null && root.isNotEmpty) {
      final Directory dir = Directory(root);
      dir.createSync(recursive: true);
      HarnessStore.overrideForTest(dir);
      final store = await HarnessStore.instance();
      final String? threads = Platform.environment['TGA_LIVE_THREADS'];
      if (threads != null && threads.isNotEmpty) {
        await store.writeJson('run_config.json', <String, dynamic>{
          'threads': int.parse(threads),
          'gpu_layers': 0,
        });
      }
    }
    final LocalInference inference = LocalInference.instance;
    if (Platform.environment['TGA_LIVE_GENERATE_COLD'] == '1') {
      await inference.dispose();
      final cold = await inference.generate(
        modelPath,
        'Answer with exactly OK.',
      );
      expect(cold.ok, isTrue, reason: cold.error);
      expect(cold.cancelled, isFalse);
      expect(cold.modelPath, modelPath);
      stdout.writeln('TGA_GENERATE_COLD_OK ${cold.metrics['elapsed_ms']}');
    }
    final List<String> deltas = <String>[];
    final Stopwatch loadWatch = Stopwatch()..start();
    final String? loadError = await inference.load(modelPath);
    loadWatch.stop();
    expect(loadError, isNull, reason: loadError);

    final result = await inference.infer(
      'Once upon a time',
      system: Platform.environment['TGA_LIVE_SYSTEM'] ?? 'You are a concise storyteller.',
      maxTokens: 48,
      onDelta: deltas.add,
    );
    expect(result.ok, isTrue, reason: result.error);
    expect(result.text, isNotEmpty);
    expect(deltas.length, greaterThanOrEqualTo(2));
    expect(deltas.join(), contains(result.text.substring(0, 8)));
    expect(result.metrics['token_source'], isNot('character_estimate'));

    final Map<String, dynamic> report = <String, dynamic>{
      'model': modelPath.split(Platform.pathSeparator).last,
      'load_wall_ms': loadWatch.elapsedMilliseconds,
      'result': result.metrics,
      'aggregate': inference.metrics,
      'delta_count': deltas.length,
      'text': result.text,
    };
    const JsonEncoder encoder = JsonEncoder.withIndent('  ');
    // 以明确标记输出，报告脚本可直接提取，不把模型文本误当性能 JSON。
    stdout.writeln('TGA_LIVE_METRICS_BEGIN');
    stdout.writeln(encoder.convert(report));
    stdout.writeln('TGA_LIVE_METRICS_END');
    if (Platform.environment['TGA_LIVE_LONG_USER'] == '1') {
      final longResult = await inference.infer(
        '${'这是需要被裁剪的较早对话内容。' * 1600}最后只回答 OK',
        system: '你是简洁助手，优先遵守最后一条用户指令。',
        maxTokens: 24,
      );
      expect(longResult.ok, isTrue, reason: longResult.error);
      expect(longResult.metrics['user_trimmed'], isTrue);
      stdout.writeln('TGA_LONG_PROMPT_METRICS_BEGIN');
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        'ok': longResult.ok,
        'error': longResult.error,
        'text': longResult.text,
        ...longResult.metrics,
      }));
      stdout.writeln('TGA_LONG_PROMPT_METRICS_END');
    }
    if (Platform.environment['TGA_LIVE_BACKEND_CANCEL'] == '1') {
      HarnessStore.overrideForTest(Directory(root!));
      final store = await HarnessStore.instance();
      final backend = EmbeddedBackend.forTest(store);
      final chat = backend.dispatch('agent_command', <String, dynamic>{
        'action': 'chat',
        'text': 'Write a very long adventure story. ' * 8,
        'session': 'cancel-live',
        'max_tokens': 512,
        'model_kind': 'local',
        'local_model_path': modelPath,
      });
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final cancelWatch = Stopwatch()..start();
      final cancel = await backend.dispatch(
        'generation_cancel',
        const <String, dynamic>{},
      );
      final chatReply = await chat.timeout(const Duration(seconds: 20));
      cancelWatch.stop();
      expect(cancel.payload['ok'], isTrue, reason: '${cancel.payload}');
      expect(chatReply.payload['cancelled'], isTrue,
          reason: '${chatReply.payload}');
      stdout.writeln('TGA_BACKEND_CANCEL_METRICS_BEGIN');
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        'cancel_response_ms': cancelWatch.elapsedMilliseconds,
        'cancelled': chatReply.payload['cancelled'],
        'reply_chars': '${chatReply.payload['reply'] ?? ''}'.length,
        'engine': chatReply.payload['engine'],
      }));
      stdout.writeln('TGA_BACKEND_CANCEL_METRICS_END');
      await backend.dispose();
    }
    if (Platform.environment['TGA_LIVE_CANCEL'] == '1') {
      final Stopwatch cancelWatch = Stopwatch()..start();
      final Future<LocalInferenceResult> pending = inference.infer(
        'Write a very long story about a brave traveler. ' * 8,
        system: 'You are a verbose storyteller.',
        maxTokens: 512,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(inference.isGenerating, isTrue);
      inference.cancelGeneration();
      final cancelled = await pending.timeout(const Duration(seconds: 20));
      cancelWatch.stop();
      expect(cancelled.cancelled, isTrue, reason: cancelled.error);
      expect(inference.isGenerating, isFalse);
      stdout.writeln('TGA_CANCEL_METRICS_BEGIN');
      stdout.writeln(const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
        'cancelled': cancelled.cancelled,
        'cancel_wall_ms': cancelWatch.elapsedMilliseconds,
        'text_chars': cancelled.text.length,
        ...cancelled.metrics,
      }));
      stdout.writeln('TGA_CANCEL_METRICS_END');
      final afterCancel = await inference.infer(
        'Answer with exactly OK.',
        maxTokens: 8,
      );
      expect(afterCancel.ok, isTrue, reason: afterCancel.error);
      expect(afterCancel.cancelled, isFalse);
    }
    await inference.dispose();
  }, timeout: const Timeout(Duration(minutes: 10)));
}
