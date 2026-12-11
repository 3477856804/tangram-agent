import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/downloader.dart';
import 'package:tangram/harness/proot_sandbox.dart';
import 'package:tangram/harness/store.dart';

void main() {
  test('真实 proot 工具链可移植构建与 ccache 安装', () async {
    if (Platform.environment['TGA_LIVE'] != '1') {
      markTestSkipped('设置 TGA_LIVE=1 与 TGA_LIVE_STORE 后运行');
      return;
    }
    final root = Platform.environment['TGA_LIVE_STORE'] ?? '';
    if (root.isEmpty) fail('需要 TGA_LIVE_STORE');
    HarnessStore.overrideForTest(Directory(root));
    final store = await HarnessStore.instance();
    final sandbox = ProotSandbox(store, DownloadManager(store));
    expect(sandbox.installed, isTrue);
    final result = await sandbox.ensureTrainer(
      timeoutSeconds: int.tryParse(
            Platform.environment['TGA_LIVE_INSTALL_TIMEOUT'] ?? '',
          ) ??
          1800,
    );
    stdout.writeln('TGA_TOOLCHAIN_METRICS_BEGIN');
    stdout.writeln(const JsonEncoder.withIndent('  ').convert(result));
    stdout.writeln('TGA_TOOLCHAIN_METRICS_END');
    expect(result['ok'], isTrue, reason: result['detail']);
    expect(ProotSandbox.trainerInstalledFor(store), isTrue);
  }, timeout: const Timeout(Duration(minutes: 45)));
}
