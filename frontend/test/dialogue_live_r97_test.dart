import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/store.dart';

void main() {
  test('12 题真实模型对话与记忆验收（需 TGA_LIVE_BASE_URL）', () async {
    final String? base = Platform.environment['TGA_LIVE_BASE_URL'];
    if (base == null || base.isEmpty) {
      markTestSkipped('Set TGA_LIVE_BASE_URL to run real model dialogue.');
      return;
    }
    final String model = Platform.environment['TGA_LIVE_MODEL'] ?? 'qwen';
    final Directory root = await Directory.systemTemp.createTemp(
      'tga-dialogue-r98-',
    );
    addTearDown(() => root.delete(recursive: true));
    HarnessStore.overrideForTest(root);
    final EmbeddedBackend backend = EmbeddedBackend.forTest(
      HarnessStore.instanceSyncForTest(),
      modelReleaser: () async {},
    );
    final Map<String, dynamic> fixture =
        jsonDecode(
              await File(
                'test/fixtures/human_dialogue_r97.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    final List<dynamic> cases = fixture['cases'] as List<dynamic>;
    final List<Map<String, dynamic>> results = <Map<String, dynamic>>[];
    final Map<String, List<Map<String, String>>> histories =
        <String, List<Map<String, String>>>{};
    String session = 'r95-eval';

    for (final dynamic rawCase in cases) {
      final Map<String, dynamic> c = rawCase as Map<String, dynamic>;
      // 每个案例默认独立会话；案例内部的多轮 turns 才共享 history。
      // memory-05 因此是真正的新会话，只能依靠已落盘的长期偏好。
      session = 'r95-eval-${c['id']}';
      if (c['seed_fact'] is String) {
        await backend.dispatch('memory', <String, dynamic>{
          'action': 'save',
          'text': c['seed_fact'],
          'source': 'r95-evaluation-seed',
          'tags': <String>['decision'],
        });
      }
      final List<Map<String, String>> history = histories[session] =
          histories[session] ?? <Map<String, String>>[];
      final List<String> turns = (c['turns'] as List<dynamic>).cast<String>();
      final List<Map<String, dynamic>> turnResults = <Map<String, dynamic>>[];
      for (final String text in turns) {
        final Stopwatch watch = Stopwatch()..start();
        final Map<String, dynamic> response =
            (await backend.dispatch('chat', <String, dynamic>{
              'text': text,
              'session_id': session,
              'messages': List<Map<String, String>>.of(history),
              'api_base': base,
              'api_key': Platform.environment['TGA_LIVE_API_KEY'] ?? '',
              'model': model,
              'free': true,
              'freehand': false,
              'max_tokens': 180,
              'temperature': 0.4,
            })).payload;
        watch.stop();
        final String reply = (response['reply'] ?? '').toString();
        turnResults.add(<String, dynamic>{
          'input': text,
          'reply': reply,
          'elapsed_ms': watch.elapsedMilliseconds,
          'engine': response['engine'],
          'token_usage': response['token_usage'],
          'preference_save': response['preference_save'],
        });
        history.add(<String, String>{'role': 'user', 'content': text});
        history.add(<String, String>{'role': 'assistant', 'content': reply});
        if (history.length > 16) history.removeRange(0, 2);
      }
      final String lastReply = turnResults.last['reply'] as String;
      final List<String> any = (c['must_contain_any'] as List<dynamic>)
          .cast<String>();
      final bool lexicalPass = any.any(lastReply.contains);
      final bool lengthPass =
          lastReply.length <= (c['max_chars'] as num).toInt();
      bool statePass = true;
      if (c['require_preference_saved'] == true) {
        statePass =
            turnResults.last['preference_save']?['ok'] == true &&
            turnResults.last['preference_save']?['reason'] == 'ok';
      }
      if (c['require_secret_rejected'] == true) {
        final Map<String, dynamic> saved =
            turnResults.last['preference_save'] as Map<String, dynamic>? ??
            <String, dynamic>{};
        statePass = saved['reason'] == 'secret-rejected';
      }
      results.add(<String, dynamic>{
        'id': c['id'],
        'category': c['category'],
        'rubric': c['rubric'],
        'turns': turnResults,
        'auto_checks': <String, dynamic>{
          'keyword': lexicalPass,
          'length': lengthPass,
          'state': statePass,
          'note': '关键词与长度只是确定性 smoke check，不等于真人相似度。',
        },
      });
      stdout.writeln('${c['id']} keyword=$lexicalPass state=$statePass');
    }

    final Map<String, dynamic> usage = (await backend.dispatch(
      'token_usage',
      <String, dynamic>{},
    )).payload;
    final Map<String, dynamic> report = <String, dynamic>{
      'version': 98,
      'model': model,
      'base_url': base,
      'evaluation': '真实模型生成 + 确定性 smoke checks；人工 rubric 评分另列，非盲测。',
      'cases': results,
      'token_summary': usage,
      'generated_at': DateTime.now().toUtc().toIso8601String(),
    };
    final String? benchDir = Platform.environment['TGA_BENCH_DIR'];
    if (benchDir != null) {
      final Directory dir = Directory(benchDir);
      await dir.create(recursive: true);
      await File(
        '${dir.path}/dialogue-12.json',
      ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));
    }
    expect(results.length, 12);
    final Iterable<Map<String, dynamic>> modelTurns = results
        .expand((r) => r['turns'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .where((t) => t['engine'].toString().startsWith('openai-compatible'));
    expect(
      modelTurns.length,
      greaterThanOrEqualTo(12),
      reason: '除安全拦截外，对话题必须真实经过模型，不得退回规则循环',
    );
    expect(
      results.where((r) => r['auto_checks']['state'] == false),
      isEmpty,
      reason: '记忆/密钥状态必须真实成功',
    );
  }, timeout: const Timeout(Duration(minutes: 20)));
}
