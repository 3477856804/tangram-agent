import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:llamadart/llamadart.dart';

import 'deep_infer.dart';
import 'gguf_probe.dart';
import 'prompt_kit.dart';
import 'store.dart';

class _LoadProfile {
  const _LoadProfile({
    required this.gpuLayers,
    required this.batchSize,
    required this.contextSize,
    required this.threads,
    required this.timeout,
  });
  final int gpuLayers;
  final int batchSize;
  final int contextSize;
  final int threads;
  final int timeout;
}

class _RunConfig {
  const _RunConfig({
    this.contextSize,
    this.threads,
    this.gpuLayers,
    this.flashAttention,
    this.kvCacheType,
  });

  final int? contextSize;
  final int? threads;
  final int? gpuLayers;
  final FlashAttention? flashAttention;
  final KvCacheType? kvCacheType;
}

String fitTextToTokenBudget(
  String text,
  int maxTokens, {
  bool keepTail = false,
}) {
  if (maxTokens <= 0 || text.isEmpty) return '';
  if (DeepInferPlanner.estimateTokens(text) <= maxTokens) return text;
  final int contentBudget = math.max(0, maxTokens - 12);
  int low = 0;
  int high = text.length;
  while (low < high) {
    final int mid = (low + high + 1) ~/ 2;
    final String slice = keepTail
        ? text.substring(text.length - mid)
        : text.substring(0, mid);
    final String candidate = keepTail ? '…[较早内容已裁剪]$slice' : '$slice…[后续内容已裁剪]';
    if (DeepInferPlanner.estimateTokens(candidate) <= contentBudget) {
      low = mid;
    } else {
      high = mid - 1;
    }
  }
  if (low == 0) return '';
  final String cut = keepTail
      ? text.substring(text.length - low)
      : text.substring(0, low);
  return keepTail ? '…[较早内容已裁剪]$cut' : '$cut…[后续内容已裁剪]';
}

Future<String> fitTextToExactTokenBudget(
  String text,
  int maxTokens,
  Future<int> Function(String text) countTokens, {
  bool keepTail = false,
}) async {
  if (maxTokens <= 0 || text.isEmpty) return '';
  if (await countTokens(text) <= maxTokens) return text;
  int low = 0;
  int high = text.length;
  while (low < high) {
    final int mid = (low + high + 1) ~/ 2;
    final String slice = keepTail
        ? text.substring(text.length - mid)
        : text.substring(0, mid);
    final String candidate = keepTail ? '…[较早内容已裁剪]$slice' : '$slice…[后续内容已裁剪]';
    if (await countTokens(candidate) <= maxTokens) {
      low = mid;
    } else {
      high = mid - 1;
    }
  }
  if (low == 0) return '';
  final String cut = keepTail
      ? text.substring(text.length - low)
      : text.substring(0, low);
  return keepTail ? '…[较早内容已裁剪]$cut' : '$cut…[后续内容已裁剪]';
}

typedef PreparedLocalPrompt = ({
  String system,
  String user,
  int promptTokenBudget,
  int responseReserve,
  bool systemTrimmed,
  bool userTrimmed,
});

