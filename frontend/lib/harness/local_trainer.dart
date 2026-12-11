/// 内置沙箱中的真实本地神经网络训练。
///
/// 只调用已安装的 llama.cpp `llama-finetune`，不生成伪权重，也不把
/// JSON 知识蒸馏包或适配核描述文件说成 GGUF 模型。当前 llama.cpp
/// 版本执行全参数 SFT 并保存完整 GGUF；旧版独立 LoRA 写出接口已移除，
/// 因此这里如实使用 `sft` 这一训练类型。
library;

import 'dart:io';

import 'package:tangram/harness/gguf_probe.dart';
import 'package:tangram/harness/proot_sandbox.dart';
import 'package:tangram/harness/store.dart';

class LocalTrainer {
  LocalTrainer({required this.store, required this.sandbox});

  final HarnessStore store;
  final ProotSandbox sandbox;

  static const String binaryPath = '/workspace/tools/llama-finetune';
  static const String tokenizerBinaryPath = '/workspace/tools/llama-tokenize';
  static const String libraryPath = '/workspace/tools/lib';
  static const String dataMount = '/mnt/tga-data';

  /// 与性能基线实测相同的 llama.cpp 提交；升级必须重新跑训练/推理回归。
  static const String llamaCppCommit =
      '2ed8d0971bdc7b488dd58d21fd6ce1a0dc2b5737';

  /// 编译参数/运行时布局修订。即使上游 commit 未变，只要产物不再兼容
  /// 当前沙箱（例如 GGML_NATIVE 产生 SIGILL），也必须使旧安装失效。
  static const String toolchainRevision = 'cpu-dispatch-r1';

  static String _q(String value) => "'${value.replaceAll("'", "'\\''")}'";

