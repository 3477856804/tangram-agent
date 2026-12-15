import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/proot_sandbox.dart';

void main() {
  test('训练线程采用保守策略并拒绝 shell 注入式覆盖值', () {
    expect(ProotSandbox.trainingThreads(<String, String>{}, 64), '4');
    expect(
      ProotSandbox.trainingThreads(<String, String>{}, 64, availableCores: 2),
      '1',
    );
    expect(
      ProotSandbox.trainingThreads(<String, String>{}, 64, availableCores: 4),
      '2',
    );
    expect(
      ProotSandbox.trainingThreads(<String, String>{
        'TANGRAM_SANDBOX_TRAIN_THREADS': '3',
      }, 2),
      '3',
    );
    for (final String bad in <String>[
      '0',
      '-1',
      '65',
      '1; rm -rf /',
      '\$(id)',
      '1 2',
    ]) {
      expect(
        ProotSandbox.trainingThreads(<String, String>{
          'TANGRAM_SANDBOX_TRAIN_THREADS': bad,
        }, 8),
        '4',
        reason: bad,
      );
    }
  });

  test('解析 cgroup v2、v1 与无配额', () {
    final Directory root = Directory.systemTemp.createTempSync(
      'tga-cpu-cgroup-r51-',
    );
    addTearDown(() => root.delete(recursive: true));

    File('${root.path}/cpu.max').writeAsStringSync('200000 100000\n');
    expect(ProotSandbox.cgroupCpuLimit(root: root.path), 2);
    File('${root.path}/cpu.max').writeAsStringSync('max 100000\n');
    Directory('${root.path}/cpu').createSync();
    File('${root.path}/cpu/cpu.cfs_quota_us').writeAsStringSync('300000\n');
    File('${root.path}/cpu/cpu.cfs_period_us').writeAsStringSync('100000\n');
    expect(ProotSandbox.cgroupCpuLimit(root: root.path), 3);
    File('${root.path}/cpu/cpu.cfs_quota_us').writeAsStringSync('-1\n');
    expect(ProotSandbox.cgroupCpuLimit(root: root.path), isNull);
  });

  test('可用 CPU 取报告值、亲和性和 cgroup 配额的最小值', () {
    final Directory root = Directory.systemTemp.createTempSync(
      'tga-cpu-affinity-r51-',
    );
    addTearDown(() => root.delete(recursive: true));
    File('${root.path}/self/status')
      ..createSync(recursive: true)
      ..writeAsStringSync('Name: test\nCpus_allowed_list: 0-3,8,10-11\n');
    Directory('${root.path}/cgroup').createSync();
    File('${root.path}/cgroup/cpu.max').writeAsStringSync('200000 100000\n');

    expect(
      ProotSandbox.availableCpuCount(
        reportedCores: 64,
        procRoot: root.path,
        cgroupRoot: '${root.path}/cgroup',
      ),
      2,
    );
    File('${root.path}/cgroup/cpu.max').writeAsStringSync('max 100000\n');
    expect(
      ProotSandbox.availableCpuCount(
        reportedCores: 64,
        procRoot: root.path,
        cgroupRoot: '${root.path}/cgroup',
      ),
      7,
    );
  });
}