Future<PreparedLocalPrompt> prepareLocalPrompt({
  required String system,
  required String user,
  required int contextSize,
  required int maxTokens,
  required Future<int> Function(String text) countTokens,
}) async {
  final int responseReserve = math.min(
    math.max(1, maxTokens),
    math.max(8, contextSize ~/ 4),
  );

  final int templateReserve = math.min(96, math.max(8, contextSize ~/ 4));
  final int promptTokenBudget = math.max(
    8,
    contextSize - responseReserve - templateReserve,
  );
  final String safeUser = await fitTextToExactTokenBudget(
    user,
    math.max(4, promptTokenBudget ~/ 3),
    countTokens,
    keepTail: true,
  );
  final int userTokens = await countTokens(safeUser);
  final int roleReserve = math.min(24, math.max(4, promptTokenBudget ~/ 8));
  final int systemBudget = math.max(
    0,
    promptTokenBudget - userTokens - roleReserve,
  );
  String safeSystem = system;
  const String historyMarker = '\n\n【此前对话（按时间顺序）】\n';
  final int historyAt = system.indexOf(historyMarker);
  if (historyAt >= 0) {
    final String core = system.substring(0, historyAt);
    final String history = system.substring(historyAt + historyMarker.length);
    final int markerTokens = await countTokens(historyMarker);
    final int historyContentBudget = math.max(0, systemBudget - markerTokens);
    final String safeCore = await fitTextToExactTokenBudget(
      core,
      historyContentBudget ~/ 2,
      countTokens,
    );
    final int coreTokens = await countTokens(safeCore);
    final int historyBudget = math.max(0, historyContentBudget - coreTokens);
    final String safeHistory = await fitTextToExactTokenBudget(
      history,
      historyBudget,
      countTokens,
      keepTail: true,
    );
    safeSystem = '$safeCore$historyMarker$safeHistory';
  } else {
    safeSystem = await fitTextToExactTokenBudget(
      system,
      systemBudget,
      countTokens,
    );
  }
  return (
    system: safeSystem,
    user: safeUser,
    promptTokenBudget: promptTokenBudget,
    responseReserve: responseReserve,
    systemTrimmed: safeSystem != system,
    userTrimmed: safeUser != user,
  );
}

List<LlamaChatMessage> buildLocalChatMessages({
  required String system,
  required String user,
  List<String> imagePaths = const <String>[],
}) {
  return <LlamaChatMessage>[
    LlamaChatMessage.fromText(role: LlamaChatRole.system, text: system),
    if (imagePaths.isEmpty)
      LlamaChatMessage.fromText(role: LlamaChatRole.user, text: user)
    else
      LlamaChatMessage.withContent(
        role: LlamaChatRole.user,
        content: <LlamaContentPart>[
          LlamaTextContent(user),
          for (final String path in imagePaths) LlamaImageContent(path: path),
        ],
      ),
  ];
}

class LocalInferenceResult {
  const LocalInferenceResult({
    required this.ok,
    this.text = '',
    this.error = '',
    this.modelPath = '',
    this.metrics = const <String, dynamic>{},
    this.cancelled = false,
  });
  final bool ok;
  final String text;
  final String error;
  final String modelPath;

  final bool cancelled;

  final Map<String, dynamic> metrics;
}

class LocalInference {
  LocalInference._();

  static final LocalInference instance = LocalInference._();

  DeepInferPlanner planner = DeepInferPlanner(contextSize: 2048);

  LlamaEngine? _engine;
  String? _loadedPath;
  String? _projectorPath;
  bool _loading = false;
  bool _generating = false;
  Completer<void>? _generationDone;
  int _generationEpoch = 0;
  int _loadEpoch = 0;
  String? _lastError;
  int? _lastLoadMs;
  Map<String, dynamic>? _lastLoadProfile;

  bool get isLoaded => _engine != null && _loadedPath != null;
  String? get loadedPath => _loadedPath;
  bool get isGenerating => _generating;
  String? get lastError => _lastError;

  void cancelGeneration() {
    _generationEpoch++;
    _engine?.cancelGeneration();
  }

  bool get hasProjector => _projectorPath != null;

  Map<String, dynamic> get metrics => <String, dynamic>{
    ...planner.metrics(),
    if (_lastLoadMs != null) 'last_load_ms': _lastLoadMs,
    if (_lastLoadProfile != null) 'last_load_profile': _lastLoadProfile,
    'process_max_rss_bytes': ProcessInfo.maxRss,
    'process_current_rss_bytes': ProcessInfo.currentRss,
  };

