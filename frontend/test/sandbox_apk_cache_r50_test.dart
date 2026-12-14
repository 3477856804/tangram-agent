import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/qq_sandbox.dart';
import 'package:tangram/harness/sandbox_provider.dart';

class _FakeRunner implements QqShellRunner {
  final List<String> commands = <String>[];
  int nodeChecks = 0;

  @override
  Future<Map<String, dynamic>> runOnce(
    String command, {
    String cwd = '.',
  }) async {
    commands.add(command);
    if (command == 'node --version') {
      nodeChecks++;
      if (nodeChecks == 1) {
        return <String, dynamic>{'ok': false, 'stdout': ''};
      }
      return <String, dynamic>{'ok': true, 'stdout': 'v22.0.0'};
    }
    return <String, dynamic>{'ok': true, 'stdout': ''};
  }

  @override
  Future<QqShellProc> startDaemon(
    String command, {
    String cwd = '.',
    Map<String, String>? env,
  }) async => _FakeProc();
}

class _FakeProc implements QqShellProc {
  @override
  bool alive = true;

  @override
  int? exitCode;

  @override
  String get output => '';

  @override
  Future<void> kill() async {
    alive = false;
  }
}

void main() {
  test('APK 安装使用持久缓存且失败后刷新索引', () {
    final command = SandboxPackageCommands.apkInstall(<String>[
      'ffmpeg',
      'python3',
      'py3-pip',
    ]);
    expect(command, startsWith("mkdir -p '/workspace/cache/apk' &&"));
    expect(command, contains("apk add --cache-dir '/workspace/cache/apk'"));
    expect(command, contains("'ffmpeg' 'python3' 'py3-pip'"));
    expect(command, contains('else apk update'));
    expect(command.indexOf('apk update'), greaterThan(command.indexOf('else')));
    expect(command, isNot(contains('--no-cache')));
  });

  test('包名和缓存路径经过 shell 引用', () {
    final command = SandboxPackageCommands.apkInstall(<String>[
      'nodejs;rm -rf /',
    ], cacheDir: "/tmp/cache'quote");
    expect(command, contains("'/tmp/cache'\\''quote'"));
    expect(command, contains("'nodejs;rm -rf /'"));
  });

  test('QQ 缺 Node 时执行同一缓存安装命令', () async {
    final runner = _FakeRunner();
    final controller = QqSandboxController(
      runner: runner,
      profileDir: Directory.systemTemp,
    );
    final result = await controller.start();
    expect(result['ok'], isTrue, reason: '$result');
    final install = runner.commands.firstWhere(
      (String c) => c.contains('nodejs'),
    );
    expect(install, contains(SandboxPackageCommands.nodePackages()));
    expect(install, contains('command -v apk'));
    expect(install, contains('command -v apt-get'));
    await controller.cancel();
  });
}
