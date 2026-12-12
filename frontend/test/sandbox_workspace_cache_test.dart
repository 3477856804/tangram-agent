import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/proot_sandbox.dart';

void main() {
  test('工作区映射缓存键同时包含 mtime 与大小', () {
    final missing = FileStat.statSync('/definitely/not/a/workspace-mapping.json');
    expect(ProotSandbox.workspaceMappingSignature(missing), 'missing');

    final tmp = Directory.systemTemp.createTempSync('tga_mapping_sig_');
    addTearDown(() => tmp.delete(recursive: true));
    final file = File('${tmp.path}/workspace_mappings.json')
      ..writeAsStringSync('[]');
    final first = file.statSync();
    final signature = ProotSandbox.workspaceMappingSignature(first);
    expect(signature, contains(':2'));

    file.writeAsStringSync(
      '[{"id":"shared","host_path":"/tmp","enabled":true}]',
    );
    final second = file.statSync();
    expect(
      ProotSandbox.workspaceMappingSignature(second),
      isNot(signature),
    );
  });
}