  Future<String?> load(String modelPath) async {
    if (_loadedPath == modelPath && _engine != null) return null;
    if (_loading) return '模型正在加载中，请稍候';
    if (_generating) return '本地模型正在生成，请先停止后再切换权重';
    final f = File(modelPath);
    if (!f.existsSync()) {
      return '权重文件不存在：$modelPath';
    }
    final size = await f.length();
    if (size < 1024 * 1024) {
      return '权重文件不完整（${size}B），请重新下载';
    }

    final String? probeError = await validateMainGguf(f);
    if (probeError != null) {
      _lastError = probeError;
      return probeError;
    }
    final int? totalMemory = await _totalMemoryBytes();
    final String? memoryError = oversizedModelError(
      modelBytes: await _totalWeightBytes(f, size),
      totalMemoryBytes: totalMemory,
    );
    if (memoryError != null) {
      _lastError = memoryError;
      return memoryError;
    }

    _loading = true;
    final int loadEpoch = ++_loadEpoch;
    _lastError = null;
    try {
      await _releaseEngine();

      final _RunConfig cfg = await _readRunConfig();
      final int threads = math.min(
        math.max(1, cfg.threads ?? planner.threads),
        math.max(1, Platform.numberOfProcessors),
      );
      final int ctx = math.max(512, cfg.contextSize ?? planner.contextSize);
      if (threads != planner.threads || ctx != planner.contextSize) {
        planner = DeepInferPlanner(contextSize: ctx, threads: threads);
      }
      final int gpuLayers = (cfg.gpuLayers ?? 99)
          .clamp(0, ModelParams.maxGpuLayers)
          .toInt();
      final KvCacheType kv = cfg.kvCacheType ?? KvCacheType.f16;
      FlashAttention flash = cfg.flashAttention ?? FlashAttention.auto;
      if (kv != KvCacheType.f16 && flash != FlashAttention.enabled) {
        flash = FlashAttention.enabled;
      }
      final source = LlamaModel(ModelSource.path(modelPath));

      final List<_LoadProfile> profiles = <_LoadProfile>[
        _LoadProfile(
          gpuLayers: gpuLayers,
          batchSize: 256,
          contextSize: ctx,
          threads: threads,
          timeout: 180,
        ),
        _LoadProfile(
          gpuLayers: 0,
          batchSize: 128,
          contextSize: ctx,
          threads: threads,
          timeout: 180,
        ),
        _LoadProfile(
          gpuLayers: 0,
          batchSize: 64,
          contextSize: ctx < 1024 ? ctx : 1024,
          threads: threads < 2 ? threads : 2,
          timeout: 180,
        ),

        _LoadProfile(
          gpuLayers: 0,
          batchSize: 32,
          contextSize: ctx < 512 ? ctx : 512,
          threads: threads < 2 ? threads : 2,
          timeout: 180,
        ),

        _LoadProfile(
          gpuLayers: 0,
          batchSize: 8,
          contextSize: ctx < 128 ? ctx : 128,
          threads: 1,
          timeout: 180,
        ),
      ];
      Object? lastFailure;
      Future<bool> tryProfile(
        _LoadProfile p,
        FlashAttention fa,
        KvCacheType cache,
      ) async {
        final Stopwatch loadWatch = Stopwatch()..start();
        LlamaEngine? engine;
        try {
          engine = await LlamaEngine.load(
            source,
            params: ModelParams(
              contextSize: p.contextSize,
              numberOfThreads: p.threads,
              numberOfThreadsBatch: p.threads,
              batchSize: p.batchSize,
              gpuLayers: p.gpuLayers,
              flashAttention: fa,
              cacheTypeK: cache,
              cacheTypeV: cache,
              useMmap: true,

              preferredBackend: p.gpuLayers > 0
                  ? GpuBackend.vulkan
                  : GpuBackend.auto,
            ),
          ).timeout(Duration(seconds: p.timeout));
          if (loadEpoch != _loadEpoch) {
            await engine.dispose();
            return false;
          }
          _engine = engine;
          _loadedPath = modelPath;

          planner = DeepInferPlanner(
            contextSize: p.contextSize,
            threads: p.threads,
          );
          _lastLoadMs = loadWatch.elapsedMilliseconds;
          _lastLoadProfile = <String, dynamic>{
            'context_size': p.contextSize,
            'batch_size': p.batchSize,
            'threads': p.threads,
            'gpu_layers': p.gpuLayers,
            'flash_attention': fa.name,
            'kv_cache': cache.name,
          };
          await _attachProjector(engine, modelPath);
          if (loadEpoch != _loadEpoch) {
            await engine.dispose();
            if (identical(_engine, engine)) {
              _engine = null;
              _loadedPath = null;
            }
            return false;
          }
          return true;
        } on Object catch (e) {
          if (engine != null) {
            try {
              await engine.dispose();
            } on Object {}
          }
          if (identical(_engine, engine)) {
            _engine = null;
            _loadedPath = null;

            _lastLoadMs = null;
            _lastLoadProfile = null;
          }
          lastFailure = e;
          return false;
        }
      }

      for (final _LoadProfile p in profiles) {
        if (loadEpoch != _loadEpoch) return '模型加载已取消';
        if (await tryProfile(p, flash, kv)) return null;
      }

      if (flash != FlashAttention.disabled || kv != KvCacheType.f16) {
        for (final _LoadProfile p in profiles.where(
          (_LoadProfile p) => p.gpuLayers == 0,
        )) {
          if (await tryProfile(p, FlashAttention.disabled, KvCacheType.f16)) {
            return null;
          }
        }
      }

      _lastError = lastFailure?.toString() ?? '未知错误';
      return _friendlyLoadError(lastFailure, size);
    } on Object catch (e) {
      _lastError = e.toString();
      _engine = null;
      _loadedPath = null;
      return _friendlyLoadError(e, size);
    } finally {
      _loading = false;
    }
  }

