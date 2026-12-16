library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:tangram/harness/gguf_probe.dart';
import 'package:tangram/harness/proot_sandbox.dart';
import 'package:tangram/harness/store.dart';

class LocalTrainer {
  LocalTrainer({
    required this.store,
    required this.sandbox,
    Future<Map<String, dynamic>?> Function(
      String command,
      Duration timeout,
      List<String> extraBinds,
    )?
    commandRunner,
    Future<String?> Function(File model)? modelValidator,
  }) : _commandRunner = commandRunner,
       _modelValidator = modelValidator ?? validateMainGguf;

  final HarnessStore store;
  final ProotSandbox sandbox;
  final Future<Map<String, dynamic>?> Function(
    String command,
    Duration timeout,
    List<String> extraBinds,
  )?
  _commandRunner;
  final Future<String?> Function(File model) _modelValidator;

  Future<Map<String, dynamic>?> _runCommand(
    String command, {
    required Duration timeout,
    List<String> extraBinds = const <String>[],
  }) {
    final runner = _commandRunner;
    if (runner != null) return runner(command, timeout, extraBinds);
    return sandbox.run(command, '.', timeout: timeout, extraBinds: extraBinds);
  }

  static const String binaryPath = '/workspace/tools/llama-finetune';
  static const String tokenizerBinaryPath = '/workspace/tools/llama-tokenize';
  static const String libraryPath = '/workspace/tools/lib';
  static const String dataMount = '/mnt/tga-data';

  static const String llamaCppCommit =
      '2ed8d0971bdc7b488dd58d21fd6ce1a0dc2b5737';

  static const String toolchainRevision = 'cpu-dispatch-r1';
  static const String tokenCountCacheVersion = 'token-count-v1';
  static const int tokenCountCacheMaxEntries = 32;

  static String _q(String value) => "'${value.replaceAll("'", "'\\''")}'";

  static String fileSignature(FileStat stat) =>
      '${stat.size}:${stat.modified.microsecondsSinceEpoch}';

