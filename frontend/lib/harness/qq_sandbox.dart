import 'dart:async';
import 'dart:io';

import 'sandbox_provider.dart';

abstract class QqShellRunner {
  Future<Map<String, dynamic>> runOnce(String command, {String cwd = '.'});

  Future<QqShellProc> startDaemon(
    String command, {
    String cwd = '.',
    Map<String, String>? env,
  });
}

abstract class QqShellProc {
  String get output;
  bool get alive;
  int? get exitCode;
  Future<void> kill();
}

class QqSandboxController {
  QqSandboxController({required this.runner, required this.profileDir});

  final QqShellRunner runner;

  final Directory profileDir;

  QqShellProc? _proc;
  String _lastQr = '';

  static final RegExp _urlRe = RegExp(r'https?://\S+');
  static final List<String> _bindHints = <String>[
    'bind',
    'qbot',
    'qq.com',
    'qzone',
  ];

  static final List<String> _confirmHints = <String>[
    '绑定成功',
    'bind success',
    '登录成功',
    '绑定完成',
    '已连接',
    'already logged',
    'login success',
    'success',
  ];

  Future<Map<String, dynamic>> start() async {
    final nodeCheck = await runner.runOnce('node --version', cwd: '.');
    final nodeOk =
        nodeCheck['ok'] == true &&
        (nodeCheck['stdout'] ?? '').toString().trim().isNotEmpty;
    if (!nodeOk) {
      onLog?.call('[qq-sandbox] 沙箱未检测到 Node.js，尝试就地安装…');
      await runner.runOnce(
        'if command -v apk >/dev/null 2>&1; then '
        '${SandboxPackageCommands.nodePackages()}; '
        'elif command -v apt-get >/dev/null 2>&1; then '
        'apt-get install -y nodejs npm; fi',
        cwd: '.',
      );
      final re = await runner.runOnce('node --version', cwd: '.');
      final ok2 =
          re['ok'] == true && (re['stdout'] ?? '').toString().trim().isNotEmpty;
      if (!ok2) {
        return <String, dynamic>{
          'ok': false,
          'error':
              '沙箱里没有 Node.js，无法运行腾讯官方 dsh-qqbot。'
              '请先在「沙箱（SSH / Debian 扩展包）」里安装 Node.js：'
              '安卓执行 `apk add nodejs npm`，桌面执行 `apt install nodejs npm` 或 '
              '前往 nodejs.org 安装后重试。本应用不会伪造扫码二维码。',
        };
      }
    }

    const String cmd =
        'export NPM_CONFIG_YES=true; '
        'npx -y @deepseek-ai/dsh plugin --profile qqbot '
        'add @tencent-connect/dsh-qqbot >/dev/null 2>&1; '
        'npx -y @deepseek-ai/dsh --profile qqbot';
    try {
      _proc = await runner.startDaemon(
        cmd,
        cwd: '.',
        env: <String, String>{'NPM_CONFIG_YES': 'true'},
      );
      onLog?.call('[qq-sandbox] dsh 已启动，等待终端输出扫码二维码…');
    } on Object catch (e) {
      return <String, dynamic>{'ok': false, 'error': '启动 dsh 失败：$e'};
    }
    return <String, dynamic>{
      'ok': true,
      'active': true,
      'connector': 'qq',
      'status': 'waiting',
    };
  }

  Map<String, dynamic> poll() {
    final proc = _proc;
    if (proc == null) {
      return <String, dynamic>{'active': false, 'status': 'idle'};
    }
    final String out = proc.output;

    String? qr = _pickQr(out);
    if (qr != null) _lastQr = qr;

    final bool confirmed = _confirmHints.any(
      (String h) => out.toLowerCase().contains(h.toLowerCase()),
    );
    if (confirmed) {
      return <String, dynamic>{
        'active': true,
        'status': 'confirmed',
        if (_lastQr.isNotEmpty) 'qr_content': _lastQr,
      };
    }

    if (!proc.alive) {
      return <String, dynamic>{
        'active': false,
        'status': 'error',
        'error':
            'dsh 进程已退出（exit=${proc.exitCode}），未检测到扫码绑定。'
            '尾部输出：\n${_tail(out)}',
      };
    }

    return <String, dynamic>{
      'active': true,
      'status': 'waiting',
      if (_lastQr.isNotEmpty) 'qr_content': _lastQr,
      'expires_in': 300,
    };
  }

  Future<Map<String, dynamic>> cancel() async {
    await _proc?.kill();
    _proc = null;
    _lastQr = '';
    return <String, dynamic>{'ok': true, 'active': false, 'status': 'idle'};
  }

  static String? _pickQr(String s) {
    final List<String> urls = _urlRe
        .allMatches(s)
        .map((Match m) => _trimUrl(m.group(0)!))
        .where((String u) => u.isNotEmpty)
        .toList();
    if (urls.isEmpty) return null;
    for (final String u in urls) {
      if (_bindHints.any((String h) => u.toLowerCase().contains(h))) return u;
    }
    return urls.first;
  }

  static String _trimUrl(String u) {
    String v = u;
    while (v.isNotEmpty && '.,);]}\'"'.contains(v[v.length - 1])) {
      v = v.substring(0, v.length - 1);
    }
    return v;
  }

  static String _tail(String s, [int n = 1000]) =>
      s.length <= n ? s : s.substring(s.length - n);

  void Function(String line)? onLog;
}
