/// 端侧 GGUF 真推理服务（llama.cpp / llamadart）。
///
/// 把用户在「模型」页下载完成的 .gguf 权重真实加载进 llama.cpp 引擎，
/// 生成回复；不伪造任何 token。所有错误如实上抛，由调用方决定降级。
///
/// 参考：`flutter_agent_harness` 的 provider 契约（load → infer → dispose），
/// 实现：`llamadart 0.19.0`（Dart FFI + llama.cpp native assets）。
///
/// 推理加速（DeepInfer 思路，见 `deep_infer.dart`）：
///  * system 段逐字稳定 → 引擎的 prompt cache 有命中机会，减少重复预填充；
///  * 生成长度按 `context - prompt - 64` 预算，避免超出上下文被硬截断；
///  * 线程数按 CPU 核数设定（留一核给 UI），不再固定 4 线程。
/// 这里不做「假装已接受 N 个起草 token」的统计：Dart 端拿不到逐 token
/// 核对结果，投机解码的真实参数在 Python 后端（llama_cpp 起草模型）里生效。

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:llamadart/llamadart.dart';

import 'deep_infer.dart';
import 'gguf_probe.dart';
import 'prompt_kit.dart';
import 'store.dart';

/// 一次 GGUF 加载档位：从快到稳逐级降级，兼顾速度与移动端内存。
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

/// run_config.json 中与加载相关的配置子集（null = 未配置）。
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

/// 按估算 token 预算裁剪文本，避免按字符截断中文时超出上下文。
/// [keepTail] 用于最新对话/用户输入；系统指令保留开头。
String fitTextToTokenBudget(String text, int maxTokens, {bool keepTail = false}) {
  if (maxTokens <= 0 || text.isEmpty) return '';
  if (DeepInferPlanner.estimateTokens(text) <= maxTokens) return text;
  final int contentBudget = math.max(0, maxTokens - 12);
  int low = 0;
  int high = text.length;
  while (low < high) {
    final int mid = (low + high + 1) ~/ 2;
    final String slice = keepTail ? text.substring(text.length - mid) : text.substring(0, mid);
    final String candidate = keepTail ? '…[较早内容已裁剪]$slice' : '$slice…[后续内容已裁剪]';
    if (DeepInferPlanner.estimateTokens(candidate) <= contentBudget) {
      low = mid;
    } else {
      high = mid - 1;
    }
  }
  if (low == 0) return '';
  final String cut = keepTail ? text.substring(text.length - low) : text.substring(0, low);
  return keepTail ? '…[较早内容已裁剪]$cut' : '$cut…[后续内容已裁剪]';
}

/// 使用模型自身 tokenizer 的精确裁剪。中文在部分词表中会拆成多个字节 token，
/// 单靠字符估算可能低估数倍；[countTokens] 必须返回不含特殊 token 的数量。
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
    final String slice = keepTail ? text.substring(text.length - mid) : text.substring(0, mid);
    final String candidate = keepTail ? '…[较早内容已裁剪]$slice' : '$slice…[后续内容已裁剪]';
    if (await countTokens(candidate) <= maxTokens) {
      low = mid;
    } else {
      high = mid - 1;
    }
  }
  if (low == 0) return '';
  final String cut = keepTail ? text.substring(text.length - low) : text.substring(0, low);
  return keepTail ? '…[较早内容已裁剪]$cut' : '$cut…[后续内容已裁剪]';
}

/// 已按模型真实 tokenizer 裁剪、可直接发送给聊天模板的提示词。
typedef PreparedLocalPrompt = ({
  String system,
  String user,
  int promptTokenBudget,
  int responseReserve,
  bool systemTrimmed,
  bool userTrimmed,
});

/// 为聊天模板、特殊 token 和回复预留上下文。返回的 system/user 是唯一
/// 允许进入后续消息构造的文本，避免预算计算与实际请求使用两套变量。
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
  // 128 ctx 的 fallback 不能机械预留 96 token；模板开销随小上下文收缩。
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
    final String history = system.substring(
      historyAt + historyMarker.length,
    );
    final int markerTokens = await countTokens(historyMarker);
    final int historyContentBudget = math.max(0, systemBudget - markerTokens);
    final String safeCore = await fitTextToExactTokenBudget(
      core,
      historyContentBudget ~/ 2,
      countTokens,
    );
    final int coreTokens = await countTokens(safeCore);
    final int historyBudget = math.max(
      0,
      historyContentBudget - coreTokens,
    );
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

/// 构造真正交给引擎的消息；调用方必须传入已完成预算裁剪的文本。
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
          for (final String path in imagePaths)
            LlamaImageContent(path: path),
        ],
      ),
  ];
}

/// 一次端侧推理的结果。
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

  /// 用户主动停止：保留已生成文本，不按引擎故障处理。
  final bool cancelled;

  /// 本次推理的真实耗时/Token 记账（来自 [DeepInferPlanner.record]）。
  final Map<String, dynamic> metrics;
}

