import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/local_inference.dart';
import 'package:tangram/harness/store.dart';

/// 真实聊天链路 opt-in：
/// TGA_LIVE=1 TGA_LIVE_MODEL=/path/model.gguf flutter test test/local_chat_stream_live_test.dart
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('聊天 action 透传本地引擎增量，不重复整段打字机', () async {
    if (Platform.environment['TGA_LIVE'] != '1') {
      markTestSkipped('设置 TGA_LIVE=1 与 TGA_LIVE_MODEL 后运行');
      return;
    }
    final String modelPath = Platform.environment['TGA_LIVE_MODEL'] ?? '';
    expect(File(modelPath).existsSync(), isTrue);
    final Directory tmp = await Directory.systemTemp.createTemp(
      'tga_live_chat_',
    );
    addTearDown(() async {
      await LocalInference.instance.dispose();
      await tmp.delete(recursive: true);
    });
    HarnessStore.overrideForTest(tmp);
    final store = await HarnessStore.instance();
    final backend = EmbeddedBackend.forTest(store);
    addTearDown(backend.dispose);

    final reply = await backend.dispatch('chat', <String, dynamic>{
      'text': 'Once upon a time',
      'session_id': 'live-stream',
      'model_kind': 'local',
      'local_model_path': modelPath,
      'max_tokens': 24,
    });
    expect(reply.payload['ok'], isTrue, reason: '${reply.payload}');
    final tokens = reply.events
        .where((e) => e['topic'] == 'stream_token')
        .map((e) => '${e['token']}')
        .toList();
    expect(tokens.length, greaterThanOrEqualTo(2));
    expect(tokens.join(), reply.payload['text']);
    expect(reply.payload['local_metrics']['token_source'], 'engine_usage');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