  static String tokenCountCacheKey({
    required String corpusSha256,
    required String modelSignature,
    required String tokenizerSignature,
  }) {
    final String canonical = jsonEncode(<String, String>{
      'cache': tokenCountCacheVersion,
      'corpus_sha256': corpusSha256,
      'model': modelSignature,
      'tokenizer': tokenizerSignature,
      'toolchain': '$llamaCppCommit/$toolchainRevision',
    });
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  static bool tokenCountCacheEnabled(Map<String, String> env) =>
      env['TANGRAM_TRAIN_TOKEN_CACHE']?.trim() != '0';

  static String buildInstallCommand({int jobs = 1}) {
    const String archive =
        'https://github.com/ggml-org/llama.cpp/archive/$llamaCppCommit.tar.gz';
    final List<String> urls = <String>[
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
    bool tokenCountOnly = false,
  }) async {
    final File model = File(modelPath);
    final File corpus = File(corpusPath);
    if (!model.existsSync()) return _failure('基底模型不存在：$modelPath');
    if (!corpus.existsSync() || await corpus.length() == 0) {
      return _failure('训练语料不存在或为空：$corpusPath');
    }
    if (!learningRate.isFinite || learningRate <= 0 || learningRate > 0.1) {
      return _failure('学习率必须在 (0, 0.1] 范围内；未启动训练');
    }
    final String? probeError = await _modelValidator(model);
    if (probeError != null) return _failure(probeError);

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
    if (!tokenCountOnly && !ProotSandbox.trainerInstalledFor(store)) {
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
            availableCores: ProotSandbox.availableCpuCount(),
          ),
        ) ??
        1;
    final int effectiveContext = contextSize.clamp(64, 2048);
    final int effectiveBatch = batchSize.clamp(1, 128);
    int tokenCountMs = 0;
    int? tokenCount;
    bool tokenCountCacheHit = false;
    String tokenCountSource = 'tokenizer_unavailable';
    String? corpusSha256;
    final File tokenizer = File(
      '${store.sub('sandbox').path}/tools/llama-tokenize',
    );
    if (tokenizer.existsSync()) {
      final Stopwatch countWatch = Stopwatch()..start();
      final String modelSignature;
      try {
        modelSignature = '${model.path}:${fileSignature(model.statSync())}';
      } on FileSystemException catch (e) {
        return _failure('无法读取基底模型：$e');
      }
      int? tokens;
      bool countSucceeded = false;
      String? cacheKey;
      if (tokenCountCacheEnabled(Platform.environment)) {
        tokenCountSource = 'tokenizer';
        try {
          corpusSha256 = (await sha256.bind(corpus.openRead()).first)
              .toString();
          cacheKey = tokenCountCacheKey(
            corpusSha256: corpusSha256,
            modelSignature: modelSignature,
            tokenizerSignature: fileSignature(tokenizer.statSync()),
          );
        } on Object {
          cacheKey = null;
          corpusSha256 = null;
        }
        if (cacheKey != null) {
          try {
            final Map<String, dynamic> cached = await store.readJson(
              'training/token-counts/$cacheKey.json',
            );
            final dynamic cachedTokens = cached['tokens'];
            if (cached['cache_version'] == tokenCountCacheVersion &&
                cached['key'] == cacheKey &&
                cached['corpus_sha256'] == corpusSha256 &&
                cached['model_signature'] == modelSignature &&
                cachedTokens is int &&
                cachedTokens > 0) {
              tokens = cachedTokens;
              tokenCountCacheHit = true;
              tokenCountSource = 'content_cache';
            }
          } on Object {
            // 损坏/不可读索引只触发真实计数，cacheKey 仍用于成功后修复。
            tokens = null;
          }
        }
      } else {
        tokenCountSource = 'tokenizer_disabled';
      }

      String countText = '';
      int? countExitCode;
      if (tokens == null) {
        final Map<String, dynamic>? countResult = await _runCommand(
          tokenizerCommand(model: guestModel, corpus: guestCorpus),
          timeout: const Duration(seconds: 120),
          extraBinds: <String>['$dataRoot:$dataMount'],
        );
        countText =
            '${countResult?['stdout'] ?? ''}\n${countResult?['stderr'] ?? ''}';
        countExitCode = countResult?['exit_code'] as int?;
        tokens = parseTokenCount(countText);
        countSucceeded =
            countResult != null && countExitCode == 0 && tokens != null;
        if (countSucceeded && cacheKey != null && corpusSha256 != null) {
          await _writeTokenCountCache(
            key: cacheKey,
            tokens: tokens,
            corpusSha256: corpusSha256,
            modelSignature: modelSignature,
          );
        }
      }
      countWatch.stop();
      tokenCountMs = countWatch.elapsedMilliseconds;
      tokenCount = tokens;
      final int minimum = minimumTokenCount(effectiveContext);
      if (tokens == null || (!tokenCountCacheHit && !countSucceeded)) {
        return <String, dynamic>{
          ..._failure('训练语料 token 计数失败，未启动训练'),
          if (countExitCode != null) 'tokenizer_exit_code': countExitCode,
          'stderr': _tail(countText),
          'token_count_ms': tokenCountMs,
          'token_count_source': tokenCountSource,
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
          'token_count_ms': tokenCountMs,
          'token_count_source': tokenCountSource,
          'token_count_cache_hit': tokenCountCacheHit,
        };
      }
    }

    if (tokenCountOnly) {
      if (tokenCount == null) {
        return _failure(' tokenizer 不可用，无法完成 token 预检；未启动训练');
      }
      return <String, dynamic>{
        'ok': true,
        'token_count_only': true,
        'tokens': tokenCount,
        'minimum_tokens': minimumTokenCount(effectiveContext),
        'token_count_ms': tokenCountMs,
        'token_count_source': tokenCountSource,
        'token_count_cache_hit': tokenCountCacheHit,
        'corpus_sha256': corpusSha256,
        'threads': threads,
      };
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
    final Map<String, dynamic>? result = await _runCommand(
      command,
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

    final String logText = stderr.isNotEmpty ? stderr : stdout;
    final Map<String, dynamic> parsed = parseLog(logText);
    final Map<String, dynamic>? resources = result['resources'] is Map
        ? Map<String, dynamic>.from(result['resources'] as Map)
        : null;
    final int? sampledRss =
        resources?['peak_rss_kib'] is int &&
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
        } on Object {}
      }
      return <String, dynamic>{
        'ok': false,
        'error': exitCode != 0
            ? '训练进程退出码 $exitCode；未切换模型'
            : '训练未生成完整 GGUF，已拒绝激活',
        'stdout': _tail(stdout),
        'stderr': _tail(stderr),
        'elapsed_ms': watch.elapsedMilliseconds,
        'token_count_ms': tokenCountMs,
        'token_count_source': tokenCountSource,
        'token_count_cache_hit': tokenCountCacheHit,
        if (tokenCount != null) 'tokens': tokenCount,
        if (corpusSha256 != null) 'corpus_sha256': corpusSha256,
        if (sampledRss != null) 'sampled_peak_rss_kib': sampledRss,
        'timed_out': result['timed_out'] == true,
        ...parsed,
      };
    }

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
      'token_count_ms': tokenCountMs,
      'token_count_source': tokenCountSource,
      'token_count_cache_hit': tokenCountCacheHit,
      if (tokenCount != null) 'tokens': tokenCount,
      if (corpusSha256 != null) 'corpus_sha256': corpusSha256,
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
      report['activate_requested'] = true;
    }
    return report;
  }

  Future<void> _writeTokenCountCache({
    required String key,
    required int tokens,
    required String corpusSha256,
    required String modelSignature,
  }) async {
    try {
      final Directory dir = store.sub('training/token-counts');
      if (!await dir.exists()) await dir.create(recursive: true);
      await store
          .writeJson('training/token-counts/$key.json', <String, dynamic>{
            'cache_version': tokenCountCacheVersion,
            'key': key,
            'tokens': tokens,
            'corpus_sha256': corpusSha256,
            'model_signature': modelSignature,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          });
      final List<File> entries = dir
          .listSync(followLinks: false)
          .whereType<File>()
          .where((File f) => f.path.endsWith('.json'))
          .toList();
      if (entries.length <= tokenCountCacheMaxEntries) return;
      entries.sort((File a, File b) {
        final int cmp = a.statSync().modified.compareTo(b.statSync().modified);
        return cmp != 0 ? cmp : a.path.compareTo(b.path);
      });
      for (final File entry in entries.take(
        entries.length - tokenCountCacheMaxEntries,
      )) {
        try {
          await entry.delete();
        } on Object {
          // 淘汰失败只留下旧缓存，不影响本次训练或后续正确性。
        }
      }
    } on Object {
      // 缓存是加速层；磁盘满或只读时继续真实 tokenizer/训练流程。
    }
  }

  Future<bool> markActivated({
    required String modelPath,
    required String selectedId,
  }) async {
    if (!await store.file('training/last_run.json').exists()) return false;
    final Map<String, dynamic> report = await store.readJson(
      'training/last_run.json',
    );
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
