
library;

import 'dart:io' show Platform;
import 'dart:math' as math;

class GenerationPlan {
  const GenerationPlan({
    required this.stableSystem,
    required this.maxTokens,
    required this.promptTokens,
    required this.prefillChunks,
    required this.draftTokens,
    required this.threads,
    required this.prefixReused,
  });

  final String stableSystem;

  final int maxTokens;

  final int promptTokens;

  final List<int> prefillChunks;

  final int draftTokens;

  final int threads;

  final bool prefixReused;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'max_tokens': maxTokens,
        'prompt_tokens': promptTokens,
        'prefill_chunks': prefillChunks,
        'draft_tokens': draftTokens,
        'threads': threads,
        'prefix_reused': prefixReused,
      };
}

class PrefixTracker {
  String _last = '';
  int _hits = 0;
  int _misses = 0;

  bool observe(String system) {
    final bool hit = system.isNotEmpty && system == _last;
    if (hit) {
      _hits++;
    } else {
      _misses++;
    }
    _last = system;
    return hit;
  }

  void reset() {
    _last = '';
  }

  Map<String, dynamic> get stats => <String, dynamic>{
        'hits': _hits,
        'misses': _misses,
        'hit_rate': (_hits + _misses) == 0
            ? 0.0
            : _hits / (_hits + _misses),
      };
}

class SpeculativeTracker {
  double _ema = 0;
  int _drafted = 0;
  int _accepted = 0;
  int _rounds = 0;

  void observe({required int drafted, required int accepted}) {
    if (drafted <= 0) return;
    _rounds++;
    _drafted += drafted;
    _accepted += accepted.clamp(0, drafted);
    final double ratio = accepted.clamp(0, drafted) / drafted;
    _ema = _rounds == 1 ? ratio : (_ema * 0.7 + ratio * 0.3);
  }

  int draftLength({int cap = 6}) {
    if (_rounds < 2) return math.min(2, cap);
    if (_ema >= 0.75) return math.min(cap, 6);
    if (_ema >= 0.5) return math.min(cap, 4);
    if (_ema >= 0.3) return math.min(cap, 2);
    return 0;
  }

  Map<String, dynamic> get stats => <String, dynamic>{
        'rounds': _rounds,
        'drafted': _drafted,
        'accepted': _accepted,
        'acceptance_ema': _ema,
      };
}

class DeepInferPlanner {
  DeepInferPlanner({
    this.contextSize = 2048,
    int? threads,
    this.maxDraftTokens = 6,
  }) : threads = threads ?? defaultThreads();

  final int contextSize;
  final int threads;
  final int maxDraftTokens;

  final PrefixTracker prefixes = PrefixTracker();
  final SpeculativeTracker speculation = SpeculativeTracker();

  int _generations = 0;
  int _totalPromptTokens = 0;
  int _totalCompletionTokens = 0;
  int _totalLatencyMs = 0;
  Map<String, dynamic>? _lastRequest;

  static int defaultThreads({int? availableCores}) {
    final int cores = availableCores ?? _cores();
    return math.max(1, math.min(8, cores <= 2 ? cores : cores - 1));
  }

  static int _cores() {
    try {
      final int n = Platform.numberOfProcessors;
      if (n > 0) return n;
    } on Object {

    }
    return 4;
  }

  static int estimateTokens(String text) {
    if (text.isEmpty) return 0;
    int cjk = 0;
    int latinWords = 0;
    int symbols = 0;
    bool inWord = false;
    for (final int r in text.runes) {
      final bool isCjk = (r >= 0x4E00 && r <= 0x9FFF) ||
          (r >= 0x3040 && r <= 0x30FF) ||
          (r >= 0x3400 && r <= 0x4DBF);
      final bool isLatin = (r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A);
      if (isCjk) {
        cjk++;
        inWord = false;
      } else if (isLatin) {
        if (!inWord) latinWords++;
        inWord = true;
      } else {
        if (r != 0x20 && r != 0x0A && r != 0x09) symbols++;
        inWord = false;
      }
    }
    final int base = cjk + (latinWords * 1.3).ceil() + symbols;

    return (cjk > 0 && latinWords > 0) ? base + 1 : base;
  }

  static List<int> prefillChunks(int promptTokens) {
    if (promptTokens <= 0) return const <int>[];
    final List<int> out = <int>[];
    int left = promptTokens;
    int size = 128;
    while (left > 0) {
      final int take = left < size ? left : size;
      out.add(take);
      left -= take;
      size = math.min(1024, size * 2);
    }
    return out;
  }

  GenerationPlan plan({
    required String system,
    required String user,
    int maxTokens = 512,
  }) {
    final int promptTokens = estimateTokens(system) + estimateTokens(user) + 16;
    final int budget = math.max(16, contextSize - promptTokens - 64);
    final int limit = math.min(maxTokens, budget);
    final bool reused = prefixes.observe(system);
    return GenerationPlan(
      stableSystem: system,
      maxTokens: limit,
      promptTokens: promptTokens,
      prefillChunks: prefillChunks(promptTokens),
      draftTokens: speculation.draftLength(cap: maxDraftTokens),
      threads: threads,
      prefixReused: reused,
    );
  }

  void record({
    required int promptTokens,
    required int completionTokens,
    required Duration latency,
    int drafted = 0,
    int accepted = 0,
    Map<String, dynamic>? requestMetrics,
  }) {
    _generations++;
    _totalPromptTokens += promptTokens;
    _totalCompletionTokens += completionTokens;
    _totalLatencyMs += latency.inMilliseconds;
    if (requestMetrics != null) _lastRequest = Map<String, dynamic>.unmodifiable(requestMetrics);
    speculation.observe(drafted: drafted, accepted: accepted);
  }

  Map<String, dynamic> metrics() => <String, dynamic>{
        'generations': _generations,
        'prompt_tokens': _totalPromptTokens,
        'completion_tokens': _totalCompletionTokens,
        'avg_latency_ms': _generations == 0
            ? 0
            : (_totalLatencyMs / _generations).round(),
        'tokens_per_second': _totalLatencyMs == 0
            ? 0.0
            : _totalCompletionTokens * 1000 / _totalLatencyMs,
        if (_lastRequest != null) 'last_request': _lastRequest,
        'prefix': prefixes.stats,
        'speculation': speculation.stats,
        'threads': threads,
        'context_size': contextSize,
      };
}