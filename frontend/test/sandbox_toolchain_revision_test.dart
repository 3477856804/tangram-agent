import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/local_trainer.dart';
import 'package:tangram/harness/proot_sandbox.dart';
import 'package:tangram/harness/store.dart';

void main() {
  test('旧 CPU 指令集产物不会因文件存在而被误认为可复用', () async {
    final tmp = await Directory.systemTemp.createTemp('tga_toolchain_test_');
    addTearDown(() => tmp.delete(recursive: true));
    final tools = Directory('${tmp.path}/sandbox/tools');
    await Directory('${tools.path}/lib').create(recursive: true);
    for (final name in <String>[
      'llama-finetune',
      'llama-tokenize',
      'llama-completion',
    ]) {
      await File('${tools.path}/$name').writeAsBytes(<int>[1]);
    }
    final info = File('${tools.path}/BUILD_INFO');
    await info.writeAsString(LocalTrainer.llamaCppCommit);
    HarnessStore.overrideForTest(tmp);
    final store = await HarnessStore.instance();

    expect(ProotSandbox.trainerInstalledFor(store), isFalse);
    await info.writeAsString(
      '${LocalTrainer.llamaCppCommit} ${LocalTrainer.toolchainRevision}',
    );
    expect(ProotSandbox.trainerInstalledFor(store), isTrue);
    expect(LocalTrainer.buildInstallCommand(), contains('GGML_NATIVE=OFF'));
    expect(
      LocalTrainer.buildInstallCommand(),
      contains('GGML_CPU_ALL_VARIANTS=ON'),
    );
  });
}
