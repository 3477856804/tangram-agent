import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'deep_infer.dart';
import 'store.dart';

class TokenUsageAccumulator {
  final List<Map<String, dynamic>> calls = <Map<String, dynamic>>[];

  void addRemote(Map<String, dynamic> raw, {String stage = 'chat'}) {
    final int? input = _nullableInt(raw['prompt_tokens']);
    final int? output = _nullableInt(raw['completion_tokens']);
    int cached = 0;
    final Object? details = raw['prompt_tokens_details'];
    if (details is Map && details['cached_tokens'] is num) {
      cached = (details['cached_tokens'] as num).toInt();
    }
    if (raw['cached_tokens'] is num) {
      cached = math.max(cached, (raw['cached_tokens'] as num).toInt());
    }
    final Object? cacheHit = raw['prompt_cache_hit_tokens'];
    if (cacheHit is num) cached = math.max(cached, cacheHit.toInt());
    calls.add(<String, dynamic>{
      'stage': stage,
      'input_tokens': input,
      'output_tokens': output,
      'cached_tokens': cached,
      'source': input != null && output != null
          ? 'engine_usage'
          : 'incomplete_usage',
    });
  }

  void addLocal(Map<String, dynamic> metrics, {String stage = 'chat'}) {
    final int? input = _nullableInt(metrics['prompt_tokens']);
    final int? output = _nullableInt(metrics['completion_tokens']);
    final String source = (metrics['token_source'] ?? 'character_estimate')
        .toString();
    calls.add(<String, dynamic>{
      'stage': stage,
      'input_tokens': input,
      'output_tokens': output,
      'cached_tokens': _nullableInt(metrics['cached_prompt_tokens']) ?? 0,
      'source': source,
    });
  }

  bool get allEngineUsage =>
      calls.isNotEmpty &&
      calls.every(
        (Map<String, dynamic> c) =>
            c['source'] == 'engine_usage' || c['source'] == 'native_perf',
      );

  bool get hasNativePerf =>
      calls.any((Map<String, dynamic> c) => c['source'] == 'native_perf');

  int get engineInput => calls.fold(
    0,
    (int sum, Map<String, dynamic> c) =>
        sum + (c['input_tokens'] is int ? c['input_tokens'] as int : 0),
  );

  int get engineOutput => calls.fold(
    0,
    (int sum, Map<String, dynamic> c) =>
        sum + (c['output_tokens'] is int ? c['output_tokens'] as int : 0),
  );

  int get cached => calls.fold(
    0,
    (int sum, Map<String, dynamic> c) =>
        sum + (c['cached_tokens'] is int ? c['cached_tokens'] as int : 0),
  );

  static int? _nullableInt(Object? value) =>
      value is num ? value.toInt() : int.tryParse('$value');
}

class TokenLedger {
  TokenLedger(this.store);

  final HarnessStore store;
  Future<void> _writeChain = Future<void>.value();

  File get _file => store.file('usage_ledger.jsonl');

  Future<void> record(Map<String, dynamic> entry) {
    final Map<String, dynamic> safe =
        <String, dynamic>{
            'ts': DateTime.now().toUtc().toIso8601String(),
            ...entry,
          }
          ..remove('text')
          ..remove('reply')
          ..remove('api_key');
    final Future<void> next = _writeChain.then((_) async {
      await store.root.create(recursive: true);
      await _file.parent.create(recursive: true);
      await _file.writeAsString(
        '${jsonEncode(safe)}\n',
        mode: FileMode.append,
        flush: true,
      );
    });
    _writeChain = next.catchError((Object _) {});
    return next;
  }

  Future<Map<String, dynamic>> summary({int recentLimit = 50}) async {
    final List<Map<String, dynamic>> records = <Map<String, dynamic>>[];
    try {
      if (await _file.exists()) {
        final List<String> lines = await _file.readAsLines();
        for (final String line in lines) {
          if (line.trim().isEmpty) continue;
          try {
            final Object? decoded = jsonDecode(line);
            if (decoded is Map) {
              records.add(
                decoded.map((Object? k, Object? v) => MapEntry('$k', v)),
              );
            }
          } on FormatException {
            continue;
          }
        }
      }
    } on FileSystemException {
      // 账本不可读不能影响聊天；RPC 会明确返回零值与 read_error。
    }

    int input = 0;
    int output = 0;
    int engineInput = 0;
    int engineOutput = 0;
    int estimatedInput = 0;
    int cached = 0;
    int contextBefore = 0;
    int contextAfter = 0;
    int contextTurns = 0;
    int exactTurns = 0;
    int modelTurns = 0;
    int compressedTurns = 0;

    for (final Map<String, dynamic> r in records) {
      input += _int(r['input_tokens']);
      output += _int(r['output_tokens']);
      engineInput += _int(r['engine_input_tokens']);
      engineOutput += _int(r['engine_output_tokens']);
      estimatedInput += _int(r['estimated_input_tokens']);
      cached += _int(r['cached_tokens']);
      if (_int(r['model_calls']) > 0) modelTurns++;
      if (r['token_source'] == 'engine_usage') exactTurns++;
      final Map<String, dynamic>? context = r['context'] is Map
          ? (r['context'] as Map).map(
              (Object? k, Object? v) => MapEntry('$k', v),
            )
          : null;
      if (context != null) {
        final int before = _int(context['before_tokens']);
        final int after = _int(context['after_tokens']);
        if (before > 0) {
          contextBefore += before;
          contextAfter += after;
          contextTurns++;
          if (_int(context['dropped_messages']) > 0) compressedTurns++;
        }
      }
    }

    final int turns = records.length;
    return <String, dynamic>{
      'turns': turns,
      'model_turns': modelTurns,
      'local_only_turns': turns - modelTurns,
      'engine_usage_turns': exactTurns,
      'input_tokens': input,
      'output_tokens': output,
      'total_tokens': input + output,
      'average_input_tokens': turns == 0 ? 0 : input / turns,
      'average_output_tokens': turns == 0 ? 0 : output / turns,
      'average_model_input_tokens': modelTurns == 0 ? 0 : input / modelTurns,
      'average_model_output_tokens': modelTurns == 0 ? 0 : output / modelTurns,
      'engine_input_tokens': engineInput,
      'engine_output_tokens': engineOutput,
      'estimated_input_tokens': estimatedInput,
      'cached_tokens': cached,
      'context_turns': contextTurns,
      'compressed_turns': compressedTurns,
      'context_before_tokens': contextBefore,
      'context_after_tokens': contextAfter,
      'context_saved_tokens': contextBefore - contextAfter,
      'context_compression_ratio': contextBefore == 0
          ? 1.0
          : contextAfter / contextBefore,
      'context_metric': 'character_estimate',
      'ledger': 'usage_ledger.jsonl',
      'recent': records.length <= recentLimit
          ? records.reversed.toList()
          : records.sublist(records.length - recentLimit).reversed.toList(),
    };
  }

  static int estimateInput(String system, List<Map<String, dynamic>> history) {
    int total = DeepInferPlanner.estimateTokens(system) + 16;
    for (final Map<String, dynamic> message in history) {
      total += DeepInferPlanner.estimateTokens(
        (message['content'] ?? '').toString(),
      );
      total += 4;
    }
    return total;
  }

  static int _int(Object? value) => value is num ? value.toInt() : 0;
}