  /// 首次使用时在沙箱内真实编译 llama.cpp。所有路径均为固定常量，
  /// 下载地址只来自固定 commit；失败保留包管理器/编译器原始输出。
  static String buildInstallCommand({int jobs = 1}) {
    const String archive =
        'https://github.com/ggml-org/llama.cpp/archive/$llamaCppCommit.tar.gz';
    final List<String> urls = <String>[
      // 2026-12 实测 codeload 约 5.8 MiB/s；ghproxy 首字节/持续传输均不稳定。
      // 快源优先，代理只作网络受限时的兜底，避免初始化无谓等待。
      'https://codeload.github.com/ggml-org/llama.cpp/tar.gz/$llamaCppCommit',
      archive,
      'https://ghproxy.net/$archive',
    ];
    final String source = '/workspace/llama-src-$llamaCppCommit';
    final String build = '$source/build-tga';
    final String archivePath = '/workspace/cache/llama-$llamaCppCommit.tar.gz';
    final int parallel = jobs.clamp(1, 4);
    return '''
set -e
export DEBIAN_FRONTEND=noninteractive
if ! command -v cmake >/dev/null 2>&1 || ! command -v ninja >/dev/null 2>&1 || ! command -v c++ >/dev/null 2>&1; then
  if command -v apk >/dev/null 2>&1; then
    mkdir -p /workspace/cache/apk
    # --cache-dir 本身只保留索引；cache download 才持久化依赖 .apk。
    # rootfs 重建后可复用同版本包，避免每次重新下载完整工具链。
    apk update --cache-dir /workspace/cache/apk || true
    apk cache download --cache-dir /workspace/cache/apk build-base cmake ninja git curl ca-certificates ccache linux-headers tar gzip || true
    apk add --cache-dir /workspace/cache/apk build-base cmake ninja git curl ca-certificates ccache linux-headers tar gzip
  else
    apt-get update
    apt-get install -y --no-install-recommends build-essential cmake ninja-build git curl ca-certificates ccache tar gzip
  fi
fi
# ccache 持久化到 /workspace/cache，rootfs 重建后仍可复用编译产物。
# 旧工具链若没有 ccache，下面的条件判断保证构建路径与原来一致。
TGA_CCACHE_ARGS=""
if command -v ccache >/dev/null 2>&1; then
  export CCACHE_DIR=/workspace/cache/ccache
  export CCACHE_BASEDIR=/workspace
  export CCACHE_COMPILERCHECK=content
  export CCACHE_SLOPPINESS=time_macros,include_file_mtime,include_file_ctime
  mkdir -p "\$CCACHE_DIR"
  ccache --max-size=2G >/dev/null 2>&1 || true
  TGA_CCACHE_ARGS="-DCMAKE_C_COMPILER_LAUNCHER=ccache -DCMAKE_CXX_COMPILER_LAUNCHER=ccache"
fi
mkdir -p /workspace/cache /workspace/tools/lib
if [ ! -f ${_q(source)}/CMakeLists.txt ]; then
  if [ ! -s ${_q(archivePath)} ] || ! gzip -t ${_q(archivePath)} >/dev/null 2>&1; then
    rm -f ${_q(archivePath)}
    for url in ${urls.map(_q).join(' ')}; do
      echo "下载 llama.cpp: \$url"
      if curl -fL --connect-timeout 15 --retry 1 "\$url" -o ${_q(archivePath)}.tmp; then
        if gzip -t ${_q(archivePath)}.tmp >/dev/null 2>&1; then
          mv ${_q(archivePath)}.tmp ${_q(archivePath)}
          break
        fi
      fi
      rm -f ${_q(archivePath)}.tmp
    done
  fi
  gzip -t ${_q(archivePath)}
  rm -rf ${_q(source)}
  mkdir -p ${_q(source)}
  tar -xzf ${_q(archivePath)} -C ${_q(source)} --strip-components=1
fi
cmake -S ${_q(source)} -B ${_q(build)} -G Ninja \\
  -DCMAKE_BUILD_TYPE=Release \\
  -DBUILD_SHARED_LIBS=ON \\
  -DLLAMA_BUILD_TESTS=OFF \\
  -DLLAMA_BUILD_EXAMPLES=ON \\
  -DLLAMA_BUILD_SERVER=OFF \\
  -DLLAMA_BUILD_APP=OFF \\
  -DLLAMA_BUILD_UI=OFF \\
  -DLLAMA_CURL=OFF \\
  -DGGML_NATIVE=OFF \\
  -DGGML_BACKEND_DL=ON \\
  -DGGML_CPU_ALL_VARIANTS=ON \\
  -DGGML_OPENMP=OFF \\
  \$TGA_CCACHE_ARGS
cmake --build ${_q(build)} --target llama-finetune llama-completion llama-bench llama-tokenize -j $parallel
cp -f ${_q(build)}/bin/llama-finetune ${_q(build)}/bin/llama-completion ${_q(build)}/bin/llama-bench ${_q(build)}/bin/llama-tokenize /workspace/tools/
cp -a ${_q(build)}/bin/*.so* /workspace/tools/lib/ 2>/dev/null || true
# 后端动态库必须随工具一起更新；空目录会导致 GGML_BACKEND_DL 下无 CPU 后端。
backend_found=0
for backend in ${_q(build)}/bin/libggml-cpu-*.so; do
  [ -e "\$backend" ] || continue
  backend_found=1
  # 上游默认只从可执行文件目录和 cwd 搜索 backend，LD_LIBRARY_PATH/lib 不够。
  cp -a "\$backend" /workspace/tools/
  cp -a "\$backend" /workspace/tools/lib/
done
[ "\$backend_found" = 1 ]
printf '%s\\n' ${_q('$llamaCppCommit $toolchainRevision')} > /workspace/tools/BUILD_INFO
LD_LIBRARY_PATH=$libraryPath:\$LD_LIBRARY_PATH /workspace/tools/llama-finetune --help 2>&1 | grep -q -- '--model'
echo TGA_TRAINER_READY
''';
  }

  /// 可测试的命令构造。路径由调用方校验并 quote，禁止 shell 注入。
  static String buildCommand({
    required String model,
    required String corpus,
    required String output,
    required int threads,
    required int contextSize,
    required int batchSize,
    required int epochs,
    required double learningRate,
  }) {
    String q(String value) => "'${value.replaceAll("'", "'\\''")}'";
    return <String>[
      'export LD_LIBRARY_PATH=${q(libraryPath)}:\${LD_LIBRARY_PATH:-};',
      q(binaryPath),
      '--model',
      q(model),
      '--file',
      q(corpus),
      '--output-file',
      q(output),
      '--threads',
      '$threads',
      '--threads-batch',
      '$threads',
      '--ctx-size',
      '$contextSize',
      '--batch-size',
      '$batchSize',
      '--ubatch-size',
      '$batchSize',
      '--epochs',
      '$epochs',
      '--learning-rate',
      learningRate.toString(),
      '--val-split',
      '0',
    ].join(' ');
  }