/// 单例端侧推理引擎：复用已加载的模型，避免每次消息都重新加载权重。
class LocalInference {
  LocalInference._();

  static final LocalInference instance = LocalInference._();

  /// 端侧推理规划器（稳定前缀 / 预算 / 线程 / 起草长度）。
  /// 加载时按 run_config.json 重建，保证生成长度预算与真实上下文一致。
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

  /// 中止当前原生生成。llamadart 会取消 isolate 内的请求；调用后仍需
  /// 等待 infer 返回，不能在旧流尚未退出时立刻启动下一轮生成。
  void cancelGeneration() {
    _generationEpoch++;
    _engine?.cancelGeneration();
  }

  /// 当前模型是否已挂载 mmproj 多模态投影器（视觉/音频输入）。
  bool get hasProjector => _projectorPath != null;

  /// 累计推理指标与最近一次加载/请求的真实资源读数。
  Map<String, dynamic> get metrics => <String, dynamic>{
    ...planner.metrics(),
    if (_lastLoadMs != null) 'last_load_ms': _lastLoadMs,
    if (_lastLoadProfile != null) 'last_load_profile': _lastLoadProfile,
    'process_max_rss_bytes': ProcessInfo.maxRss,
    'process_current_rss_bytes': ProcessInfo.currentRss,
  };

