import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/proot_sandbox.dart';

void main() {
  test('从 /proc stat 正确建立父子关系并汇总递归子孙', () {
    final Map<int, int> parents = SandboxProcessTree.parentPids();
    expect(parents[pid], isNotNull, reason: '测试进程自身应可见');
    final Set<int> tree = SandboxProcessTree.descendants(pid);
    expect(tree, contains(pid));
    final int? rss = SandboxProcessTree.rssKibForPid(pid);
    expect(rss, isNotNull);
    expect(rss, greaterThan(0));
  }, skip: !Directory('/proc').existsSync() ? '当前平台没有 /proc' : false);

  test('构造的 proc fixture 能识别含空格/右括号的 comm', () async {
    final Directory proc = await Directory.systemTemp.createTemp('tga_proc_');
    addTearDown(() => proc.delete(recursive: true));
    Directory('${proc.path}/100').createSync();
    File('${proc.path}/100/stat').writeAsStringSync(
      '100 (weird ) comm) S 1 100 100 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 1 1 1 1\n',
    );
    Directory('${proc.path}/200').createSync();
    File('${proc.path}/200/stat').writeAsStringSync(
      '200 (child) S 100 200 200 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 1 1 1 1\n',
    );
    Directory('${proc.path}/300').createSync();
    File('${proc.path}/300/stat').writeAsStringSync(
      '300 (grandchild) S 200 300 300 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 1 1 1 1\n',
    );
    Directory('${proc.path}/400').createSync();
    File('${proc.path}/400/stat').writeAsStringSync(
      '400 (unrelated) S 1 400 400 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 1 1 1 1\n',
    );
    expect(SandboxProcessTree.descendants(100, procRoot: proc.path),
        <int>{100, 200, 300});
    File('${proc.path}/200/status').writeAsStringSync('Name: child\nVmRSS:\t  2048 kB\n');
    expect(SandboxProcessTree.rssKibForPid(200, procRoot: proc.path), 2048);
    expect(SandboxProcessTree.rssKibForPid(999999, procRoot: proc.path), isNull);
  });
}
