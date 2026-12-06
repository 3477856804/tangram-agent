import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/store.dart';

/// Forma3D 最小闭环：一句描述 → 网格 → OBJ/STL → 四视角 PNG → 自检。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late HarnessStore store;
  late EmbeddedBackend backend;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tangram_forma3d_test_');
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
    final reply = await backend.dispatch('forma3d', <String, dynamic>{
      'action': action,
      ...extra,
    });
    return reply.payload;
  }

  test('真实服务：描述生成网格、导出文件、四视角渲染与自查', () async {
    final Map<String, dynamic> st = await control('status');
    if (st['available'] != true) {
      // 没有 Node/脚本时明确跳过，而不是伪造通过。
      markTestSkipped('Forma3D 不可用：${st['reason']}');
      return;
    }

    final Map<String, dynamic> r = await control('generate', <String, dynamic>{
      'prompt': '一个带中心孔的齿轮',
    });
    expect(r['ok'], true, reason: '${r['error']}');
    expect(r['template'], 'gear');
    expect(r['stats']['triangles'], greaterThan(100));
    expect(r['self_check']['ok'], true, reason: '${r['self_check']['issues']}');

    final Map<String, dynamic> files = (r['files'] as Map)
        .cast<String, dynamic>();
    for (final String key in <String>['obj', 'stl']) {
      final File f = File(files[key].toString());
      expect(await f.exists(), true, reason: '$key 不存在');
      expect(await f.length(), greaterThan(64));
    }
    final List<dynamic> previews = r['previews'] as List;
    expect(previews.length, 4);
    for (final dynamic p in previews) {
      final File f = File((p as Map)['path'].toString());
      expect(await f.exists(), true);
      final List<int> head = await f.openRead(0, 8).first;
      expect(head.take(4).toList(), <int>[0x89, 0x50, 0x4e, 0x47]);
    }

    // 修改链路：对刚生成的 OBJ 做缩放/旋转，重新导出并自检。
    final Map<String, dynamic> t = await control('transform', <String, dynamic>{
      'source': files['obj'],
      'scale': 1.5,
      'rotate_y': 30,
      'name': 'gear_scaled',
    });
    expect(t['ok'], true, reason: '${t['error']}');
    expect(t['self_check']['ok'], true);
    expect((t['previews'] as List).length, 4);
  });
}
