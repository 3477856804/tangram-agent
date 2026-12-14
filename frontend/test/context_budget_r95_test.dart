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