  /// llama.cpp 先把 n_ctx 对齐到 256，再以 n_ctx/2 为步长切分。
  /// ndata=(tokens-n_ctx-1)/(n_ctx/2)，至少为 1 才不会因负数断言崩溃。
  static int minimumTokenCount(int contextSize) {
    final int aligned = ((contextSize.clamp(1, 2048) + 255) ~/ 256) * 256;
    return aligned + aligned ~/ 2 + 1;
  }

  static int? parseTokenCount(String text) {
    final RegExpMatch? match = RegExp(
      r'Total number of tokens:\s*([0-9]+)',
      caseSensitive: false,
    ).firstMatch(text);
    return match == null ? null : int.tryParse(match.group(1) ?? '');
  }

  static String tokenizerCommand({
    required String model,
    required String corpus,
  }) {
    return <String>[
      'export LD_LIBRARY_PATH=${_q(libraryPath)}:\${LD_LIBRARY_PATH:-};',
      _q(tokenizerBinaryPath),
      '--model',
      _q(model),
      '--file',
      _q(corpus),
      '--show-count',
    ].join(' ');
  }

  static Map<String, dynamic> parseLog(String text) {
    final List<double> losses = <double>[];
    final RegExp lossPattern = RegExp(
      r'(?:loss=|loss\s*[:=]\s*)([0-9]+(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?)',
      caseSensitive: false,
    );
    for (final Match m in lossPattern.allMatches(text)) {
      final double? value = double.tryParse(m.group(1) ?? '');
      if (value != null && value.isFinite && value >= 0) losses.add(value);
    }
    final RegExp rssPattern = RegExp(
      r'(?:maximum resident set size|maxrss|peak rss)[^0-9]{0,20}([0-9]+)',
      caseSensitive: false,
    );
    final Match? rss = rssPattern.firstMatch(text);
    return <String, dynamic>{
      'losses': losses,
      'final_loss': losses.isEmpty ? null : losses.last,
      'peak_rss_kib': rss == null ? null : int.tryParse(rss.group(1) ?? ''),
    };
  }

