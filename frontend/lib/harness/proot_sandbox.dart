import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:tangram/harness/downloader.dart';
import 'package:tangram/harness/local_trainer.dart';
import 'package:tangram/harness/sandbox_provider.dart';
import 'package:tangram/harness/store.dart';

class SandboxProcessResources {
  SandboxProcessResources(
    this.rootPid, {
    this.interval = const Duration(milliseconds: 100),
  });

  final int rootPid;
  final Duration interval;
  int peakRssKib = 0;
  int samples = 0;
  Timer? _timer;

  void start() {
    _sample();
    _timer = Timer.periodic(interval, (_) => _sample());
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _sample();
  }

  void _sample() {
    int total = 0;
    for (final int pid in SandboxProcessTree.descendants(rootPid)) {
      total += SandboxProcessTree.rssKibForPid(pid) ?? 0;
    }
    samples++;
    if (total > peakRssKib) peakRssKib = total;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'peak_rss_kib': peakRssKib,
    'samples': samples,
    'scope': 'sampled_process_tree_sum',
  };
}

class SandboxProcessTree {
  static Map<int, int> parentPids({String procRoot = '/proc'}) {
    final Map<int, int> parents = <int, int>{};
    try {
      for (final FileSystemEntity entity in Directory(
        procRoot,
      ).listSync(followLinks: false)) {
        if (entity is! Directory) continue;
        final int? pid = int.tryParse(
          entity.uri.pathSegments.where((String s) => s.isNotEmpty).last,
        );
        if (pid == null) continue;
        try {
          final String stat = File('${entity.path}/stat').readAsStringSync();

          final int end = stat.lastIndexOf(')');
          if (end < 0 || end + 2 >= stat.length) continue;
          final List<String> fields = stat
              .substring(end + 2)
              .split(RegExp(r'\s+'));
          if (fields.length < 2) continue;
          final int? ppid = int.tryParse(fields[1]);
          if (ppid != null) parents[pid] = ppid;
        } on Object {}
      }
    } on Object {}
    return parents;
  }

  static Set<int> descendants(int rootPid, {String procRoot = '/proc'}) {
    final Map<int, int> parents = parentPids(procRoot: procRoot);
    final Set<int> result = <int>{rootPid};
    bool changed = true;
    while (changed) {
      changed = false;
      for (final MapEntry<int, int> entry in parents.entries) {
        if (!result.contains(entry.key) && result.contains(entry.value)) {
          result.add(entry.key);
          changed = true;
        }
      }
    }
    return result;
  }

  static int? rssKibForPid(int pid, {String procRoot = '/proc'}) {
    try {
      for (final String line in File(
        '$procRoot/$pid/status',
      ).readAsLinesSync()) {
        if (line.startsWith('VmRSS:')) {
          final Match? match = RegExp(
            r'VmRSS:\s*([0-9]+)\s+kB',
          ).firstMatch(line);
          return match == null ? null : int.tryParse(match.group(1) ?? '');
        }
      }
    } on Object {
      return null;
    }
    return null;
  }

  static int killTree(int rootPid, {String procRoot = '/proc'}) {
    int requested = 0;
    for (final int pid in descendants(rootPid, procRoot: procRoot)) {
      if (Process.killPid(pid, ProcessSignal.sigkill)) requested++;
    }
    return requested;
  }
}

class ProotSandbox {
  ProotSandbox(this.store, this.downloads);

  static const String kProotUrl =
      'https://raw.githubusercontent.com/CypherpunkArmory/UserLAnd-Assets-Support/master/assets/arm64/proot';
  static const String kTallocUrl =
      'https://raw.githubusercontent.com/CypherpunkArmory/UserLAnd-Assets-Support/master/assets/arm64/libtalloc.so.2';

  static const String kUbuntuRootfsUrl =
      'https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz';

  static const String kRootfsUrl =
      'https://dl-cdn.alpinelinux.org/alpine/v3.20/releases/aarch64/alpine-minirootfs-3.20.3-aarch64.tar.gz';

  static const List<String> kProotMirrors = <String>[
    'https://cdn.jsdelivr.net/gh/CypherpunkArmory/UserLAnd-Assets-Support@master/assets/arm64/proot',
    'https://ghproxy.net/https://raw.githubusercontent.com/CypherpunkArmory/UserLAnd-Assets-Support/master/assets/arm64/proot',
    kProotUrl,
  ];
  static const List<String> kTallocMirrors = <String>[
    'https://cdn.jsdelivr.net/gh/CypherpunkArmory/UserLAnd-Assets-Support@master/assets/arm64/libtalloc.so.2',
    'https://ghproxy.net/https://raw.githubusercontent.com/CypherpunkArmory/UserLAnd-Assets-Support/master/assets/arm64/libtalloc.so.2',
    kTallocUrl,
  ];
  static const List<String> kUbuntuRootfsMirrors = <String>[
    'https://mirrors.tuna.tsinghua.edu.cn/ubuntu-cdimage/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz',
    'https://mirrors.aliyun.com/ubuntu-cdimage/ubuntu-base/releases/24.04/release/ubuntu-base-24.04.5-base-arm64.tar.gz',
    kUbuntuRootfsUrl,
  ];
  static const List<String> kAlpineRootfsMirrors = <String>[
    'https://mirrors.tuna.tsinghua.edu.cn/alpine/v3.20/releases/aarch64/alpine-minirootfs-3.20.3-aarch64.tar.gz',
    kRootfsUrl,
  ];

  static const int kProotBytes = 231416;
  static const int kTallocBytes = 75648;
  static const int kUbuntuRootfsBytes = 29936675;
  static const int kRootfsBytes = 3947906;

  static const String kProotSha256 =
      '6bb2cb176d4a617fc0c4cd1a948075bc5ff1ddaf9ece306df0f2f0b52dbc8547';
  static const String kTallocSha256 =
      '81500585cc2dacbe1bdb687e0dd26e9c89cedbbcf0e609c5b905cc4705fabdd6';
  static const String kUbuntuRootfsSha256 =
      'a91d5a93010193712d346d761372b7c9db6dfcf093893161c64ca107f05914f2';
  static const String kRootfsSha256 =
      '041fa34a81788242df9e78fa69b97ab45b8ec47ddbf88864755610414a7bf3de';

  static String sha256ForUrl(String url) {
    if (url == kProotUrl) return kProotSha256;
    if (url == kTallocUrl) return kTallocSha256;
    if (url == kUbuntuRootfsUrl) return kUbuntuRootfsSha256;
    if (url == kRootfsUrl) return kRootfsSha256;
    return '';
  }

  static List<String> rootfsMirrorsFor(String profile) =>
      profile == 'alpine' ? kAlpineRootfsMirrors : kUbuntuRootfsMirrors;

  static const String kDefaultProfile = 'ubuntu';

  static const String kUbuntuDistroName = 'ubuntu-base-24.04.5-base-arm64';
  static const String kAlpineDistroName = 'alpine-minirootfs-3.20.3-aarch64';

  static String normalizeProfile(String? raw) {
    final String p = (raw ?? '').trim().toLowerCase();
    return (p == 'alpine' || p == 'ubuntu') ? p : kDefaultProfile;
  }

  static String rootfsUrlFor(String profile) =>
      profile == 'alpine' ? kRootfsUrl : kUbuntuRootfsUrl;

  static int rootfsBytesFor(String profile) =>
      profile == 'alpine' ? kRootfsBytes : kUbuntuRootfsBytes;

