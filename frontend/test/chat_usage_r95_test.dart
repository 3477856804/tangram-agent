import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/store.dart';

void main() {
  late Directory root;
  late HarnessStore store;
  late List<Map<String, dynamic>> requests;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tga-chat-r95-');
    HarnessStore.overrideForTest(root);
    store = HarnessStore.instanceSyncForTest();
    requests = <Map<String, dynamic>>[];
    EmbeddedBackend.httpClientFactory = () => MockClient((
      http.Request request,
    ) async {
      final Map<String, dynamic> body =
          jsonDecode(request.body) as Map<String, dynamic>;
      requests.add(body);
      const String sse =
          'data: {"choices":[{"delta":{"content":"好，先给结论。"}}]}\n\n'
          'data: {"choices":[],"usage":{"prompt_tokens":321,"completion_tokens":12,'
          '"prompt_tokens_details":{"cached_tokens":88}}}\n\n'
          'data: [DONE]\n\n';
      return http.Response(
        sse,
        200,
        headers: <String, String>{
          'content-type': 'text/event-stream; charset=utf-8',
        },
      );
    });
  });

  tearDown(() async {
    EmbeddedBackend.httpClientFactory = http.Client.new;
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('真实 chat RPC 注入偏好、压缩历史并记录 SSE usage', () async {
    final EmbeddedBackend backend = EmbeddedBackend.forTest(
      store,
      modelReleaser: () async {},
    );
    final Map<String, dynamic> first =
        (await backend.dispatch('chat', <String, dynamic>{
          'text': '记住：以后回答先给结论，尽量短',
          'session': 'r95-session',
          'api_base': 'http://model.test/v1',
          'api_key': 'test-key-not-persisted',
          'model': 'test-model',
          'freehand': false,
        })).payload;
    expect(first['ok'], isTrue, reason: '$first');
    expect(first['preference_save']['ok'], isTrue);
    expect(first['token_usage']['token_source'], 'not_model', reason: '$first');
    expect(first['token_usage']['model_calls'], 0);
    expect(first['token_usage']['input_tokens'], 0);
    expect(first['token_usage']['output_tokens'], 0);

    final List<Map<String, String>> history = <Map<String, String>>[];
    for (int i = 0; i < 14; i++) {
      history.add(<String, String>{
        'role': i.isEven ? 'user' : 'assistant',
        'content': '旧对话 $i ' * 40,
      });
    }
    final Map<String, dynamic> second =
        (await backend.dispatch('chat', <String, dynamic>{
          'text': '继续，按我的偏好回答',
          'session': 'r95-session',
          'history': history,
          'api_base': 'http://model.test/v1',
          'api_key': 'test-key-not-persisted',
          'model': 'test-model',
          'freehand': false,
        })).payload;
    expect(second['ok'], isTrue, reason: '$second');
    final Map<String, dynamic> request = requests.last;
    final List<dynamic> messages = request['messages'] as List<dynamic>;
    expect(messages.length, lessThanOrEqualTo(10));
    final String system = messages.first['content'].toString();
    expect(system, contains('先给结论'));
    expect(system, contains('关于这个用户'));
    expect(second['token_usage']['context']['dropped_messages'], 6);
    expect(second['token_usage']['token_source'], 'engine_usage');
    expect(second['token_usage']['input_tokens'], 321);
    expect(second['token_usage']['output_tokens'], 12);
    expect(second['token_usage']['cached_tokens'], 88);

    final Map<String, dynamic> usage = (await backend.dispatch(
      'token_usage',
      <String, dynamic>{'action': 'summary'},
    )).payload;
    expect(usage['ok'], isTrue);
    expect(usage['turns'], 2);
    expect(usage['model_turns'], 1);
    expect(usage['local_only_turns'], 1);
    expect(usage['engine_usage_turns'], 1);
    expect(usage['input_tokens'], 321);
    expect(usage['output_tokens'], 12);
    expect(usage['average_input_tokens'], 160.5);
    expect(usage['average_model_input_tokens'], 321);
    expect(usage['average_model_output_tokens'], 12);
    expect(usage['cached_tokens'], 88);
    final String ledger = await File(
      '${root.path}/usage_ledger.jsonl',
    ).readAsString();
    expect(ledger, isNot(contains('test-key-not-persisted')));
    expect(ledger, isNot(contains('旧对话')));
  });
}