  Future<Map<String, dynamic>> run({
    required String modelPath,
    required String corpusPath,
    int epochs = 1,
    int contextSize = 128,
    int batchSize = 16,
    double learningRate = 0.0001,
    int timeoutSeconds = 900,
    int installTimeoutSeconds = 1800,
    bool activate = false,
  }) async {
    final File model = File(modelPath);
    final File corpus = File(corpusPath);
    if (!model.existsSync()) return _failure('基底模型不存在：$modelPath');
    if (!corpus.existsSync() || await corpus.length() == 0) {
      return _failure('训练语料不存在或为空：$corpusPath');
    }
    final String? magicError = await checkGgufMagicFile(model);
    if (magicError != null) return _failure(magicError);
    if (!learningRate.isFinite || learningRate <= 0 || learningRate > 0.1) {
      return _failure('学习率必须在 (0, 0.1] 范围内；未启动训练');
    }

    // 训练这一次命令额外挂载整个 harness 数据根到 /mnt/tga-data；
    // 普通 shell 仍只看到 sandbox/，不扩大日常执行的可见范围。
    // 路径校验先于工具链安装，非法外部路径不会触发下载或编译。
    late final String dataRoot;
    late final String guestModel;
    late final String guestCorpus;
    late final String outputGuest;
    late final String outputHost;
    try {
      dataRoot = Directory(store.root.path).resolveSymbolicLinksSync();
      String canonicalPath(String hostPath) {
        final File file = File(hostPath).absolute;
        if (file.existsSync()) return file.resolveSymbolicLinksSync();
        return '${file.parent.resolveSymbolicLinksSync()}/'
            '${file.uri.pathSegments.last}';
      }

      String guestPath(String hostPath) {
        final String path = canonicalPath(hostPath);
        if (path == dataRoot || !path.startsWith('$dataRoot/')) {
          throw const FormatException('训练文件必须位于应用数据目录内');
        }
        return '$dataMount/${path.substring(dataRoot.length + 1)}';
      }

      guestModel = guestPath(model.path);
      guestCorpus = guestPath(corpus.path);
      final Directory modelsDir = store.sub('models');
      if (!modelsDir.existsSync()) modelsDir.createSync(recursive: true);
      final String stamp = DateTime.now()
          .toUtc()
          .millisecondsSinceEpoch
          .toString();
      outputHost = '${modelsDir.path}/sft-$stamp.gguf';
      outputGuest = guestPath(outputHost);
    } on Object catch (e) {
      return _failure('训练文件路径不安全或不可访问：$e');
    }
    int installMs = 0;
    if (!ProotSandbox.trainerInstalledFor(store)) {
      final Stopwatch installWatch = Stopwatch()..start();
      final Map<String, dynamic> installed = await sandbox.ensureTrainer(
        timeoutSeconds: installTimeoutSeconds,
      );
      installWatch.stop();
      installMs = installWatch.elapsedMilliseconds;
      if (installed['ok'] != true || !ProotSandbox.trainerInstalledFor(store)) {
        return <String, dynamic>{
          ..._failure('沙箱训练器准备失败，未开始训练'),
          'install': installed,
          'install_elapsed_ms': installMs,
        };
      }
    }

    final int threads =
        int.tryParse(
          ProotSandbox.trainingThreads(
            Platform.environment,
            Platform.numberOfProcessors,
          ),
        ) ??
        1;
    final int effectiveContext = contextSize.clamp(64, 2048);
    final int effectiveBatch = batchSize.clamp(1, 128);
    if (File(
      '${store.sub('sandbox').path}/tools/llama-tokenize',
    ).existsSync()) {
      final Map<String, dynamic>? countResult = await sandbox.run(
        tokenizerCommand(model: guestModel, corpus: guestCorpus),
        '.',
        timeout: const Duration(seconds: 120),
        extraBinds: <String>['$dataRoot:$dataMount'],
      );
      final String countText =
          '${countResult?['stdout'] ?? ''}\n${countResult?['stderr'] ?? ''}';
      final int? tokens = parseTokenCount(countText);
      final int minimum = minimumTokenCount(effectiveContext);
      if (countResult == null ||
          countResult['exit_code'] != 0 ||
          tokens == null) {
        return <String, dynamic>{
          ..._failure('训练语料 token 计数失败，未启动训练'),
          'stderr': _tail(countText),
        };
      }
      if (tokens < minimum) {
        return <String, dynamic>{
          ..._failure(
            '训练语料过短：当前 $tokens tokens，至少需要 $minimum tokens '
            '才能形成一个 $effectiveContext 上下文训练块；请继续积累真实问答',
          ),
          'tokens': tokens,
          'minimum_tokens': minimum,
        };
      }
    }

    final String command = buildCommand(
      model: guestModel,
      corpus: guestCorpus,
      output: outputGuest,
      threads: threads,
      contextSize: effectiveContext,
      batchSize: effectiveBatch,
      epochs: epochs.clamp(1, 10),
      learningRate: learningRate,
    );

    final Stopwatch watch = Stopwatch()..start();
    final Map<String, dynamic>? result = await sandbox.run(
      command,
      '.',
      timeout: Duration(seconds: timeoutSeconds.clamp(30, 3600)),
      extraBinds: <String>['$dataRoot:$dataMount'],
    );
    watch.stop();
    if (result == null) {
      return _failure('内置沙箱不可用，请先完成 Linux 用户态安装');
    }
    final String stdout = (result['stdout'] ?? '').toString();
    final String stderr = (result['stderr'] ?? result['error'] ?? '')
        .toString();
    final int exitCode =
        (result['exit_code'] ?? result['exitCode'] ?? -1) as int;
    // run() 为兼容旧调用把 stderr 合并进 stdout；单独再拼 stderr 会让
    // 同一行 loss 被记录两次。优先使用独立 stderr，为空时才用合并输出。
    final String logText = stderr.isNotEmpty ? stderr : stdout;
    final Map<String, dynamic> parsed = parseLog(logText);
    final Map<String, dynamic>? resources = result['resources'] is Map
        ? Map<String, dynamic>.from(result['resources'] as Map)
        : null;
    final int? sampledRss = resources?['peak_rss_kib'] is int &&
            (resources!['peak_rss_kib'] as int) > 0
        ? resources['peak_rss_kib'] as int
        : null;
    final File output = File(outputHost);
    final bool hasOutput =
        output.existsSync() && await output.length() >= 32 * 1024;
    String? outputMagicError;
    if (hasOutput) outputMagicError = await checkGgufMagicFile(output);
    if (exitCode != 0 || !hasOutput || outputMagicError != null) {
      if (output.existsSync()) {
        try {
          await output.delete();
        } on Object {
          // 保留损坏文件也不会激活；清理失败不掩盖原始训练错误。
        }
      }
      return <String, dynamic>{
        'ok': false,
        'error': exitCode != 0
            ? '训练进程退出码 $exitCode；未切换模型'
            : '训练未生成完整 GGUF，已拒绝激活',
        'stdout': _tail(stdout),
        'stderr': _tail(stderr),
        'elapsed_ms': watch.elapsedMilliseconds,
        if (sampledRss != null) 'sampled_peak_rss_kib': sampledRss,
        'timed_out': result['timed_out'] == true,
        ...parsed,
      };
    }

    // 上游日志的 maxrss（若存在）优先；否则明确标记 /proc 进程树采样值。
    final int? exactRss = parsed['peak_rss_kib'] as int?;
    final Map<String, dynamic> report = <String, dynamic>{
      'ok': true,
      'training_type': 'full_parameter_sft',
      'backend': 'llama.cpp',
      'model_path': outputHost,
      'model_name': output.uri.pathSegments.last,
      'base_model': modelPath,
      'corpus_path': corpusPath,
      'epochs': epochs.clamp(1, 10),
      'context_size': effectiveContext,
      'batch_size': effectiveBatch,
      'learning_rate': learningRate,
      'threads': threads,
      'elapsed_ms': watch.elapsedMilliseconds,
      'install_elapsed_ms': installMs,
      'output_bytes': await output.length(),
      'activated': false,
      if (sampledRss != null) 'sampled_peak_rss_kib': sampledRss,
      'rss_source': exactRss != null
          ? 'llama.cpp_log'
          : (sampledRss != null ? 'proc_tree_sampled' : 'unavailable'),
      ...parsed,
    };
    await store.writeJson('training/last_run.json', <String, dynamic>{
      ...report,
      'stdout': _tail(stdout),
      'stderr': _tail(stderr),
    });
    if (activate) {
      // 激活由 EmbeddedBackend.model_route 统一完成，避免两处写选择状态。
      report['activate_requested'] = true;
    }
    return report;
  }