  static String rootfsDistroFor(String profile) =>
      profile == 'alpine' ? kAlpineDistroName : kUbuntuDistroName;

  static ({String pipIndex, String npmRegistry}) packageMirrors(
    Map<String, String> env,
  ) {
    final bool cn = env['TANGRAM_SANDBOX_NO_CN_MIRROR'] != '1';
    final String pip =
        (env['TANGRAM_SANDBOX_PIP_INDEX'] ??
                (cn
                    ? 'https://pypi.tuna.tsinghua.edu.cn/simple'
                    : 'https://pypi.org/simple'))
            .trim();
    final String npm =
        (env['TANGRAM_SANDBOX_NPM_REGISTRY'] ??
                (cn
                    ? 'https://registry.npmmirror.com'
                    : 'https://registry.npmjs.org'))
            .trim();
    return (pipIndex: pip, npmRegistry: npm);
  }

  static String sandboxThreads(
    Map<String, String> env,
    int cores, {
    int? availableCores,
  }) {
    final int? override = int.tryParse(
      env['TANGRAM_SANDBOX_THREADS']?.trim() ?? '',
    );
    if (override != null && override > 0 && override <= 0x7fffffff) {
      return override.toString();
    }
    final int effective = (availableCores ?? cores).clamp(1, 256);
    return effective >= 2 ? '2' : '1';
  }

  static String trainingThreads(
    Map<String, String> env,
    int cores, {
    int? availableCores,
  }) {
    final int? override = int.tryParse(
      env['TANGRAM_SANDBOX_TRAIN_THREADS']?.trim() ?? '',
    );
    if (override != null && override > 0 && override <= 64) {
      return '$override';
    }
    final int effective = (availableCores ?? cores).clamp(1, 256);
    return effective <= 2 ? '1' : '${(effective - 2).clamp(1, 4).toInt()}';
  }

  static int? cgroupCpuLimit({String root = '/sys/fs/cgroup'}) {
    int? quota;
    int? period;
    try {
      final String raw = File('$root/cpu.max').readAsStringSync().trim();
      final List<String> fields = raw.split(RegExp(r'\s+'));
      if (fields.length >= 2 && fields[0] != 'max') {
        quota = int.tryParse(fields[0]);
        period = int.tryParse(fields[1]);
      }
    } on Object {}
    if (quota == null || period == null || period <= 0 || quota <= 0) {
      try {
        quota = int.tryParse(
          File('$root/cpu/cpu.cfs_quota_us').readAsStringSync().trim(),
        );
        period = int.tryParse(
          File('$root/cpu/cpu.cfs_period_us').readAsStringSync().trim(),
        );
      } on Object {
        return null;
      }
    }
    if (quota == null || period == null || period <= 0 || quota <= 0) {
      return null;
    }
    return (quota / period).floor().clamp(1, 256);
  }

  static int availableCpuCount({
    int? reportedCores,
    String procRoot = '/proc',
    String cgroupRoot = '/sys/fs/cgroup',
  }) {
    int available = (reportedCores ?? Platform.numberOfProcessors).clamp(
      1,
      256,
    );
    try {
      final String status = File('$procRoot/self/status').readAsStringSync();
      final Match? match = RegExp(
        r'^Cpus_allowed_list:\s*(.+)$',
        multiLine: true,
      ).firstMatch(status);
      if (match != null) {
        int affinity = 0;
        for (final String part in match.group(1)!.trim().split(',')) {
          final List<String> range = part.split('-');
          final int? first = int.tryParse(range.first.trim());
          final int? last = int.tryParse(range.last.trim());
          if (first == null || last == null || last < first) continue;
          affinity += last - first + 1;
        }
        if (affinity > 0) {
          available = math.min(available, affinity.clamp(1, 256));
        }
      }
    } on Object {}
    final int? quota = cgroupCpuLimit(root: cgroupRoot);
    if (quota != null) available = math.min(available, quota);
    return available.clamp(1, 256);
  }

  static Map<String, String> cacheEnvironment(
    String cacheRoot, {
    bool ccacheAvailable = false,
    bool ccacheEnabled = false,
  }) {
    final String root = cacheRoot.replaceAll(RegExp(r'/+$'), '');
    return <String, String>{
      'PIP_CACHE_DIR': '$root/pip',
      'UV_CACHE_DIR': '$root/uv',
      'npm_config_cache': '$root/npm',
      'XDG_CACHE_HOME': '$root/xdg',
      'TMPDIR': '$root/tmp',
      'CCACHE_DIR': '$root/ccache',
      if (ccacheAvailable && ccacheEnabled) ...<String, String>{
        'CMAKE_C_COMPILER_LAUNCHER': 'ccache',
        'CMAKE_CXX_COMPILER_LAUNCHER': 'ccache',
      },
    };
  }

  bool? _link2symlinkSupported;

  static bool link2symlinkSupportedInHelp(String help) =>
      RegExp(r'(^|[\s,])-l(?:,|\s)').hasMatch(help);

  static List<String> extraBindArgs(List<String> binds) => <String>[
    for (final String bind in binds)
      if (bind.trim().isNotEmpty) ...<String>['-b', bind],
  ];

  Future<bool> _supportsLink2symlink() async {
    final bool? cached = _link2symlinkSupported;
    if (cached != null) return cached;
    try {
      final ProcessResult result = await Process.run(
        prootBin.path,
        <String>['--help'],
        environment: <String, String>{
          'LD_LIBRARY_PATH': extDir.path,
          'PROOT_NO_SECCOMP': '1',
        },
      );
      final String help = '${result.stdout}\n${result.stderr}';
      final bool supported = link2symlinkSupportedInHelp(help);
      _link2symlinkSupported = supported;
      return supported;
    } on Object {
      return true;
    }
  }

  static Map<String, String> proxyEnvironment(Map<String, String> env) {
    const List<String> names = <String>[
      'HTTP_PROXY',
      'HTTPS_PROXY',
      'ALL_PROXY',
      'NO_PROXY',
      'http_proxy',
      'https_proxy',
      'all_proxy',
      'no_proxy',
    ];
    return <String, String>{
      for (final String name in names)
        if (env[name] != null && env[name]!.trim().isNotEmpty)
          name: env[name]!.trim(),
    };
  }

  static List<String> alpineRepoLines(String version) {
    final String v = version.trim().isEmpty ? 'v3.20' : version.trim();
    return <String>[
      'https://mirrors.aliyun.com/alpine/$v/main',
      'https://mirrors.aliyun.com/alpine/$v/community',
      'https://mirrors.tuna.tsinghua.edu.cn/alpine/$v/main',
      'https://mirrors.tuna.tsinghua.edu.cn/alpine/$v/community',
    ];
  }

  static String distroLabelFor(String profile) =>
      profile == 'alpine' ? 'Alpine 3.20' : 'Ubuntu 24.04 base';

  static String rootfsArchiveFor(String profile) => profile == 'alpine'
      ? 'tga-debian-alpine-rootfs.tar.gz'
      : 'tga-ubuntu-24.04-base-arm64-rootfs.tar.gz';

  final HarnessStore store;
  final DownloadManager downloads;

  Directory get extDir => Directory('${store.root.path}/debian_ext');
  Directory get rootfsDir => Directory('${extDir.path}/rootfs');
  File get prootBin => File('${extDir.path}/proot');
  File get tallocLib => File('${extDir.path}/libtalloc.so.2');
  File get readyFile => File('${extDir.path}/READY.json');

  String? _installProfile;

