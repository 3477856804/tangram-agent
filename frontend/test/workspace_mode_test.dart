import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/store.dart';
import 'package:tangram/harness/workspace_mode.dart';

/// 工作区来源 / 本机电脑 / 桌面操控降级的真实回归。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late HarnessStore store;
  late EmbeddedBackend backend;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tangram_workspace_test_');
    for (final String sub in <String>[
      'models',
      'plugins',
      'work',
      'downloads',
      'sandbox',
    ]) {
      await Directory('${tmp.path}/$sub').create(recursive: true);
    }
    HarnessStore.overrideForTest(tmp);
    store = await HarnessStore.instance();
    backend = EmbeddedBackend.forTest(store);
  });

  tearDown(() async {
    await backend.dispose();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<Map<String, dynamic>> control(
    String action, [
    Map<String, dynamic> extra = const <String, dynamic>{},
  ]) async {
    final reply = await backend.dispatch('workspace', <String, dynamic>{
      'action': action,
      ...extra,
    });
    return reply.payload;
  }

  test('本机电脑：真实命令执行 + 本机目录读写', () async {
    final Map<String, dynamic> status = await control('status');
    expect(status['ok'], true);
    expect(status['mode'], 'local');
    final Map<String, dynamic> platform = (status['platform'] as Map)
        .cast<String, dynamic>();
    expect(platform['local_computer']['supported'], isTrue);

    final Map<String, dynamic> run = await backend
        .dispatch('shell', <String, dynamic>{
          'command': 'echo workspace-local-ok',
        })
        .then((dynamic r) => r.payload as Map<String, dynamic>);
    expect(run['ok'], true, reason: '${run['error']}');
    expect(run['stdout'].toString(), contains('workspace-local-ok'));

    final Directory dir = Directory('${tmp.path}/host files');
    await dir.create();
    final File src = File('${dir.path}/read.txt');
    await src.writeAsString('read-from-host');

    final Map<String, dynamic> read = await backend
        .dispatch('shell', <String, dynamic>{
          'cwd': dir.path,
          'command': Platform.isWindows ? 'type read.txt' : 'cat "${src.path}"',
        })
        .then((dynamic r) => r.payload as Map<String, dynamic>);
    expect(read['ok'], true, reason: '${read['error']}');
    expect(read['stdout'].toString(), contains('read-from-host'));

    final File out = File('${dir.path}/write.txt');
    final Map<String, dynamic> write = await backend
        .dispatch('shell', <String, dynamic>{
          'cwd': dir.path,
          'command': Platform.isWindows ? 'echo write-from-model > write.txt' : 'echo write-from-model > "${out.path}"',
        })
        .then((dynamic r) => r.payload as Map<String, dynamic>);
    expect(write['ok'], true, reason: '${write['error']}');
    expect(await out.exists(), isTrue);
    expect((await out.readAsString()).trim(), 'write-from-model');
  });

  test('工作区选择：切回本机成功；沙箱不可用时明确报错不假装', () async {
    final Map<String, dynamic> local = await control('set', <String, dynamic>{
      'mode': 'local',
    });
    expect(local['ok'], true);
    expect(local['mode'], 'local');

    final Map<String, dynamic> sandbox = await control('set', <String, dynamic>{
      'mode': 'sandbox',
    });
    if (sandbox['ok'] == true) {
      expect(sandbox['mode'], 'sandbox');
      expect(sandbox['status']['provider'], 'proot');
    } else {
      expect(sandbox['error'].toString(), isNotEmpty);
      // 失败时不保存选择，仍是本机电脑，且错误可操作。
      final Map<String, dynamic> after = await control('status');
      expect(after['mode'], 'local');
    }
  });

  test('桌面操控：能力探测如实返回；不支持时给出明确降级原因', () async {
    final Map<String, dynamic> caps = await control('desktop_capabilities');
    expect(caps['ok'], true);
    expect(caps['focus_steal'], false);
    final Map<String, dynamic> platform = WorkspacePlatform.capabilities();
    expect(platform['platform'], isNotEmpty);
    if (caps['supported'] != true || caps['permission'] != 'granted') {
      expect(caps['reason'].toString(), isNotEmpty);
    }
  });

  test('应用启动：非 Android 明确拒绝，不假装成功', () async {
    final Map<String, dynamic> r = await control(
      'launch_app',
      <String, dynamic>{'package': 'com.example.demo'},
    );
    expect(r['ok'], false);
    expect(r['error'].toString(), isNotEmpty);
  });
}