  Future<_RunConfig> _readRunConfig() async {
    try {
      final HarnessStore store = await HarnessStore.instance();
      final Map<String, dynamic> cfg = await store.readJson('run_config.json');
      final dynamic ctx = cfg['context_size'];
      final dynamic threads = cfg['threads'];
      final dynamic gpu = cfg['gpu_layers'];
      final dynamic flash = cfg['flash_attn'];
      final String kvRaw = (cfg['kv_cache'] ?? '').toString();
      final KvCacheType? kv = switch (kvRaw) {
        'q8_0' => KvCacheType.q8_0,
        'q4_0' => KvCacheType.q4_0,
        'f16' => KvCacheType.f16,
        _ => null,
      };
      return _RunConfig(
        contextSize: ctx is num ? ctx.toInt() : null,
        threads: threads is num ? threads.toInt() : null,
        gpuLayers: gpu is num ? gpu.toInt() : null,
        flashAttention: flash is bool
            ? (flash ? FlashAttention.enabled : FlashAttention.disabled)
            : null,
        kvCacheType: kv,
      );
    } on Object {
      return const _RunConfig();
    }
  }

  Future<void> _attachProjector(LlamaEngine engine, String modelPath) async {
    _projectorPath = null;
    try {
      final Directory dir = File(modelPath).parent;
      final List<File> candidates = dir.listSync().whereType<File>().where((
        File f,
      ) {
        final String n = f.path.toLowerCase();
        return n.endsWith('.gguf') && n.contains('mmproj');
      }).toList()..sort((File a, File b) => a.path.compareTo(b.path));
      if (candidates.isEmpty) return;
      await engine
          .loadMultimodalProjector(candidates.first.path)
          .timeout(const Duration(seconds: 180));
      _projectorPath = candidates.first.path;
    } on Object {
      _projectorPath = null;
    }
  }

  Future<int> _totalWeightBytes(File file, int firstSize) async {
    final GgufPathInfo info = classifyGgufPath(file.path);
    if (!info.isSharded) return firstSize;
    final String name = file.path
        .replaceAll('\\', '/')
        .split('/')
        .last
        .toLowerCase();
    final RegExpMatch? match = RegExp(
      r'^(.*)-\d{5}-of-\d{5}\.gguf$',
    ).firstMatch(name);
    if (match == null) return firstSize;
    int total = 0;
    await for (final FileSystemEntity entity in file.parent.list()) {
      if (entity is! File) continue;
      final String sibling = entity.path
          .replaceAll('\\', '/')
          .split('/')
          .last
          .toLowerCase();
      if (sibling.startsWith('${match.group(1)}-') &&
          RegExp(r'-\d{5}-of-\d{5}\.gguf$').hasMatch(sibling)) {
        total += await entity.length();
      }
    }
    return total > 0 ? total : firstSize;
  }