  Map<String, dynamic> _readyJson() {
    try {
      if (!readyFile.existsSync()) return const <String, dynamic>{};
      final Object? v = jsonDecode(readyFile.readAsStringSync());
      return v is Map
          ? Map<String, dynamic>.from(v)
          : const <String, dynamic>{};
    } on Object {
      return const <String, dynamic>{};
    }
  }

  String get profile {
    if (_installProfile != null) return _installProfile!;
    if (!readyFile.existsSync()) return kDefaultProfile;
    final Map<String, dynamic> m = _readyJson();
    final String p = (m['profile'] ?? '').toString().toLowerCase();
    if (p == 'alpine' || p == 'ubuntu') return p;
    final String d = '${m['distro'] ?? ''} ${m['rootfs'] ?? ''}'.toLowerCase();
    return d.contains('ubuntu') ? 'ubuntu' : 'alpine';
  }

  String get distroLabel => distroLabelFor(profile);

  bool get installed =>
      readyFile.existsSync() &&
      prootBin.existsSync() &&
      prootBin.lengthSync() > 100000 &&
      _present('${rootfsDir.path}/bin/sh') &&
      (profile == 'alpine'
          ? File('${rootfsDir.path}/bin/busybox').existsSync()
          : (File('${rootfsDir.path}/bin/bash').existsSync() ||
                File('${rootfsDir.path}/usr/bin/apt-get').existsSync()));

