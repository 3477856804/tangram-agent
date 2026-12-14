import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/store.dart';

void main() {
  late Directory root;
  late HarnessStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tga-completion-chat-r95-');
    HarnessStore.overrideForTest(root);
    store = HarnessStore.instanceSyncForTest();
    EmbeddedBackend.httpClientFactory = http.Client.new;
  });

  tearDown(() async {
    EmbeddedBackend.httpClientFactory = http.Client.new;
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('无成功工具回执时，真实 chat RPC 纠正虚假完成并避免写入历史', () async {
    EmbeddedBackend.httpClientFactory = _FakeClient.new;
    final EmbeddedBackend backend = EmbeddedBackend.forTest(
      store,
      modelReleaser: () async {},
    );
    final Map<String, dynamic> response =
        (await backend.dispatch('chat', <String, dynamic>{
          'text': '你已经把我手机里的照片整理好了吗？',
          'session_id': 'honest-rpc',
          'api_base': 'http://model.test/v1',
          'api_key': '',
          'free': true,
          'model': 'fake-but-real-rpc',
          'freehand': false,
        })).payload;
    expect(response['ok'], isTrue);
    expect(response['completion_claim_corrected'], isTrue);
    expect(response['reply'], contains('没有'));
    expect(response['reply'], contains('执行回执'));
    final List<Map<String, dynamic>> turns = await store.readRecords('turns');
    final String assistantText = turns
        .where((Map<String, dynamic> t) => t['role'] == 'assistant')
        .map((Map<String, dynamic> t) => t['text'])
        .join('\n');
    expect(assistantText, isNot(contains('已经帮你整理好')));
    expect(assistantText, contains('执行回执'));
  });
}

class _FakeClient extends http.BaseClient {
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    const String reply = '是的，我已经帮你整理好了照片。';
    final Map<String, dynamic> usage = <String, dynamic>{
      'prompt_tokens': 100,
      'completion_tokens': 12,
    };
    final String body =
        'data: ${jsonEncode(<String, dynamic>{
          'choices': <dynamic>[
            <String, dynamic>{
              'delta': <String, dynamic>{'content': reply},
              'finish_reason': 'stop',
            },
          ],
        })}\n\n'
        'data: ${jsonEncode(<String, dynamic>{'choices': <dynamic>[], 'usage': usage})}\n\n'
        'data: [DONE]\n\n';
    return http.StreamedResponse(
      Stream<List<int>>.fromIterable(<List<int>>[utf8.encode(body)]),
      200,
      request: request,
      headers: <String, String>{
        'content-type': 'text/event-stream; charset=utf-8',
      },
    );
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