  Future<int?> _totalMemoryBytes() async {
    try {
      if (Platform.isLinux || Platform.isAndroid) {
        final String info = await File('/proc/meminfo').readAsString();
        final RegExpMatch? match = RegExp(
          r'MemTotal:\s*(\d+)\s*kB',
        ).firstMatch(info);
        final int kib = int.tryParse(match?.group(1) ?? '') ?? 0;
        if (kib > 0) return kib * 1024;
      }
    } on Object {}
    return null;
  }

  String _friendlyLoadError(Object? e, int size) {
    _engine = null;
    _loadedPath = null;
    final raw = e?.toString() ?? '未知错误';
    final mb = (size / (1024 * 1024)).toStringAsFixed(0);
    final lower = raw.toLowerCase();

    String cause;
    String advice = '请核对主模型文件、完整分片和运行时版本后重试';
    if (lower.contains('unknown architecture') ||
        lower.contains('unknown model architecture') ||
        lower.contains('unsupported architecture') ||
        lower.contains('model architecture') &&
            lower.contains('not supported')) {
      cause = '当前内置 llama.cpp 运行时不认识该模型架构';
      advice =
          '请更新 App/推理运行时，或改用当前版本支持的 GGUF；'
          '降低 batch/上下文不能解决架构不兼容';
    } else if (lower.contains('out of memory') ||
        lower.contains('bad_alloc') ||
        lower.contains('failed to allocate') ||
        lower.contains('ggml_allocr') && lower.contains('failed') ||
        lower.contains('memory') && lower.contains('alloc')) {
      cause = '内存不足，模型权重或计算缓冲无法分配';
      advice =
          '请换更小量化/更少参数的主模型；已尝试降低 batch 与上下文，'
          '但这些设置不能消除权重本身的内存占用';
    } else if (lower.contains('invalid magic') ||
        lower.contains('invalid model') ||
        lower.contains('failed to load model') ||
        lower.contains('tensor') && lower.contains('not found')) {
      cause = '权重结构无法加载，可能是文件截断、分片缺失或版本不兼容';
      advice =
          '请重新下载完整主模型并核对文件大小/SHA-256；'
          'MTP、mmproj 和中间分片不能单独运行';
    } else if (lower.contains('failed to open') ||
        lower.contains('no such file') ||
        lower.contains('cannot open')) {
      cause = '无法读取权重文件或其关联分片';
      advice = '请确认文件仍在原目录、存储权限正常，且全部分片位于同一目录';
    } else {
      cause = '底层加载失败';
    }

    final diagStart = raw.indexOf('(diagnostics=');
    final brief = (diagStart > 0 ? raw.substring(0, diagStart) : raw).trim();
    final gb = (size / (1024 * 1024 * 1024)).toStringAsFixed(2);
    return '加载 GGUF 失败（${gb}GB / ${mb}MB）：$cause。$brief'
        '。已自动尝试降低 batch、上下文及关闭 Flash Attention。$advice；'
        '也可在训练设置里配置 OpenAI 兼容 API';
  }