  static bool _present(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  String _step = 'idle';
  String? _error;
  bool _installing = false;

  int _received = 0;
  int _total = 0;
  int _doneBytes = 0;
  double _speed = 0;
  String _lastPhase = 'download';
  int _lastReceived = 0;
  int _lastTotal = 0;
  double _lastSpeed = 0;
  DateTime _winAt = DateTime.now();
  int _winBytes = 0;
  DateTime _emitAt = DateTime.now();
  void Function(String phase, int received, int total, double bytesPerSec)?
  _onProgress;

  Map<String, dynamic> status() {
    final String p = profile;
    final int rootfsBytes = rootfsBytesFor(p);
    final int total = _total > 0
        ? _total
        : kProotBytes + kTallocBytes + rootfsBytes;
    final String pkg = p == 'alpine' ? 'apk/python/pip' : 'apt/dpkg/python/pip';
    return <String, dynamic>{
      'ok': true,
      'installed': installed,
      'step': installed && _step == 'idle' ? 'ready' : _step,
      'installing': _installing,
      'profile': p,
      'distro': distroLabelFor(p),
      'rootfs_name': rootfsDistroFor(p),
      'downloaded': _received,
      'total': total,
      'rootfs_bytes': rootfsBytes,
      'percent': total > 0
          ? (_received * 100 / total).clamp(0, 100).toDouble()
          : 0.0,
      'speed': _speed,
      if (_error != null) 'error': _error,
      'rootfs': installed ? rootfsDir.path : '',
      'proot': prootBin.existsSync() ? prootBin.path : '',
      'note':
          '${distroLabelFor(p)} + proot（UserLAnd arm64 官方二进制），'
          '共约 ${(total / 1000000).toStringAsFixed(0)} MB；'
          '流式下载按真实接收字节上报进度，'
          '$pkg 在用户态真实执行。',
    };
  }

  Map<String, dynamic>? progressSnapshot() {
    if (!_installing) return null;
    return <String, dynamic>{
      'phase': _lastPhase,
      'received': _lastReceived,
      'total': _lastTotal,
      'speed': _lastSpeed,
    };
  }

  Future<Map<String, dynamic>> install({
    String profile = kDefaultProfile,
    void Function(String phase, int received, int total, double bytesPerSec)?
    onProgress,
  }) async {
    final String target = normalizeProfile(profile);
    if (installed) {
      return <String, dynamic>{
        'ok': true,
        'profile': this.profile,
        'note': '${distroLabel} 用户态已就绪。',
      };
    }
    if (_installing) {
      return <String, dynamic>{'ok': true, 'note': '安装已在进行中。'};
    }
    _installing = true;
    _installProfile = target;
    _error = null;
    _step = 'downloading';
    _onProgress = onProgress;
    _received = 0;
    _doneBytes = 0;
    _total = kProotBytes + kTallocBytes + rootfsBytesFor(target);
    _speed = 0;
    _lastPhase = 'download';
    _lastReceived = 0;
    _lastTotal = _total;
    _lastSpeed = 0;
    _winAt = DateTime.now();
    _winBytes = 0;
    _emitAt = DateTime.now();
    unawaited(_runInstall(target));
    return <String, dynamic>{
      'ok': true,
      'profile': target,
      'note':
          '真实流式下载中：${distroLabelFor(target)}，'
          '进度按接收字节实时上报（约 ${(_total / 1000000).toStringAsFixed(0)} MB）。',
    };
  }

  Future<void> _runInstall(String profile) async {
    final http.Client client = http.Client();
    try {
      if (!extDir.existsSync()) extDir.createSync(recursive: true);
      final int rootfsBytes = rootfsBytesFor(profile);
      final File rootfsTmp = File(
        '${extDir.path}/${rootfsArchiveFor(profile)}',
      );

      final bool bundled = await _loadBundledSandboxAssets(
        profile: profile,
        rootfsTmp: rootfsTmp,
      );
      if (!bundled) {
        await _downloadStream(
          client,
          kProotMirrors,
          prootBin,
          kTallocBytes + rootfsBytes,
          label: 'proot',
          expectedSha256: kProotSha256,
        );
        await _downloadStream(
          client,
          kTallocMirrors,
          tallocLib,
          rootfsBytes,
          label: 'libtalloc',
          expectedSha256: kTallocSha256,
        );
        await _downloadStream(
          client,
          rootfsMirrorsFor(profile),
          rootfsTmp,
          0,
          label: '${distroLabelFor(profile)} rootfs',
          expectedSha256: profile == 'alpine'
              ? kRootfsSha256
              : kUbuntuRootfsSha256,
        );
      } else {
        _report('bundled', _total, _total, 0);
      }

      _step = 'extracting';
      _report('extract', _received, _total, 0);

      final bytes = await rootfsTmp.readAsBytes();
      final int rootfsActual = bytes.length;
      final Uint8List tar = Uint8List.fromList(GZipCodec().decode(bytes));
      _extractTar(tar, rootfsDir);
      await rootfsTmp.delete();

      for (final d in <String>['tmp', 'root', 'proc', 'sys', 'dev']) {
        final dir2 = Directory('${rootfsDir.path}/$d');
        if (!dir2.existsSync()) dir2.createSync(recursive: true);
      }

      final Directory prootTmp = Directory('${extDir.path}/proot_tmp');
      if (!prootTmp.existsSync()) prootTmp.createSync(recursive: true);

      final Directory appSandbox = store.sub('sandbox');
      if (!appSandbox.existsSync()) appSandbox.createSync(recursive: true);

      final File resolv = File('${rootfsDir.path}/etc/resolv.conf');
      if (FileSystemEntity.typeSync(resolv.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        await resolv.delete();
      }
      await resolv.writeAsString('nameserver 8.8.8.8\nnameserver 1.1.1.1\n');

      await _writeCompatShims(profile);
      await _ensureAlpineRepos();
      await _ensureAptSources();
      await _ensureAptConf();

      final chmod = await _chmodAll();
      if (chmod != null) {
        throw StateError('chmod 失败：$chmod');
      }

      final Map<String, dynamic> js = await provisionJs(profile: profile);
      final Map<String, dynamic> video = await provisionVideo(profile: profile);

      await readyFile.writeAsString(
        jsonEncode(<String, dynamic>{
          'installed_at': DateTime.now().toIso8601String(),
          'profile': profile,
          'distro': distroLabelFor(profile),
          'rootfs': rootfsDistroFor(profile),
          'proot_bytes': prootBin.lengthSync(),
          'talloc_bytes': tallocLib.lengthSync(),
          'rootfs_bytes': rootfsActual,
          'js': js,
          'video': video,
        }),
        flush: true,
      );
      _step = 'ready';
    } on Object catch (e) {
      _step = 'failed';
      _error = '$e';
    } finally {
      client.close();
      _installing = false;
      _installProfile = null;

      _envPrepared = false;
      _workspaceDirsPrepared = false;
      _workspaceBindCache = null;
      _workspaceBindSignature = '';
    }
  }

  Future<bool> _loadBundledSandboxAssets({
    required String profile,
    required File rootfsTmp,
  }) async {
    final String rootfsAsset = profile == 'alpine'
        ? 'assets/sandbox/alpine-minirootfs.tar.gz'
        : 'assets/sandbox/ubuntu-base-rootfs.tar.gz';
    final List<({String asset, File target, String sha})> items =
        <({String asset, File target, String sha})>[
          (asset: 'assets/sandbox/proot', target: prootBin, sha: kProotSha256),
          (
            asset: 'assets/sandbox/libtalloc.so.2',
            target: tallocLib,
            sha: kTallocSha256,
          ),
          (
            asset: rootfsAsset,
            target: rootfsTmp,
            sha: profile == 'alpine' ? kRootfsSha256 : kUbuntuRootfsSha256,
          ),
        ];
    try {
      final List<List<int>> payloads = <List<int>>[];
      for (final item in items) {
        final ByteData data = await rootBundle.load(item.asset);
        payloads.add(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      }
      int done = 0;
      for (int i = 0; i < items.length; i++) {
        final item = items[i];
        final Uint8List bytes = Uint8List.fromList(payloads[i]);
        final String actual = crypto.sha256.convert(bytes).toString();
        if (actual != item.sha.toLowerCase()) {
          return false;
        }
        await item.target.writeAsBytes(bytes, flush: true);
        done += bytes.length;
        _received += bytes.length;
        _doneBytes += bytes.length;
        _report('bundled', done, _total, 0);
      }
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _downloadStream(
    http.Client client,
    List<String> urls,
    File target,
    int remainingKnown, {
    required String label,
    String expectedSha256 = '',
  }) async {
    Object? lastError;
    for (final String url in urls) {
      final int baseReceived = _received;
      final int baseDone = _doneBytes;
      try {
        await _downloadOne(
          client,
          url,
          target,
          remainingKnown,
          label: label,
          expectedSha256: expectedSha256,
        );
        return;
      } on Object catch (e) {
        lastError = e;
        _received = baseReceived;
        _doneBytes = baseDone;
        try {
          if (target.existsSync()) target.deleteSync();
        } on Object {}
        _report('download', _received, _total, 0);
      }
    }
    throw StateError('$label 下载失败（已尝试 ${urls.length} 个源）：$lastError');
  }

  Future<void> _downloadOne(
    http.Client client,
    String url,
    File target,
    int remainingKnown, {
    required String label,
    String expectedSha256 = '',
  }) async {
    final Uri uri = Uri.parse(url);
    final request = http.Request('GET', uri)..followRedirects = true;
    final http.StreamedResponse resp;
    try {
      resp = await client.send(request).timeout(const Duration(seconds: 60));
    } on Object catch (e) {
      throw StateError('$label 连接失败（${uri.host}）：$e');
    }
    if (resp.statusCode != 200) {
      await resp.stream.drain<void>();
      throw StateError('$label 下载失败（${uri.host}）：HTTP ${resp.statusCode}');
    }
    final int? respLen = resp.contentLength;
    final int fileTotal = (respLen != null && respLen > 0) ? respLen : -1;
    if (target.existsSync()) target.deleteSync();
    final IOSink sink = target.openWrite();
    final int base = _received;
    try {
      await for (final List<int> chunk in resp.stream.timeout(
        const Duration(seconds: 60),
      )) {
        sink.add(chunk);
        _received += chunk.length;
        _tickDownloadProgress(fileTotal, remainingKnown);
      }
    } finally {
      await sink.close();
    }
    final int written = target.lengthSync();
    _received = base + written;
    _doneBytes += written;
    if (fileTotal > 0 && written != fileTotal) {
      throw StateError('$label 不完整：$written / $fileTotal 字节');
    }

    if (expectedSha256.isNotEmpty) {
      final String actual = (await crypto.sha256.bind(target.openRead()).first)
          .toString();
      if (actual != expectedSha256.toLowerCase()) {
        try {
          target.deleteSync();
        } on Object {}
        _doneBytes -= written;
        _received = base;
        throw StateError(
          '$label SHA256 校验失败：期望 $expectedSha256，'
          '实际 $actual（下载内容可能被替换/损坏），已删除拒绝使用',
        );
      }
    }
    _report(
      'download',
      _received,
      fileTotal > 0 ? _doneBytes + remainingKnown : -1,
      _speed,
    );
  }

  void _tickDownloadProgress(int fileTotal, int remainingKnown) {
    final DateTime now = DateTime.now();
    if (now.difference(_emitAt).inMilliseconds < 250) return;
    final double dt = now.difference(_winAt).inMicroseconds / 1e6;
    if (dt > 0.05) {
      _speed = (_received - _winBytes) / dt;
      _winAt = now;
      _winBytes = _received;
    }
    _emitAt = now;
    _report(
      'download',
      _received,
      fileTotal > 0 ? _doneBytes + fileTotal + remainingKnown : -1,
      _speed,
    );
  }

  void _report(String phase, int received, int total, double speed) {
    _lastPhase = phase;
    _lastReceived = received;
    _lastTotal = total;
    _lastSpeed = speed;
    if (total > 0) _total = total;
    _onProgress?.call(phase, received, total, speed);
  }

  Future<String?> _chmodAll() async {
    final String chmod = Platform.isAndroid ? '/system/bin/chmod' : 'chmod';
    try {
      ProcessResult r = await Process.run(chmod, <String>[
        '755',
        prootBin.path,
        tallocLib.path,
      ]);
      if (r.exitCode != 0) return '${r.stderr}'.trim();
      r = await Process.run(chmod, <String>['-R', 'a+x', rootfsDir.path]);
      if (r.exitCode != 0) return '${r.stderr}'.trim();
      return null;
    } on ProcessException catch (e) {
      return '无法调用 $chmod：${e.message}';
    }
  }

  bool _shimsReady = false;

  bool _envPrepared = false;

  bool _workspaceDirsPrepared = false;

  static const String _ubuntuPkgBody = '''#!/bin/sh
# TGA_SHIM_VERSION=2
# TGA: Ubuntu 环境，pkg 兼容层映射到 apt-get；原生 apt/dpkg 未被覆盖。
export DEBIAN_FRONTEND=noninteractive
cmd="\$1"; [ \$# -gt 0 ] && shift
args=""
for a in "\$@"; do
  [ "\$a" = "-y" ] || [ "\$a" = "--yes" ] || args="\$args \$a"
done
# Termux 习惯：pkg install python 在 Ubuntu 上没有 python 包，映射到 python3。
mapped=""
for a in \$args; do
  [ "\$a" = "python" ] && a="python3"
  mapped="\$mapped \$a"
done
case "\$cmd" in
  install|add)
    apt-get update || exit \$?
    exec apt-get install -y \$mapped ;;
  uninstall|remove|purge) exec apt-get remove -y \$args ;;
  update) exec apt-get update ;;
  upgrade) apt-get update || exit \$?; exec apt-get upgrade -y ;;
  search) exec apt-cache search \$args ;;
  list-installed) exec dpkg -l ;;
  *) exec apt-get "\$cmd" \$args ;;
esac
''';

  Future<void> _writeCompatShims(String profile) async {
    final String p = normalizeProfile(profile);
    final Directory bin = Directory('${rootfsDir.path}/usr/local/bin');
    if (!bin.existsSync()) bin.createSync(recursive: true);
    const String aptBody = '''#!/bin/sh
# TGA_SHIM_VERSION=3
# TGA: Alpine 环境，apt 兼容层映射到 apk；包文件写入持久缓存。
cmd="\$1"; [ \$# -gt 0 ] && shift
args=""
for a in "\$@"; do
  [ "\$a" = "-y" ] || [ "\$a" = "--yes" ] || args="\$args \$a"
done
cache="\${APK_CACHE_DIR:-/workspace/cache/apk}"
mkdir -p "\$cache" 2>/dev/null || true
case "\$cmd" in
  install) exec apk --cache-dir "\$cache" add \$args ;;
  remove|purge) exec apk del \$args ;;
  update) exec apk --cache-dir "\$cache" update ;;
  upgrade) exec apk --cache-dir "\$cache" upgrade ;;
  search) exec apk search \$args ;;
  *) echo "TGA: 这是 Alpine 环境，apt 已映射到 apk；支持 install/remove/update/upgrade/search。" >&2; exit 2 ;;
esac
''';
    const String pkgBody = '''#!/bin/sh
# TGA_SHIM_VERSION=3
# TGA: Termux 风格 pkg 兼容层，映射到 apk；包文件写入持久缓存。
cmd="\$1"; [ \$# -gt 0 ] && shift
args=""
for a in "\$@"; do
  [ "\$a" = "-y" ] || [ "\$a" = "--yes" ] || args="\$args \$a"
done
cache="\${APK_CACHE_DIR:-/workspace/cache/apk}"
mkdir -p "\$cache" 2>/dev/null || true
case "\$cmd" in
  install|add) exec apk --cache-dir "\$cache" add \$args ;;
  uninstall|remove) exec apk del \$args ;;
  update) exec apk --cache-dir "\$cache" update ;;
  upgrade) exec apk --cache-dir "\$cache" upgrade ;;
  search) exec apk search \$args ;;
  list-installed) exec apk info ;;
  *) exec apk "\$cmd" \$args ;;
esac
''';
    try {
      final List<String> written = <String>[];
      if (p == 'alpine') {
        await File('${bin.path}/apt').writeAsString(aptBody, flush: true);
        await File('${bin.path}/pkg').writeAsString(pkgBody, flush: true);
        written.addAll(<String>['${bin.path}/apt', '${bin.path}/pkg']);
      } else {
        await File(
          '${bin.path}/pkg',
        ).writeAsString(_ubuntuPkgBody, flush: true);
        written.add('${bin.path}/pkg');
      }
      final String chmod = Platform.isAndroid ? '/system/bin/chmod' : 'chmod';
      await Process.run(chmod, <String>['755', ...written]);
      _shimsReady = true;
    } on Object {}
  }

  Future<void> _ensureAlpineRepos() async {
    if (profile != 'alpine') return;
    final File repos = File('${rootfsDir.path}/etc/apk/repositories');
    try {
      String version = 'v3.20';
      final File release = File('${rootfsDir.path}/etc/alpine-release');
      if (release.existsSync()) {
        final Match? m = RegExp(
          r'^(\d+)\.(\d+)',
        ).firstMatch(release.readAsStringSync().trim());
        if (m != null) version = 'v${m.group(1)}.${m.group(2)}';
      }
      if (repos.existsSync()) {
        final List<String> lines = const LineSplitter()
            .convert(repos.readAsStringSync())
            .map((String l) => l.trim())
            .where((String l) => l.isNotEmpty && !l.startsWith('#'))
            .toList();
        final bool usesOfficial = lines.any(
          (String l) => l.contains('dl-cdn.alpinelinux.org'),
        );
        if (lines.isNotEmpty && !usesOfficial) return;
      }
      if (!repos.parent.existsSync()) {
        repos.parent.createSync(recursive: true);
      }
      repos.writeAsStringSync(
        '${alpineRepoLines(version).join('\n')}\n',
        flush: true,
      );
    } on Object {}
  }

  Future<void> _ensureAptSources() async {
    if (profile != 'ubuntu') return;
    final Directory etcApt = Directory('${rootfsDir.path}/etc/apt');
    try {
      if (!etcApt.existsSync()) etcApt.createSync(recursive: true);
      bool hasSources = false;
      bool hasNonComment(File f) {
        try {
          final String text = f.readAsStringSync();
          return text.split('\n').any((String line) {
            final String t = line.trim();
            return t.isNotEmpty && !t.startsWith('#');
          });
        } on Object {
          return false;
        }
      }

      final File legacy = File('${etcApt.path}/sources.list');
      if (legacy.existsSync()) hasSources = hasNonComment(legacy);
      final Directory dropIn = Directory('${etcApt.path}/sources.list.d');
      if (!hasSources && dropIn.existsSync()) {
        for (final FileSystemEntity e in dropIn.listSync()) {
          if (e is! File) continue;
          if (!e.path.endsWith('.list') && !e.path.endsWith('.sources')) {
            continue;
          }
          if (hasNonComment(e)) {
            hasSources = true;
            break;
          }
        }
      }
      if (hasSources) return;
      if (FileSystemEntity.typeSync(legacy.path, followLinks: false) !=
          FileSystemEntityType.notFound) {
        legacy.deleteSync();
      }
      legacy.writeAsStringSync(
        '''deb http://ports.ubuntu.com/ubuntu-ports noble main universe restricted multiverse
deb http://ports.ubuntu.com/ubuntu-ports noble-updates main universe restricted multiverse
deb http://ports.ubuntu.com/ubuntu-ports noble-security main universe restricted multiverse
''',
        flush: true,
      );
    } on Object {}
  }

  Future<void> _ensureAptConf() async {
    if (profile != 'ubuntu') return;
    final Directory dir = Directory('${rootfsDir.path}/etc/apt/apt.conf.d');
    try {
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final File f = File('${dir.path}/99tga-proot');
      const String body =
          '''// TGA: proot 无法 setresuid/getgroups，apt 必须以 root 运行下载方法。
APT::Sandbox::User "root";
''';
      if (!f.existsSync() ||
          !f.readAsStringSync().contains('APT::Sandbox::User')) {
        f.writeAsStringSync(body, flush: true);
      }
    } on Object {}
  }

  Future<void> _ensureCompatShims() async {
    if (_shimsReady) return;
    if (!installed) return;
    final String p = profile;
    final Directory bin = Directory('${rootfsDir.path}/usr/local/bin');
    final List<String> needed = p == 'alpine'
        ? <String>['pkg', 'apt']
        : <String>['pkg'];
    if (needed.every((String n) => File('${bin.path}/$n').existsSync())) {
      try {
        final String body = await File('${bin.path}/pkg').readAsString();
        final String expectedVersion = p == 'ubuntu' ? '2' : '3';
        if (!body.contains('TGA_SHIM_VERSION=$expectedVersion') ||
            (p == 'alpine' && !body.contains('--cache-dir "\$cache"'))) {
          await _writeCompatShims(p);
          return;
        }
      } on Object {
        await _writeCompatShims(p);
        return;
      }
      _shimsReady = true;
      return;
    }
    await _writeCompatShims(p);
  }

  List<String>? _workspaceBindCache;
  String _workspaceBindSignature = '';

  static String workspaceMappingSignature(FileStat stat) {
    if (stat.type == FileSystemEntityType.notFound) return 'missing';
    return '${stat.modified.microsecondsSinceEpoch}:${stat.size}';
  }

  Future<List<String>> _workspaceBindArgs() async {
    try {
      final File config = store.file('workspace_mappings.json');
      final FileStat stat = await config.stat();
      final String signature = workspaceMappingSignature(stat);
      final List<String>? cached = _workspaceBindCache;
      if (cached != null && signature == _workspaceBindSignature) {
        return List<String>.of(cached);
      }
      final List<dynamic> raw = await store.readList('workspace_mappings.json');
      final List<String> args = <String>[];
      for (final dynamic item in raw) {
        if (item is! Map) continue;
        final Map<String, dynamic> m = Map<String, dynamic>.from(item);
        if (m['enabled'] == false) continue;
        if ((m['bind_mode'] ?? '') != 'link') continue;
        if ((m['access'] ?? 'rw') == 'ro') continue;
        final String host = (m['link_target'] ?? '').toString();
        final String id = (m['id'] ?? '').toString();
        if (host.isEmpty || id.isEmpty) continue;
        final String p = host.replaceAll('\\', '/').toLowerCase();
        const List<String> deny = <String>[
          '/etc',
          '/proc',
          '/sys',
          '/dev',
          '/boot',
          '/root',
          '.ssh',
          '.gnupg',
          '.aws',
          '.config/gcloud',
          'id_rsa',
          'id_ed25519',
          'credentials',
          'secrets',
          '.env',
        ];
        if (deny.any(p.contains)) continue;
        if (!Directory(host).existsSync()) continue;
        final String guest = '/mnt/tga/$id';
        Directory('${rootfsDir.path}$guest').createSync(recursive: true);
        args.addAll(<String>['-b', '$host:$guest']);
      }
      _workspaceBindCache = List<String>.of(args);
      _workspaceBindSignature = signature;
      return args;
    } on Object {
      return const <String>[];
    }
  }

  Future<Map<String, dynamic>?> run(
    String raw,
    String cwd, {
    bool requireInstalled = true,
    Duration timeout = const Duration(seconds: 60),
    List<String> extraBinds = const <String>[],
  }) async {
    if (requireInstalled && !installed) return null;
    if (installed && !_envPrepared) {
      await _ensureAlpineRepos();
      await _ensureAptSources();
      await _ensureAptConf();
      await _ensureCompatShims();
      _envPrepared = true;
    }
    final String guestCwd = cwd == '.'
        ? '/root'
        : (cwd.startsWith('/') ? cwd : '/root/$cwd');
    final String marker =
        '__TGA_END_${DateTime.now().microsecondsSinceEpoch}__';

    final String script =
        'cd ${_shellQuote(guestCwd)} 2>/dev/null; $raw\n'
        '__rc=\$?; '
        'printf "\\n$marker%s$marker\$__rc\\n" "\$(pwd -P 2>/dev/null)"; '
        'exit \$__rc';

    final Directory prootTmp = Directory('${extDir.path}/proot_tmp');
    if (!prootTmp.existsSync()) prootTmp.createSync(recursive: true);
    final Directory appSandbox = store.sub('sandbox');
    if (!_workspaceDirsPrepared) {
      if (!appSandbox.existsSync()) appSandbox.createSync(recursive: true);
      for (final String name in <String>[
        'apk',
        'pip',
        'uv',
        'npm',
        'xdg',
        'tmp',
        'ccache',
      ]) {
        Directory('${appSandbox.path}/cache/$name').createSync(recursive: true);
      }
      _workspaceDirsPrepared = true;
    }
    final List<String> bindArgs = await _workspaceBindArgs();
    final bool link2symlink = await _supportsLink2symlink();

    final bool ccacheAvailable = File(
      '${rootfsDir.path}/usr/bin/ccache',
    ).existsSync();

    final ({String pipIndex, String npmRegistry}) mirrors = packageMirrors(
      Platform.environment,
    );
    final String pipIndex = mirrors.pipIndex;
    final String npmRegistry = mirrors.npmRegistry;
    final Map<String, String> guestEnv = <String, String>{
      'LD_LIBRARY_PATH': extDir.path,
      'PROOT_TMP_DIR': '${extDir.path}/proot_tmp',
      'HOME': '/root',
      'PATH': '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin',
      'TERM': 'xterm-256color',
      'LANG': 'C.UTF-8',
      'PROOT_NO_SECCOMP': '1',

      'OMP_NUM_THREADS': sandboxThreads(
        Platform.environment,
        Platform.numberOfProcessors,
        availableCores: availableCpuCount(),
      ),
      'TANGRAM_SANDBOX_TRAIN_THREADS': trainingThreads(
        Platform.environment,
        Platform.numberOfProcessors,
        availableCores: availableCpuCount(),
      ),
      'MALLOC_ARENA_MAX': '2',
      'PYTHONUNBUFFERED': '1',

      'APK_CACHE_DIR': '/workspace/cache/apk',
      ...proxyEnvironment(Platform.environment),
      ...cacheEnvironment(
        '/workspace/cache',
        ccacheAvailable: ccacheAvailable,
        ccacheEnabled: Platform.environment['TANGRAM_SANDBOX_CCACHE'] == '1',
      ),
      if (pipIndex.isNotEmpty) 'PIP_INDEX_URL': pipIndex,
      if (pipIndex.isNotEmpty) 'PIP_TRUSTED_HOST': Uri.parse(pipIndex).host,
      if (npmRegistry.isNotEmpty) 'npm_config_registry': npmRegistry,
    };

    final Stopwatch commandWatch = Stopwatch()..start();
    Process proc;
    try {
      proc = await Process.start(
        prootBin.path,
        <String>[
          '-0',
          if (link2symlink) '-l',
          '-r',
          rootfsDir.path,

          '-w',
          '/root',
          '-b',
          '/dev',
          '-b',
          '/proc',
          '-b',
          '/sys',

          '-b',
          '${appSandbox.path}:/workspace',
          ...extraBindArgs(extraBinds),
          ...bindArgs,
          '/bin/sh',
          '-c',
          script,
        ],
        workingDirectory: rootfsDir.path,
        includeParentEnvironment: false,
        environment: guestEnv,
      );
    } on ProcessException catch (e) {
      return <String, dynamic>{
        'ok': false,
        'stdout': '',
        'error':
            'Linux 用户态无法启动（${e.errorCode} ${e.message}）。'
            'Android 10+ 若 ROM 强制禁止执行应用私有目录文件'
            '（SELinux app_data_file noexec），proot 无法运行；'
            '请改用「远端沙箱（SSH）」在真实 Linux 上跑 apt。',
        'cwd': cwd,
        'cube': 'shell',
        'debian': true,
      };
    }

    final Future<String> outF = proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final Future<String> errF = proc.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final SandboxProcessResources resources = SandboxProcessResources(proc.pid)
      ..start();
    int exitCode = 124;
    bool timedOut = false;
    int killRequests = 0;
    try {
      exitCode = await proc.exitCode.timeout(timeout);
    } on TimeoutException {
      timedOut = true;

      killRequests = SandboxProcessTree.killTree(proc.pid);
      exitCode = await proc.exitCode.timeout(
        const Duration(seconds: 3),
        onTimeout: () => 137,
      );
    }
    await resources.stop();
    final String stdoutAll = await outF.timeout(
      const Duration(seconds: 3),
      onTimeout: () => '',
    );
    final String stderrAll = await errF.timeout(
      const Duration(seconds: 3),
      onTimeout: () => '',
    );

    final ({String out, String newCwd, int exitCode}) parsed =
        SandboxProvider.parseCwdTracking(
          stdoutAll,
          marker,
          fallbackExitCode: exitCode,
        );
    final String out = parsed.out;
    String newCwd = cwd;

    if (!timedOut) exitCode = parsed.exitCode;
    if (timedOut) exitCode = 124;
    if (parsed.newCwd.isNotEmpty) newCwd = parsed.newCwd;
    final String text = out + (stderrAll.isEmpty ? '' : '\n$stderrAll');
    commandWatch.stop();
    return <String, dynamic>{
      'ok': exitCode == 0,
      'stdout': text,
      'stderr': stderrAll,
      'error': timedOut
          ? '命令超时（${timeout.inMilliseconds} ms），已请求终止进程树'
          : (exitCode == 0 ? '' : 'exit $exitCode'),
      'exit_code': exitCode,
      'timed_out': timedOut,
      if (timedOut) 'kill_requests': killRequests,
      'elapsed_ms': commandWatch.elapsedMilliseconds,
      'resources': resources.toJson(),
      'cwd': newCwd,
      'cube': 'shell',
      'real': true,
      'debian': true,
    };
  }

  static String _shellQuote(String s) => "'${s.replaceAll("'", r"'\''")}'";

  Future<Map<String, dynamic>> provisionJs({String? profile}) async {
    final String p = normalizeProfile(profile ?? this.profile);
    if (p == 'ubuntu') {
      return <String, dynamic>{
        'ok': false,
        'skipped': true,
        'reason': 'debian: node 未预装，首次使用前按需安装',
      };
    }

    final Map<String, dynamic>? r = await run(
      'if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then '
          'echo "already: \$(node --version) / \$(npm --version)"; exit 0; fi; '
          '${SandboxPackageCommands.nodePackages()}; '
          'if command -v node >/dev/null 2>&1; then echo "js-ready: \$(node --version)"; '
          'else echo "js-missing"; exit 1; fi',
      '.',
      requireInstalled: false,
      timeout: const Duration(seconds: 300),
    );
    return _jsResult(r);
  }

  Future<Map<String, dynamic>> _aptProvisionJs() async {
    final Map<String, dynamic>? r = await run(
      'if command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1; then '
          'echo "already: \$(node --version) / \$(npm --version)"; exit 0; fi; '
          'export DEBIAN_FRONTEND=noninteractive; '
          'apt-get update 2>&1 && apt-get install -y nodejs npm 2>&1; '
          'if command -v node >/dev/null 2>&1; then echo "js-ready: \$(node --version)"; '
          'else echo "js-missing"; exit 1; fi',
      '.',
      requireInstalled: false,
      timeout: const Duration(minutes: 10),
    );
    return _jsResult(r);
  }

  Future<Map<String, dynamic>> provisionVideo({String? profile}) async {
    final String p = normalizeProfile(profile ?? this.profile);
    const String marker = 'video-ready';
    final String check =
        'command -v ffmpeg >/dev/null 2>&1 && '
        'command -v ffprobe >/dev/null 2>&1 && '
        'command -v python3 >/dev/null 2>&1';
    String installCmd;
    if (p == 'ubuntu') {
      installCmd =
          'export DEBIAN_FRONTEND=noninteractive; '
          'apt-get update 2>&1 && '
          'apt-get install -y ffmpeg python3 python3-pip 2>&1';
    } else {
      installCmd = SandboxPackageCommands.apkInstall(<String>[
        'ffmpeg',
        'python3',
        'py3-pip',
      ]);
    }
    final Map<String, dynamic>? r = await run(
      'if $check; then echo "$marker: \$(ffmpeg -version 2>&1 | head -n 1)"; '
          'exit 0; fi; '
          '$installCmd; '
          'if $check; then echo "$marker: \$(ffmpeg -version 2>&1 | head -n 1)"; '
          'else echo "video-missing"; exit 1; fi',
      '.',
      requireInstalled: false,
      timeout: const Duration(minutes: 12),
    );
    return _provisionVideoResult(r);
  }

  Map<String, dynamic> _provisionVideoResult(Map<String, dynamic>? r) {
    if (r == null) {
      return <String, dynamic>{'ok': false, 'error': 'proot 用户态无法启动，视频工具未安装'};
    }
    final String out = (r['stdout'] ?? '').toString();
    final bool ok =
        r['ok'] == true &&
        out.contains('video-ready:') &&
        !out.contains('video-missing');
    return <String, dynamic>{
      'ok': ok,
      'detail': out.trim(),
      if (!ok)
        'error': out.trim().isEmpty ? (r['error'] ?? '未知错误') : out.trim(),
    };
  }

  Future<Map<String, dynamic>> ensureVideo() async {
    if (!installed) {
      return <String, dynamic>{'ok': false, 'error': 'Linux 沙箱尚未就绪，无法准备视频工具'};
    }
    final Map<String, dynamic>? probe = await run(
      'command -v ffmpeg && command -v ffprobe && command -v python3',
      '.',
    );
    if (probe != null &&
        probe['ok'] == true &&
        (probe['stdout'] ?? '').toString().trim().isNotEmpty) {
      return <String, dynamic>{
        'ok': true,
        'detail': 'ffmpeg/ffprobe/python3 已就绪',
      };
    }
    return provisionVideo();
  }

  Map<String, dynamic> _jsResult(Map<String, dynamic>? r) {
    if (r == null) {
      return <String, dynamic>{'ok': false, 'error': 'proot 用户态无法启动，JS 运行时未安装'};
    }
    final String out = (r['stdout'] ?? '').toString();
    final bool ok =
        r['ok'] == true &&
        out.contains('js-ready:') &&
        !out.contains('js-missing');
    return <String, dynamic>{
      'ok': ok,
      'detail': out.trim(),
      if (!ok)
        'error': out.trim().isEmpty ? (r['error'] ?? '未知错误') : out.trim(),
    };
  }

  Future<Map<String, dynamic>> ensureJs() async {
    if (!installed) {
      return <String, dynamic>{
        'ok': false,
        'error': 'Linux 沙箱尚未就绪，无法准备 JS 运行时',
      };
    }

    final Map<String, dynamic>? probe = await run(
      'command -v node && node --version',
      '.',
    );
    if (probe != null &&
        probe['ok'] == true &&
        (probe['stdout'] ?? '').toString().trim().isNotEmpty) {
      return <String, dynamic>{
        'ok': true,
        'node': (probe['stdout'] ?? '').toString().trim(),
        'note': 'JS 运行时已在沙箱中就绪',
      };
    }
    final Map<String, dynamic> r = profile == 'ubuntu'
        ? await _aptProvisionJs()
        : await provisionJs();
    if (r['ok'] == true) {
      return <String, dynamic>{
        'ok': true,
        'note': 'JS 运行时已补装完成',
        'node': r['detail'],
      };
    }
    return <String, dynamic>{
      'ok': false,
      'error':
          'JS 运行时安装失败：${r['error'] ?? '未知错误'}。'
          '本应用不会伪造二维码或假装已连接。',
    };
  }

  Future<Map<String, dynamic>>? _trainerInstall;

  static File trainerBinaryFor(HarnessStore store) =>
      File('${store.sub('sandbox').path}/tools/llama-finetune');

  static bool trainerInstalledFor(HarnessStore store) {
    final Directory tools = Directory('${store.sub('sandbox').path}/tools');
    for (final String name in <String>[
      'llama-finetune',
      'llama-tokenize',
      'llama-completion',
    ]) {
      if (!File('${tools.path}/$name').existsSync()) return false;
    }
    if (!Directory('${tools.path}/lib').existsSync()) return false;
    final File info = File('${tools.path}/BUILD_INFO');
    if (!info.existsSync()) return false;
    final List<String> fields = info.readAsStringSync().trim().split(
      RegExp(r'\s+'),
    );
    return fields.length >= 2 &&
        fields[0] == LocalTrainer.llamaCppCommit &&
        fields[1] == LocalTrainer.toolchainRevision;
  }

  Map<String, dynamic> trainerStatus() {
    final bool installed = trainerInstalledFor(store);
    final File info = File('${store.sub('sandbox').path}/tools/BUILD_INFO');
    return <String, dynamic>{
      'installed': installed,
      'installing': _trainerInstall != null,
      'binary': LocalTrainer.binaryPath,
      'commit': info.existsSync()
          ? info.readAsStringSync().trim()
          : (installed ? 'unknown' : ''),
      'toolchain_revision': LocalTrainer.toolchainRevision,
      if (installed) 'bytes': trainerBinaryFor(store).lengthSync(),
    };
  }

  Future<Map<String, dynamic>> ensureTrainer({int timeoutSeconds = 1800}) {
    final Future<Map<String, dynamic>>? pending = _trainerInstall;
    if (pending != null) return pending;
    if (trainerInstalledFor(store)) {
      return Future<Map<String, dynamic>>.value(<String, dynamic>{
        'ok': true,
        'already_installed': true,
        ...trainerStatus(),
      });
    }
    final Future<Map<String, dynamic>> future = _installTrainer(
      timeoutSeconds: timeoutSeconds,
    );
    _trainerInstall = future;
    return future.whenComplete(() => _trainerInstall = null);
  }

  Future<Map<String, dynamic>> _installTrainer({
    required int timeoutSeconds,
  }) async {
    if (!installed) {
      return <String, dynamic>{
        'ok': false,
        'error': 'Linux 沙箱尚未就绪，无法编译训练器',
        ...trainerStatus(),
      };
    }

    final int jobs =
        int.tryParse(
          Platform.environment['TANGRAM_SANDBOX_BUILD_JOBS'] ?? '',
        ) ??
        2;
    final Map<String, dynamic>? result = await run(
      LocalTrainer.buildInstallCommand(jobs: jobs),
      '.',
      timeout: Duration(seconds: timeoutSeconds.clamp(300, 3600)),
    );
    final String output = result == null
        ? ''
        : '${result['stdout'] ?? ''}\n${result['error'] ?? ''}';
    final bool ready =
        trainerInstalledFor(store) &&
        output.contains('TGA_TRAINER_READY') &&
        result?['exit_code'] == 0;
    return <String, dynamic>{
      'ok': ready,
      'error': ready ? '' : '训练器编译/安装失败，请查看真实编译日志；未生成可用训练器',
      'detail': _tail(output),
      'elapsed_ms': result?['elapsed_ms'],
      ...trainerStatus(),
    };
  }

  static String _tail(String text) {
    final String value = text.trim();
    return value.length <= 12000
        ? value
        : value.substring(value.length - 12000);
  }

  void _extractTar(Uint8List tar, Directory dest) {
    if (!dest.existsSync()) dest.createSync(recursive: true);
    final String destPath = dest.path;
    int off = 0;
    final int len = tar.length;
    String? pendingLongName;
    final Map<String, String> written = <String, String>{};

    String readStr(int s, int n) {
      int end = s;
      final lim = s + n;
      while (end < lim && tar[end] != 0) {
        end += 1;
      }
      return utf8.decode(tar.sublist(s, end), allowMalformed: true);
    }

    int readOctal(int s, int n) {
      final t = readStr(s, n).trim();
      return t.isEmpty ? 0 : int.parse(t, radix: 8);
    }

    while (off + 512 <= len) {
      if (tar[off] == 0) break;
      final String name0 = readStr(off, 100);
      final int size = readOctal(off + 124, 12);
      final String type = String.fromCharCode(tar[off + 156]);
      final String link = readStr(off + 157, 100);
      final String magic = readStr(off + 257, 6);
      final String prefix = magic == 'ustar' ? readStr(off + 345, 155) : '';
      final dataStart = off + 512;
      final blocks = (size + 511) ~/ 512;
      off = dataStart + blocks * 512;

      if (type == 'L') {
        pendingLongName = utf8
            .decode(
              tar.sublist(dataStart, dataStart + size),
              allowMalformed: true,
            )
            .replaceAll('\x00', '')
            .trim();
        continue;
      }
      if (type == 'x' || type == 'g') {
        final rec = utf8.decode(
          tar.sublist(dataStart, dataStart + size),
          allowMalformed: true,
        );
        for (final part in rec.split('\n')) {
          final eq = part.indexOf('=');
          if (eq > 0 && part.substring(0, eq).trim() == 'path') {
            pendingLongName = part.substring(eq + 1).trim();
          }
        }
        continue;
      }

      String name =
          pendingLongName ?? (prefix.isEmpty ? name0 : '$prefix/$name0');
      pendingLongName = null;
      name = _clean(name);
      if (name.isEmpty) continue;

      if (type == '5') {
        final d = Directory('$destPath/$name');
        if (!d.existsSync()) d.createSync(recursive: true);
        continue;
      }
      final parent = Directory(
        '$destPath/${name.contains('/') ? name.substring(0, name.lastIndexOf('/')) : ''}',
      );
      if (!parent.existsSync()) parent.createSync(recursive: true);

      switch (type) {
        case '0':
        case '7':
        case '':
          final f = File('$destPath/$name');
          f.writeAsBytesSync(tar.sublist(dataStart, dataStart + size));
          written[name] = f.path;
          break;
        case '1':
          final src = written[_clean(link)];
          if (src != null && File(src).existsSync()) {
            File(src).copySync('$destPath/$name');
          } else {
            final f = File('$destPath/$name');
            f.writeAsBytesSync(tar.sublist(dataStart, dataStart + size));
            written[name] = f.path;
          }
          break;
        case '2':
          final l = Link('$destPath/$name');
          if (l.existsSync()) l.deleteSync();
          l.createSync(link);
          break;
        default:
          break;
      }
    }
  }

  static String _clean(String raw) {
    var n = raw.replaceAll('\\', '/');
    while (n.startsWith('./') || n.startsWith('/')) {
      n = n.startsWith('./') ? n.substring(2) : n.substring(1);
    }
    final segs = <String>[];
    for (final s in n.split('/')) {
      if (s.isEmpty || s == '.') continue;
      if (s == '..') return '';
      segs.add(s);
    }
    return segs.join('/');
  }
}
