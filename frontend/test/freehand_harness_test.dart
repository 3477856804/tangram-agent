import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/store.dart';

class _FakeClient extends http.BaseClient {
  _FakeClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest) handler;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      handler(request);
}

http.StreamedResponse _sse(String body, {int status = 200}) =>
    http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(body)),
      status,
      headers: <String, String>{'content-type': 'text/event-stream'},
    );

/// 极简 Harness 的真实回归：SSE 异常行不再中断回复、shell 单工具回环、
/// 模型主动维护上下文摘要（不再由宿主按固定阈值裁剪）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late HarnessStore store;
  late EmbeddedBackend backend;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tangram_freehand_test_');
    for (final String sub in <String>[
      'models',
      'plugins',
      'work',
      'downloads',
      'sandbox',
    ]) {
      await Directory('${tmp.path}/$sub').create(recursive: true);
    }
    HarnessStore.overrideForTest(tmp);
    store = await HarnessStore.instance();
    backend = EmbeddedBackend.forTest(store);
  });

  tearDown(() async {
    EmbeddedBackend.httpClientFactory = http.Client.new;
    await backend.dispose();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<Map<String, dynamic>> chat(Map<String, dynamic> payload) async {
    final reply = await backend.dispatch('chat', <String, dynamic>{
      'api_base': 'http://fake.local/v1',
      'api_key': 'test-key',
      'model': 'fake-model',
      ...payload,
    });
    return reply.payload;
  }

  test('SSE 里的非 JSON 行/错误事件不再把整段回复变成报错', () async {
    EmbeddedBackend.httpClientFactory = () => _FakeClient((_) async {
      return _sse(
        'data: {"choices":[{"delta":{"content":"你好"}}]}\n\n'
        'data: this-is-not-json\n\n'
        'data: {"choices":[{"delta":{"content":"，世界"}}]}\n\n'
        'data: {"error":{"message":"upstream hiccup"}}\n\n'
        'data: {"choices":[{"delta":{"content":"！"}}]}',
      );
    });

    final Map<String, dynamic> r = await chat(<String, dynamic>{
      'text': '打个招呼',
    });
    expect(r['ok'], true);
    expect(r['reply'].toString(), contains('你好，世界！'));
    expect(r['reply'].toString(), isNot(contains('FormatException')));
    expect(r['engine'].toString(), startsWith('openai-compatible'));
  });

  test('Freehand：单工具回环 + 模型主动摘要 + 下一轮加载摘要', () async {
    int calls = 0;
    final List<Map<String, dynamic>> bodies = <Map<String, dynamic>>[];
    EmbeddedBackend.httpClientFactory = () => _FakeClient((
      http.BaseRequest req,
    ) async {
      calls++;
      final String raw = (req as http.Request).body;
      bodies.add(jsonDecode(raw) as Map<String, dynamic>);
      if (calls == 1) {
        return _sse(
          'data: {"choices":[{"delta":{"content":"先执行。\\n```tga-shell\\necho freehand-ok\\n```"}}]}\n\n',
        );
      }
      if (calls == 2) {
        return _sse(
          'data: {"choices":[{"delta":{"content":"完成：freehand-ok\\n```tga-context\\nGoals: test freehand\\n```"}}]}\n\n',
        );
      }
      return _sse('data: {"choices":[{"delta":{"content":"继续完成"}}]}\n\n');
    });

    final Map<String, dynamic> first = await chat(<String, dynamic>{
      'text': '跑一下 freehand 验证',
      'session_id': 's1',
    });
    expect(first['ok'], true);
    expect(first['reply'].toString(), contains('完成：freehand-ok'));
    expect(first['reply'].toString(), isNot(contains('tga-context')));

    // 第一次请求：约 200 词运行时提示，只说明 shell，不再列 20+ 预设工具。
    final String system1 = (bodies[0]['messages'] as List).first['content']
        .toString();
    expect(system1, contains('exactly one tool'));
    expect(system1, contains('tga-shell'));
    expect(system1, isNot(contains('page_publish')));
    expect(system1, isNot(contains('memory_search')));
    expect(system1.split(RegExp(r'\s+')).length, lessThan(400));

    // 第二次请求：真实执行结果被回灌，而不是模型编造。
    final String secondReq = jsonEncode(bodies[1]);
    expect(secondReq, contains('freehand-ok'));
    expect(secondReq, contains('沙箱执行结果'));

    // 模型摘要已落盘，且下一轮 system 自动带上它。
    final File ctx = File('${tmp.path}/sandbox/.tga/context/s1.md');
    expect(await ctx.exists(), isTrue);
    expect(await ctx.readAsString(), contains('Goals: test freehand'));

    final Map<String, dynamic> second = await chat(<String, dynamic>{
      'text': '继续',
      'session_id': 's1',
      // 超过旧实现的 12000 字符固定预算；新实现不得再自动裁剪。
      'messages': <Map<String, dynamic>>[
        <String, dynamic>{'role': 'user', 'content': 'a' * 8000},
        <String, dynamic>{'role': 'assistant', 'content': 'b' * 8000},
      ],
    });
    expect(second['ok'], true);
    final String system3 = (bodies[2]['messages'] as List).first['content']
        .toString();
    expect(system3, contains('Goals: test freehand'));

    // 全部历史原样带上，宿主不再按 12000 字符固定阈值裁剪。
    expect((bodies[2]['messages'] as List).length, greaterThanOrEqualTo(4));
  });
}