  /// 加载（或复用）真实 GGUF 权重。文件不存在 / 加载失败如实返回原因。
  ///
  /// 稳定性策略（针对移动端真实加载失败的根因）：
  ///  1. 加载前先做 GGUF 魔数校验：下载中断/HTML 错误页会在文件头留下非 GGUF
  ///     内容，此时直接给出「文件损坏」结论，不让 llama.cpp 吐一堆 diagnostics。
  ///  2. 分级降级加载：GPU(大 batch) → CPU(中 batch) → CPU(小 batch + 小上下文)。
  ///     5GB 级模型在低内存手机上用 batchSize=512 会因计算缓冲不足而 OOM；
  ///     逐级收紧内存占用，尽可能把大模型真正加载起来。
  ///  3. 失败信息去重、去噪：过滤底层 diagnostics，输出可读的一句话原因。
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
    // 1) 文件头、GGUF 元数据、主/辅角色和分片完整性预检。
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
      // 读取「运行」页保存的参数；缺失字段沿用既有默认值。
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
        // llama.cpp 拒绝非 F16 KV 搭配关闭的 Flash Attention。
        flash = FlashAttention.enabled;
      }
      final source = LlamaModel(ModelSource.path(modelPath));
      // 2) 三级加载档位：从快到稳。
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
        // 6GB 级权重在 12–16GB 手机上最后再试一次极小计算缓冲，
        // 避免 CPU 后端因 batch/上下文缓冲直接 OOM。
        _LoadProfile(
          gpuLayers: 0,
          batchSize: 32,
          contextSize: ctx < 512 ? ctx : 512,
          threads: threads < 2 ? threads : 2,
          timeout: 180,
        ),
        // 最后兜底：极小上下文 + 单线程，把计算缓冲压到最低，
        // 让尽可能大的权重也能在手机上真正加载并推理。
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
              // 第一档显式要 Vulkan；模块缺失时 llamadart 会回落 CPU，
              // 后面的纯 CPU 档位继续兜底。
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
          // 兜底 profile 可能降低 ctx/线程；生成预算必须以实际加载值为准。
          planner = DeepInferPlanner(contextSize: p.contextSize, threads: p.threads);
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
            } on Object {
              // 加载成功但投影器初始化失败时不能遗留引擎 isolate。
            }
          }
          if (identical(_engine, engine)) {
            _engine = null;
            _loadedPath = null;
            // 本次加载在投影器挂载前已写入加载读数：失败时一并清零，
            // 否则 metrics 会把一次失败加载当作最近一次加载指标上报。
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
      // 某些 CPU/旧驱动不支持 Flash Attention 或量化 KV；最后一轮退回
      // F16 KV + 关闭 Flash Attention，避免参数组合把可加载的权重挡在门外。
      if (flash != FlashAttention.disabled || kv != KvCacheType.f16) {
        for (final _LoadProfile p in profiles.where(
          (_LoadProfile p) => p.gpuLayers == 0,
        )) {
          if (await tryProfile(p, FlashAttention.disabled, KvCacheType.f16)) {
            return null;
          }
        }
      }
      // 3) 所有档位都失败：输出精简、可读、无重复的原因。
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

  /// 读取「运行」页写入的 run_config.json（缺失/损坏时返回空配置）。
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

  /// 同一目录下的 mmproj*.gguf 自动挂载为多模态投影器。
  /// 没有投影器时保持纯文本，不影响正常对话。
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
      // 投影器不兼容时退回文本推理，由调用方按 hasProjector 判断能否收图。
      _projectorPath = null;
    }
  }

  /// 分片模型的权重总量必须累加所有分片，不能只用第一片大小。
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

  /// 设备/沙箱可见总内存；读取失败返回 null，不做猜测。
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
    } on Object {
      // 未知内存时仍交给 mmap/引擎尝试，不伪造限制。
    }
    return null;
  }

  /// 把 llamadart 的底层异常转成一句话可读原因：去掉 diagnostics 噪声、
  /// 提取根因关键字，避免把整段 `{moduleDir=null,...}` 抛给用户。
  String _friendlyLoadError(Object? e, int size) {
    _engine = null;
    _loadedPath = null;
    final raw = e?.toString() ?? '未知错误';
    final mb = (size / (1024 * 1024)).toStringAsFixed(0);
    final lower = raw.toLowerCase();
    // 从 diagnostics / 异常文本里提取真正的根因信号。不要只凭
    // registeredBackends=[CPU,Vulkan] 或“模型名很大”猜测内存不足。
    String cause;
    String advice = '请核对主模型文件、完整分片和运行时版本后重试';
    if (lower.contains('unknown architecture') ||
        lower.contains('unknown model architecture') ||
        lower.contains('unsupported architecture') ||
        lower.contains('model architecture') && lower.contains('not supported')) {
      cause = '当前内置 llama.cpp 运行时不认识该模型架构';
      advice = '请更新 App/推理运行时，或改用当前版本支持的 GGUF；'
          '降低 batch/上下文不能解决架构不兼容';
    } else if (lower.contains('out of memory') ||
        lower.contains('bad_alloc') ||
        lower.contains('failed to allocate') ||
        lower.contains('ggml_allocr') && lower.contains('failed') ||
        lower.contains('memory') && lower.contains('alloc')) {
      cause = '内存不足，模型权重或计算缓冲无法分配';
      advice = '请换更小量化/更少参数的主模型；已尝试降低 batch 与上下文，'
          '但这些设置不能消除权重本身的内存占用';
    } else if (lower.contains('invalid magic') ||
        lower.contains('invalid model') ||
        lower.contains('failed to load model') ||
        lower.contains('tensor') && lower.contains('not found')) {
      cause = '权重结构无法加载，可能是文件截断、分片缺失或版本不兼容';
      advice = '请重新下载完整主模型并核对文件大小/SHA-256；'
          'MTP、mmproj 和中间分片不能单独运行';
    } else if (lower.contains('failed to open') ||
        lower.contains('no such file') ||
        lower.contains('cannot open')) {
      cause = '无法读取权重文件或其关联分片';
      advice = '请确认文件仍在原目录、存储权限正常，且全部分片位于同一目录';
    } else {
      cause = '底层加载失败';
    }
    // 去掉 diagnostics 大括号内容，只留 llama.cpp 真正的一行错误，避免噪声。
    final diagStart = raw.indexOf('(diagnostics=');
    final brief = (diagStart > 0 ? raw.substring(0, diagStart) : raw).trim();
    final gb = (size / (1024 * 1024 * 1024)).toStringAsFixed(2);
    return '加载 GGUF 失败（${gb}GB / ${mb}MB）：$cause。$brief'
        '。已自动尝试降低 batch、上下文及关闭 Flash Attention。$advice；'
        '也可在训练设置里配置 OpenAI 兼容 API';
  }

  /// 真实推理：逐块发出引擎增量，同时返回完整回复与真实 usage/性能数据。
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
      return const LocalInferenceResult(ok: false, error: '已有一轮本地生成正在进行，请先停止并等待结束');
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
      // 聊天模板、特殊 token 和多轮角色标记没有全部进入字符估算。预算结果
      // 必须同时用于 plan 和实际 messages，不能只裁剪统计而仍发送原文。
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
      final BackendPerfContextData? perf = await engine.getPerformanceContext().timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
      final int completionTokens =
          usage?.completionTokens ?? perf?.evalTokens ?? DeepInferPlanner.estimateTokens(reply);
      final int promptTokens = usage?.promptTokens ?? perf?.promptEvalTokens ?? plan.promptTokens;
      final bool exactTokens = usage != null || perf != null;
      final Duration? engineDuration = usage?.duration;
      final Map<String, dynamic> requestMetrics = <String, dynamic>{
        'elapsed_ms': sw.elapsedMilliseconds,
        'first_delta_ms': firstDeltaAt?.inMicroseconds == null ? null : firstDeltaAt!.inMicroseconds / 1000,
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
        'engine_duration_ms': usage?.duration?.inMicroseconds == null ? null : usage!.duration!.inMicroseconds / 1000,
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

  /// 加载并推理一步到位（供 _chat / IM 网桥直接调用）。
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
    // 没有活动生成时不能推进 generationEpoch：load() 内部也会调用这里，
    // 否则 generate() 在冷启动加载后会把自己误判为已取消。
    if (_generating) cancelGeneration();
    // 不与尚未退出的 isolate 生成流并发 dispose；先等 infer 的 finally
    // 完成。取消信号已发出，正常会在数百毫秒内返回。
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
      } on Object {
        // 释放失败无需上报。
      }
    }
  }
}
