import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tangram/harness/chat_task_route.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/store.dart';

void main() {
  test('按任务选择上下文，实时事实单独识别', () {
    expect(ChatTaskRoute.classify('今天有点累，事情一件接一件。'), ChatContextRoute.ordinary);
    expect(ChatTaskRoute.classify('帮我把这段话改得自然一点'), ChatContextRoute.ordinary);
    expect(
      ChatTaskRoute.classify('检索知识库里的部署文档并给出来源'),
      ChatContextRoute.technical,
      reason: '技术词优先，仍需保留工具上下文',
    );
    expect(
      ChatTaskRoute.classify('从笔记里检索一下这个观点的来源'),
      ChatContextRoute.knowledge,
    );
    expect(ChatTaskRoute.classify('运行测试并修复报错'), ChatContextRoute.technical);
    expect(
      ChatTaskRoute.classify('我们上次决定训练先用小模型验证链路，对吧？'),
      ChatContextRoute.ordinary,
    );
    expect(ChatTaskRoute.needsKnowledgeBase('SQLite 数据多了怎么办'), isFalse);
    expect(ChatTaskRoute.needsKnowledgeBase('检索文档并给出来源'), isTrue);
    expect(ChatTaskRoute.needsWorkspaceTools('SQLite 数据多了怎么办'), isFalse);
    expect(ChatTaskRoute.needsWorkspaceTools('运行测试'), isTrue);
    expect(
      ChatTaskRoute.classify('帮我决定先做缓存还是先做测试。'),
      ChatContextRoute.ordinary,
    );
    expect(ChatTaskRoute.responseFocus('今天有点累。'), contains('回应感受'));
    expect(ChatTaskRoute.needsFreshFacts('明天要带伞吗？'), isTrue);
    expect(ChatTaskRoute.needsFreshFacts('现在股价多少？'), isTrue);
    expect(ChatTaskRoute.needsFreshFacts('把这段话改正式一点'), isFalse);
  });

  group('chat RPC 按需注入与事实纠错', () {
    late Directory root;
    late HarnessStore store;
    late List<Map<String, dynamic>> requests;
    late List<String> replies;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('tga-chat-route-r96-');
      HarnessStore.overrideForTest(root);
      store = HarnessStore.instanceSyncForTest();
      requests = <Map<String, dynamic>>[];
      replies = <String>[];
      EmbeddedBackend.httpClientFactory = () => MockClient((
        http.Request request,
      ) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        final String reply = replies.removeAt(0);
        final String sse =
            'data: ${jsonEncode(<String, dynamic>{
              'choices': <dynamic>[
                <String, dynamic>{
                  'delta': <String, dynamic>{'content': reply},
                  'finish_reason': 'stop',
                },
              ],
            })}\n\n'
            'data: ${jsonEncode(<String, dynamic>{
              'choices': <dynamic>[],
              'usage': <String, dynamic>{'prompt_tokens': 100, 'completion_tokens': 10},
            })}\n\n'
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

    Future<Map<String, dynamic>> chat(String text) async {
      final EmbeddedBackend backend = EmbeddedBackend.forTest(
        store,
        modelReleaser: () async {},
      );
      return (await backend.dispatch('chat', <String, dynamic>{
        'text': text,
        'session_id': 'route-${requests.length}',
        'api_base': 'http://model.test/v1',
        'api_key': '',
        'free': true,
        'model': 'route-fixture',
        'freehand': false,
        'max_tokens': 120,
      })).payload;
    }

    String lastSystem() {
      final List<dynamic> messages = requests.last['messages'] as List<dynamic>;
      return messages.first['content'].toString();
    }

    test('普通轮次不注入工具长块，技术轮次保留', () async {
      replies.add('那就先歇一会儿，别硬撑。');
      final Map<String, dynamic> ordinary = await chat('今天有点累。');
      expect(ordinary['context_route'], 'ordinary');
      expect(lastSystem(), contains('用自然简体中文直接回答'));
      expect(lastSystem(), isNot(contains('【你的 Linux 环境】')));
      expect(lastSystem(), isNot(contains('## 工具与能力')));

      replies.add('我先看测试失败原因，再改。');
      final Map<String, dynamic> technical = await chat('运行测试并检查报错。');
      expect(technical['context_route'], 'technical');
      expect(lastSystem(), contains('你是 TGA（Tangram Agent）'));
      expect(lastSystem(), contains('【你的 Linux 环境】'));
    });

    test('本地小模型启用温和重复惩罚，云端请求不增加字段', () async {
      replies.add('先给结论：可以。');
      await chat('SQLite 怎么建索引？');
      expect(requests.single.containsKey('frequency_penalty'), isFalse);

      replies.add('先给结论：可以。');
      final EmbeddedBackend localBackend = EmbeddedBackend.forTest(
        store,
        modelReleaser: () async {},
      );
      await localBackend.dispatch('chat', <String, dynamic>{
        'text': 'SQLite 怎么建索引？',
        'session_id': 'local-penalty',
        'api_base': 'http://127.0.0.1:18089/v1',
        'api_key': '',
        'free': true,
        'model': 'qwen',
        'freehand': false,
        'max_tokens': 40,
      });
      expect(requests.last['frequency_penalty'], 0.15);
    });

    test('本地服务不支持 frequency_penalty 时无惩罚重试一次', () async {
      int calls = 0;
      EmbeddedBackend.httpClientFactory = () => MockClient((
        http.Request request,
      ) async {
        calls++;
        final Map<String, dynamic> body =
            jsonDecode(request.body) as Map<String, dynamic>;
        if (body.containsKey('frequency_penalty')) {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'error': <String, dynamic>{'message': 'unknown frequency_penalty'},
            }),
            400,
          );
        }
        const String content = '可以，先建普通索引。';
        const String sse = 'data: {"choices":[{"delta":{"content":"$content"},'
            '"finish_reason":"stop"}]}\n\n'
            'data: {"choices":[],"usage":{"prompt_tokens":20,"completion_tokens":5}}\n\n'
            'data: [DONE]\n\n';
        return http.Response(
          sse,
          200,
          headers: <String, String>{
            'content-type': 'text/event-stream; charset=utf-8',
          },
        );
      });
      final EmbeddedBackend backend = EmbeddedBackend.forTest(
        store,
        modelReleaser: () async {},
      );
      final Map<String, dynamic> response =
          (await backend.dispatch('chat', <String, dynamic>{
            'text': 'SQLite 怎么建索引？',
            'session_id': 'penalty-fallback',
            'api_base': 'http://127.0.0.1:18089/v1',
            'api_key': '',
            'free': true,
            'model': 'qwen',
            'freehand': false,
            'max_tokens': 40,
          })).payload;
      expect(response['reply'], contains('索引'));
      expect(calls, 2);
    });

    test('技术请求执行真实 shell，并把退出码与输出回灌模型', () async {
      final String nonce = 'r96-shell-${DateTime.now().microsecondsSinceEpoch}';
      replies.add('```tga-shell\nprintf "$nonce"\n```');
      replies.add('命令已执行，输出是 $nonce。');
      final Map<String, dynamic> result = await chat('运行 shell 检查并执行 printf。');
      expect(result['reply'], contains(nonce));
      expect(result['completion_claim_corrected'], isFalse);
      expect(requests, hasLength(2));
      final List<dynamic> followMessages =
          requests.last['messages'] as List<dynamic>;
      expect(
        followMessages.any(
          (dynamic m) =>
              m['role'] == 'user' &&
              m['content'].toString().contains('【沙箱执行结果（真实）】') &&
              m['content'].toString().contains(nonce),
        ),
        isTrue,
        reason: '第二次模型请求必须包含真实 stdout，而不是只在 UI 显示命令',
      );
    });

    test('无实时证据的天气断言被纠正，不确定回复不误伤', () async {
      replies.add('明天肯定下大雨，必须带伞。');
      final Map<String, dynamic> corrected = await chat('明天要带伞吗？');
      expect(corrected['fresh_fact_claim_corrected'], isTrue);
      expect(corrected['reply'], contains('还没查到'));
      expect(corrected['reply'], isNot(contains('肯定下大雨')));
      final List<Map<String, dynamic>> turns = await store.readRecords('turns');
      expect(
        turns.where((Map<String, dynamic> t) => t['role'] == 'assistant'),
        everyElement(
          predicate<Map<String, dynamic>>(
            (Map<String, dynamic> t) =>
                !(t['text'] ?? '').toString().contains('肯定下大雨'),
          ),
        ),
      );

      replies.add('我还没查到实时天气，暂时不能判断要不要带伞。');
      final Map<String, dynamic> uncertain = await chat('明天要带伞吗？');
      expect(uncertain['fresh_fact_claim_corrected'], isFalse);
      expect(uncertain['reply'], contains('不能判断'));
    });
  });
}