  /// 激活成功后只回写路径完全一致的最近训练报告，避免误标其他权重。
  Future<bool> markActivated({required String modelPath, required String selectedId}) async {
    if (!await store.file('training/last_run.json').exists()) return false;
    final Map<String, dynamic> report = await store.readJson('training/last_run.json');
    if (report['ok'] != true || report['model_path'] != modelPath) return false;
    await store.writeJson('training/last_run.json', <String, dynamic>{
      ...report,
      'activated': true,
      'activated_at': DateTime.now().toUtc().toIso8601String(),
      'selected_id': selectedId,
    });
    return true;
  }

  static String _tail(String text) {
    final String trimmed = text.trim();
    return trimmed.length <= 12000
        ? trimmed
        : trimmed.substring(trimmed.length - 12000);
  }

  static Map<String, dynamic> _failure(String message) => <String, dynamic>{
    'ok': false,
    'error': message,
  };
}

/// 将对话样本写成 llama.cpp 可训练的纯文本。样本只来自用户提供的真实
/// 语料；每条之间加空行，不注入虚构的 assistant 回复。
Future<File> writeTrainingCorpus(
  HarnessStore store,
  List<Map<String, dynamic>> samples,
) async {
  final Directory dir = store.sub('training');
  if (!await dir.exists()) await dir.create(recursive: true);
  final File file = File(
    '${dir.path}/corpus_${DateTime.now().toUtc().millisecondsSinceEpoch}.txt',
  );
  final StringBuffer buffer = StringBuffer();
  int accepted = 0;
  for (final Map<String, dynamic> sample in samples) {
    final String prompt = (sample['prompt'] ?? sample['input'] ?? '')
        .toString()
        .trim();
    final String completion = (sample['completion'] ?? sample['output'] ?? '')
        .toString()
        .trim();
    if (prompt.isEmpty || completion.isEmpty) continue;
    buffer.writeln('### Instruction:');
    buffer.writeln(prompt);
    buffer.writeln('### Response:');
    buffer.writeln(completion);
    buffer.writeln();
    accepted++;
  }
  if (accepted < 1) {
    throw const FormatException('没有可用于训练的真实问答样本');
  }
  await file.writeAsString(buffer.toString());
  return file;
}
