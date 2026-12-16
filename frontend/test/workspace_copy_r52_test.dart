import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/proot_sandbox.dart';
import 'package:tangram/harness/workspace_copy.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('tga-copy-r52-');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('文件复制返回真实字节数', () async {
    final File source = File('${root.path}/a.txt')
      ..writeAsStringSync('hello-copy');
    final result = await WorkspaceCopy.copy(
      root: root.path,
      source: source.path,
      destination: '${root.path}/nested/b.txt',
    );
    expect(result['ok'], isTrue, reason: '$result');
    expect(result['files'], 1);
    expect(result['bytes'], 10);
    expect(File('${root.path}/nested/b.txt').readAsStringSync(), 'hello-copy');
  });

  test('目录递归复制到已存在目录时保留源目录名', () async {
    Directory('${root.path}/src/sub').createSync(recursive: true);
    File('${root.path}/src/one.txt').writeAsStringSync('one');
    File('${root.path}/src/sub/two.bin').writeAsBytesSync(<int>[1, 2, 3]);
    Directory('${root.path}/dest').createSync();

    final result = await WorkspaceCopy.copy(
      root: root.path,
      source: '${root.path}/src',
      destination: '${root.path}/dest',
    );
    expect(result['ok'], isTrue, reason: '$result');
    expect(result['files'], 2);
    expect(result['directories'], 2);
    expect(File('${root.path}/dest/src/sub/two.bin').readAsBytesSync(), <int>[
      1,
      2,
      3,
    ]);
  });

  test('阻止目录复制到自身内部且不创建目标', () async {
    Directory('${root.path}/src/sub').createSync(recursive: true);
    File('${root.path}/src/a').writeAsStringSync('a');
    final result = await WorkspaceCopy.copy(
      root: root.path,
      source: '${root.path}/src',
      destination: '${root.path}/src/inside',
    );
    expect(result['ok'], isFalse);
    expect(result['error'], contains('自身或其子目录'));
    expect(Directory('${root.path}/src/inside').existsSync(), isFalse);
  });

  test('拒绝源和目标符号链接以及越界路径', () async {
    final File outside = File('${root.path}-outside.txt')
      ..writeAsStringSync('secret');
    addTearDown(() {
      if (outside.existsSync()) outside.deleteSync();
    });
    Link('${root.path}/source-link').createSync(outside.path);
    final linkedSource = await WorkspaceCopy.copy(
      root: root.path,
      source: '${root.path}/source-link',
      destination: '${root.path}/copied.txt',
    );
    expect(linkedSource['ok'], isFalse);
    expect(File('${root.path}/copied.txt').existsSync(), isFalse);

    Directory('${root.path}/real').createSync();
    Link('${root.path}/dest-link').createSync(outside.parent.path);
    final linkedDestination = await WorkspaceCopy.copy(
      root: root.path,
      source: '${root.path}/real',
      destination: '${root.path}/dest-link',
    );
    expect(linkedDestination['ok'], isFalse);

    final escape = await WorkspaceCopy.copy(
      root: root.path,
      source: outside.path,
      destination: '${root.path}/escape.txt',
    );
    expect(escape['ok'], isFalse);
    expect(escape['error'], contains('越界'));
  });

  test('缓存环境提供持久临时目录', () {
    final env = ProotSandbox.cacheEnvironment('/workspace/cache');
    expect(env['TMPDIR'], '/workspace/cache/tmp');
  });
}