  Future<LocalInferenceResult> infer(
    String text, {
    String system = PromptKit.defaultSystem,
    int maxTokens = 512,
    List<String> imagePaths = const <String>[],
    void Function(String delta)? onDelta,
    int? requestEpoch,
  }) async {
    final engine = _engine;
    if (_loading) {
      return const LocalInferenceResult(ok: false, error: '模型正在加载，请稍候');
    }
    if (engine == null) {
      return const LocalInferenceResult(ok: false, error: '端侧模型尚未加载');
    }
    if (_generating) {
      return const LocalInferenceResult(
        ok: false,
        error: '已有一轮本地生成正在进行，请先停止并等待结束',
      );
    }
    if (imagePaths.isNotEmpty && !hasProjector) {
      return const LocalInferenceResult(
        ok: false,
        error:
            '当前模型没有 mmproj 多模态投影器，无法读取图片。'
            '请把同仓库的 mmproj*.gguf 一起下载到模型目录后重新运行。',
      );
    }
    final Stopwatch sw = Stopwatch()..start();
    final int generationEpoch = requestEpoch ?? _generationEpoch;
    final Completer<void> generationDone = Completer<void>();
    _generationDone = generationDone;
    _generating = true;
    Duration? firstDeltaAt;
    int deltaCount = 0;
    final StringBuffer replyBuffer = StringBuffer();
    LlamaGenerationUsage? usage;
    bool cancelRequested() => generationEpoch != _generationEpoch;
    try {
      PreparedLocalPrompt? prepared;
      GenerationPlan? plan;
      if (!cancelRequested()) {
        prepared = await prepareLocalPrompt(
          system: system,
          user: text,
          contextSize: planner.contextSize,
          maxTokens: maxTokens,
          countTokens: engine.getTokenCount,
        );
        plan = planner.plan(
          system: prepared.system,
          user: prepared.user,
          maxTokens: maxTokens,
        );
      }
      if (cancelRequested()) {
        return LocalInferenceResult(
          ok: true,
          text: '',
          cancelled: true,
          modelPath: _loadedPath ?? '',
          metrics: <String, dynamic>{
            'elapsed_ms': sw.elapsedMilliseconds,
            'cancelled': true,
            'before_decode': true,
          },
        );
      }
      final messages = buildLocalChatMessages(
        system: plan!.stableSystem,
        user: prepared!.user,
        imagePaths: imagePaths,
      );
      final stream = engine.create(
        messages,
        params: GenerationParams(maxTokens: plan.maxTokens),
      );
      await for (final LlamaCompletionChunk chunk in stream) {
        if (cancelRequested()) break;
        final LlamaGenerationUsage? chunkUsage = chunk.usage;
        if (chunkUsage != null) usage = chunkUsage;
        final String delta = chunk.text;
        if (delta.isEmpty) continue;
        firstDeltaAt ??= sw.elapsed;
        deltaCount++;
        replyBuffer.write(delta);
        onDelta?.call(delta);
      }
      sw.stop();
      final bool wasCancelled = cancelRequested();
      final String reply = replyBuffer.toString().trim();
      final BackendPerfContextData? perf = await engine
          .getPerformanceContext()
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
      final int completionTokens =
          usage?.completionTokens ??
          perf?.evalTokens ??
          DeepInferPlanner.estimateTokens(reply);
      final int promptTokens =
          usage?.promptTokens ?? perf?.promptEvalTokens ?? plan.promptTokens;
      final bool exactTokens = usage != null || perf != null;
      final Duration? engineDuration = usage?.duration;
      final Map<String, dynamic> requestMetrics = <String, dynamic>{
        'elapsed_ms': sw.elapsedMilliseconds,
        'first_delta_ms': firstDeltaAt?.inMicroseconds == null
            ? null
            : firstDeltaAt!.inMicroseconds / 1000,
        'delta_chunks': deltaCount,
        'prompt_tokens': promptTokens,
        'completion_tokens': completionTokens,
        'cached_prompt_tokens': usage?.cachedPromptTokens,
        'system_trimmed': prepared.systemTrimmed,
        'user_trimmed': prepared.userTrimmed,
        'token_source': usage != null
            ? 'engine_usage'
            : perf != null
            ? 'native_perf'
            : 'character_estimate',
        'engine_ttft_ms': usage?.timeToFirstToken?.inMicroseconds == null
            ? null
            : usage!.timeToFirstToken!.inMicroseconds / 1000,
        'engine_duration_ms': usage?.duration?.inMicroseconds == null
            ? null
            : usage!.duration!.inMicroseconds / 1000,
        'prompt_eval_ms': perf?.promptEvalMs,
        'prompt_eval_tokens': perf?.promptEvalTokens,
        'eval_ms': perf?.evalMs,
        'eval_tokens': perf?.evalTokens,
        'decode_ms': perf?.decodeMs,
        'generation_tokens_per_second': perf != null && perf.evalMs > 0
            ? perf.evalTokens * 1000 / perf.evalMs
            : (engineDuration != null && engineDuration.inMicroseconds > 0
                  ? completionTokens * 1e6 / engineDuration.inMicroseconds
                  : null),
        'prompt_tokens_per_second': perf != null && perf.promptEvalMs > 0
            ? perf.promptEvalTokens * 1000 / perf.promptEvalMs
            : null,
        'process_max_rss_bytes': ProcessInfo.maxRss,
        'process_current_rss_bytes': ProcessInfo.currentRss,
      };
      if (reply.isEmpty && !wasCancelled) {
        planner.record(
          promptTokens: promptTokens,
          completionTokens: 0,
          latency: sw.elapsed,
          requestMetrics: requestMetrics,
        );
        return LocalInferenceResult(
          ok: false,
          error: '模型未生成任何内容（权重可能不兼容或上下文不足）',
          modelPath: _loadedPath ?? '',
          metrics: planner.metrics(),
        );
      }
      planner.record(
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        latency: sw.elapsed,
        requestMetrics: requestMetrics,
      );
      return LocalInferenceResult(
        ok: true,
        text: reply,
        cancelled: wasCancelled,
        modelPath: _loadedPath ?? '',
        metrics: <String, dynamic>{
          'plan': plan.toJson(),
          ...requestMetrics,
          'cancelled': wasCancelled,
          'exact_tokens': exactTokens,
        },
      );
    } on Object catch (e) {
      sw.stop();
      if (cancelRequested()) {
        return LocalInferenceResult(
          ok: true,
          text: replyBuffer.toString().trim(),
          cancelled: true,
          modelPath: _loadedPath ?? '',
          metrics: <String, dynamic>{
            'elapsed_ms': sw.elapsedMilliseconds,
            'delta_chunks': deltaCount,
            'cancelled': true,
            'cancel_exception': '$e',
            'process_max_rss_bytes': ProcessInfo.maxRss,
          },
        );
      }
      _lastError = e.toString();
      return LocalInferenceResult(
        ok: false,
        text: replyBuffer.toString().trim(),
        error: '端侧推理失败：$e',
        modelPath: _loadedPath ?? '',
        metrics: <String, dynamic>{
          'elapsed_ms': sw.elapsedMilliseconds,
          'first_delta_ms': firstDeltaAt?.inMilliseconds,
          'delta_chunks': deltaCount,
          'process_max_rss_bytes': ProcessInfo.maxRss,
        },
      );
    } finally {
      if (identical(_generationDone, generationDone)) {
        _generating = false;
        _generationDone = null;
      }
      if (!generationDone.isCompleted) generationDone.complete();
    }
  }

