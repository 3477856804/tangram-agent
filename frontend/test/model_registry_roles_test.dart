import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/store.dart';
import 'package:tangram/services/model_registry.dart';

void main() {
  late Directory tmp;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tga_registry_roles_');
    HarnessStore.overrideForTest(tmp);
    await Directory('${tmp.path}/downloads').create(recursive: true);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('辅助权重保留在本地列表，但不进入聊天主模型选择器', () async {
    final File mtp = File('${tmp.path}/downloads/mtp-Qwen4-Q5_K.gguf');
    final File mmproj = File('${tmp.path}/downloads/mmproj-vision.gguf');
    final File second = File(
      '${tmp.path}/downloads/Qwen4-00002-of-00002.gguf',
    );
    final File main = File('${tmp.path}/downloads/Qwen2.5-0.5B.gguf');
    for (final File f in <File>[mtp, mmproj, second, main]) {
      await f.writeAsBytes(<int>[1, 2, 3]);
    }

    final HarnessStore store = await HarnessStore.instance();
    await store.writeJson('model_registry.json', <String, dynamic>{
      'selected_id': 'local:mtp-Qwen4-Q5_K.gguf',
      'selected_path': mtp.path,
    });
    final ModelRegistry registry = await ModelRegistry.forTest(store);

    expect(registry.localEntries, hasLength(4));
    expect(
      registry.localEntries.firstWhere((ModelEntry e) => e.path == mtp.path)
          .canRunAlone,
      isFalse,
    );
    expect(
      registry.entries.where(
        (ModelEntry e) => <String>[mtp.path, mmproj.path, second.path]
            .contains(e.path),
      ),
      isEmpty,
    );
    expect(registry.entries.any((ModelEntry e) => e.path == main.path), isTrue);
    expect(registry.selectedId, kBuiltinEngine.id);
    expect(registry.selected.path, isNull);
  });

  test('setSelected 不把辅助文件保存为当前聊天模型', () async {
    final File mtp = File('${tmp.path}/downloads/mtp-model.gguf');
    await mtp.writeAsBytes(<int>[1]);
    final HarnessStore store = await HarnessStore.instance();
    final ModelRegistry registry = await ModelRegistry.forTest(store);
    final String id = registry.localEntries.single.id;

    await registry.setSelected(id);
    expect(registry.selectedId, kBuiltinEngine.id);
    final Map<String, dynamic> persisted = await store.readJson(
      'model_registry.json',
    );
    expect(persisted['selected_id'], kBuiltinEngine.id);
    expect(persisted['selected_path'] ?? '', '');
  });
}
