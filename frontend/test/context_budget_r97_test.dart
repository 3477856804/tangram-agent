import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/context_budget.dart';
import 'package:tangram/harness/preference_capture.dart';

void main() {
  test('长历史只保留近期原文并按相关性召回旧片段', () {
    final List<Map<String, dynamic>> history = <Map<String, dynamic>>[];
    for (int i = 0; i < 20; i++) {
      history.add(<String, dynamic>{
        'role': i.isEven ? 'user' : 'assistant',
        'content': i == 2
            ? '当时决定使用 SQLite WAL，暂不引入 Redis。'
            : '第 $i 轮普通讨论，包含一些过程细节。' * 3,
      });
    }
    final result = ContextBudget.compactHistory(
      history,
      query: '上次数据库存储方案是什么？SQLite WAL',
      sessionPoints: const <String>['user: 旧会话摘要不应重复'],
    );
    expect(result.history.length, 8);
    expect(result.droppedMessages, 12);
    expect(result.recall, contains('SQLite WAL'));
    expect(result.beforeTokens, greaterThan(result.afterTokens));
    expect(result.compressionRatio, lessThan(0.7));
    expect(result.toJson()['saved_tokens'], greaterThan(0));
  });

  test('压缩比按裁剪前原始消息计算，长消息截断计入收益', () {
    final List<Map<String, dynamic>> source = <Map<String, dynamic>>[
      for (int i = 0; i < 10; i++)
        <String, dynamic>{
          'role': i.isEven ? 'user' : 'assistant',
          'content': i == 0
              ? '旧日志：' + List<String>.filled(2500, '历史上下文').join()
              : '第 $i 轮近期消息',
        },
    ];
    final ContextBudgetResult result = ContextBudget.compactHistory(
      source,
      query: '继续',
      learn: false,
    );
    expect(result.beforeTokens, greaterThan(1250));
    expect(result.afterTokens, lessThan(result.beforeTokens));
    expect(result.toJson()['compression_ratio'], lessThan(1.0));
    expect(result.toJson()['saved_tokens'], greaterThan(0));
  });

  test('旧消息再长也不挤占未超预算的近期原文', () {
    final history = <Map<String, dynamic>>[
      for (var i = 0; i < 4; i++)
        <String, dynamic>{'role': 'user', 'content': '旧$i ${'x' * 1300}'},
      for (var i = 0; i < 8; i++)
        <String, dynamic>{
          'role': i.isEven ? 'user' : 'assistant',
          'content': '近期消息 $i ${'y' * 180}',
        },
    ];
    final result = ContextBudget.compactHistory(history, query: '近期');
    expect(result.history.length, 8);
    expect(result.droppedMessages, 4);
    expect(result.history.first['content'], startsWith('近期消息 0'));
    expect(result.history.last['content'], startsWith('近期消息 7'));
  });

  test('不足 keep 条但字符超预算时仍裁剪最旧消息', () {
    final history = <Map<String, dynamic>>[
      for (var i = 0; i < 7; i++)
        <String, dynamic>{'role': 'user', 'content': '消息 $i ${'z' * 1900}'},
    ];
    final result = ContextBudget.compactHistory(history, query: '消息');
    expect(result.history.length, lessThan(7));
    expect(result.history.last['content'], startsWith('消息 6'));
    expect(
      result.history.fold<int>(
        0,
        (int sum, Map<String, dynamic> m) =>
            sum + (m['content'] as String).length,
      ),
      lessThanOrEqualTo(ContextBudget.maxHistoryChars),
    );
  });

  test('关闭学习后不注入会话摘要，工具输出保留头尾', () {
    final result = ContextBudget.compactHistory(
      List<Map<String, dynamic>>.generate(
        12,
        (int i) => <String, dynamic>{'role': 'user', 'content': '旧消息 $i'},
      ),
      query: '完全不匹配',
      sessionPoints: const <String>['user: 不应出现的摘要'],
      learn: false,
    );
    expect(result.recall, isNot(contains('不应出现')));
    final output = ContextBudget.toolOutput(
      'HEAD${'x' * 9000}TAIL',
      maxChars: 1000,
      headChars: 400,
      tailChars: 200,
    );
    expect(output, startsWith('HEAD'));
    expect(output, endsWith('TAIL'));
    expect(output, contains('已省略'));
  });

  test('只捕获明确长期偏好', () {
    expect(PreferenceCapture.extract('记住：以后回答先给结论，尽量短'), contains('先给结论'));
    expect(PreferenceCapture.extract('我偏好中文回答'), '中文回答');
    expect(PreferenceCapture.extract('今天有点累'), isNull);
    expect(PreferenceCapture.extract('你还记得我的偏好吗？'), isNull);
    expect(PreferenceCapture.extract('我以后会不会失败？'), isNull);
  });
}