  Future<LocalInferenceResult> generate(
    String modelPath,
    String text, {
    String system = PromptKit.defaultSystem,
    List<String> imagePaths = const <String>[],
    void Function(String delta)? onDelta,
  }) async {
    final int requestEpoch = _generationEpoch;
    final err = await load(modelPath);
    if (err != null) {
      return LocalInferenceResult(ok: false, error: err, modelPath: modelPath);
    }
    if (requestEpoch != _generationEpoch) {
      return LocalInferenceResult(
        ok: true,
        cancelled: true,
        modelPath: modelPath,
        metrics: <String, dynamic>{'cancelled': true, 'before_decode': true},
      );
    }
    return infer(
      text,
      system: system,
      imagePaths: imagePaths,
      onDelta: onDelta,
      requestEpoch: requestEpoch,
    );
  }

  Future<void> dispose() async {
    _loadEpoch++;
    await _releaseEngine();
  }

  Future<void> _releaseEngine() async {
    if (_generating) cancelGeneration();

    final Completer<void>? pending = _generationDone;
    if (pending != null && !pending.isCompleted) {
      await pending.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      );
    }
    final e = _engine;
    _engine = null;
    _loadedPath = null;
    _projectorPath = null;
    if (e != null) {
      try {
        await e.dispose();
      } on Object {}
    }
  }
}
