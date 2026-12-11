import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/gguf_probe.dart';
import 'package:tangram/harness/local_inference.dart';
import 'package:tangram/harness/store.dart';

void main() {
  test('真实 MTP 在引擎加载前被 LocalInference 拒绝', () async {
    final String path = Platform.environment['TGA_TEST_MTP_HEAD'] ?? '';
    if (path.isEmpty || !File(path).existsSync()) {
      markTestSkipped('设置 TGA_TEST_MTP_HEAD 指向真实 MTP 文件头');
      return;
    }
    final Directory tmp = await Directory.systemTemp.createTemp('tga_mtp_load_');
    addTearDown(() async {
      await LocalInference.instance.dispose();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    HarnessStore.overrideForTest(tmp);
    final Stopwatch probeWatch = Stopwatch()..start();
    final String? direct = await validateMainGguf(File(path));
    probeWatch.stop();
    stderr.writeln('ROLE_GUARD direct ${probeWatch.elapsedMilliseconds}ms: $direct');
    expect(direct, contains('MTP/DFlash'));
    final Stopwatch loadWatch = Stopwatch()..start();
    final String? error = await LocalInference.instance.load(path);
    loadWatch.stop();
    stderr.writeln('ROLE_GUARD load ${loadWatch.elapsedMilliseconds}ms: $error');
    expect(error, contains('MTP/DFlash'));
    expect(LocalInference.instance.isLoaded, isFalse);
  });
}
