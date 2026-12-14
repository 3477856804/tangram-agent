import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/store.dart';
import 'package:tangram/harness/token_ledger.dart';

void main() {
  test('usage 区分引擎值与估算，账本不保存正文', () async {
    final Directory root = await Directory.systemTemp.createTemp(
      'tga-ledger-r95-',
    );
    addTearDown(() => root.delete(recursive: true));
    HarnessStore.overrideForTest(root);
    final TokenLedger ledger = TokenLedger(HarnessStore.instanceSyncForTest());
    final TokenUsageAccumulator usage = TokenUsageAccumulator()
      ..addRemote(<String, dynamic>{
        'prompt_tokens': 120,
        'completion_tokens': 30,
        'prompt_tokens_details': <String, dynamic>{'cached_tokens': 64},
      });
    expect(usage.allEngineUsage, isTrue);
    expect(usage.cached, 64);
    await ledger.record(<String, dynamic>{
      'input_tokens': usage.engineInput,
      'output_tokens': usage.engineOutput,
      'engine_input_tokens': usage.engineInput,
      'engine_output_tokens': usage.engineOutput,
      'token_source': 'engine_usage',
      'text': '不应写入',
      'reply': '也不应写入',
      'context': <String, dynamic>{
        'before_tokens': 1000,
        'after_tokens': 400,
        'dropped_messages': 8,
      },
    });
    final String raw = await File(
      '${root.path}/usage_ledger.jsonl',
    ).readAsString();
    expect(raw, isNot(contains('不应写入')));
    final Map<String, dynamic> summary = await ledger.summary();
    expect(summary['turns'], 1);
    expect(summary['engine_usage_turns'], 1);
    expect(summary['input_tokens'], 120);
    expect(summary['context_saved_tokens'], 600);
    expect(summary['context_compression_ratio'], 0.4);
  });
}
