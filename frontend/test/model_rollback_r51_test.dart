import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/harness/embedded_backend.dart';
import 'package:tangram/harness/store.dart';
import 'package:tangram/services/model_registry.dart';

void main() {
  late Directory root;
  late HarnessStore store;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('tga-rollback-r51-');
    for (final String dir in <String>['models', 'downloads']) {
      Directory('${root.path}/$dir').createSync(recursive: true);
    }
    HarnessStore.overrideForTest(root);
    store = HarnessStore.instanceSyncForTest();
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<File> weight(String name, {bool valid = true}) async {
    final File file = File('${root.path}/models/$name');
    final Uint8List bytes = Uint8List(32 * 1024);
    if (valid) bytes.setAll(0, <int>[0x47, 0x47, 0x55, 0x46]);
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  test('注册表持久化真实切换点并能重新加载回滚项', () async {
    final File first = await weight('first.gguf');
    final File second = await weight('second.gguf');
    final ModelRegistry registry = await ModelRegistry.forTest(store);
    expect(registry.rollbackModel, isNull);

    await registry.setSelected('local:first.gguf');
    expect(registry.selected.path, first.path);
    expect(registry.rollbackModel, isNull);

    await registry.setSelected('local:second.gguf');
    expect(registry.selected.path, second.path);
    expect(registry.rollbackModel?.path, first.path);

    final ModelRegistry reloaded = await ModelRegistry.forTest(store);
    expect(reloaded.selected.path, second.path);
    expect(reloaded.rollbackModel?.id, 'local:first.gguf');

    await reloaded.setSelected(reloaded.rollbackModel!.id);
    expect(reloaded.selected.path, first.path);
    expect(reloaded.rollbackModel?.path, second.path);

    await reloaded.addCloud(
      name: 'private',
      apiBase: 'https://model.invalid/v1',
      apiKey: 'must-not-enter-history',
      modelId: 'secret-model',
    );
    final Map<String, dynamic> cfg = await store.readJson(
      'model_registry.json',
    );
    expect(cfg['previous_local']['path'], first.path);
    expect(cfg['previous_local'].containsKey('api_key'), isFalse);
    expect(
      cfg['previous_local'].toString(),
      isNot(contains('must-not-enter-history')),
    );
  });

  test('损坏或删除的历史权重不显示为可回滚', () async {
    final File first = await weight('first.gguf');
    await weight('second.gguf');
    final ModelRegistry registry = await ModelRegistry.forTest(store);
    await registry.setSelected('local:first.gguf');
    await registry.setSelected('local:second.gguf');
    await first.writeAsBytes(Uint8List(32 * 1024), flush: true);

    final ModelRegistry reloaded = await ModelRegistry.forTest(store);
    expect(reloaded.rollbackModel, isNull);

    final EmbeddedBackend backend = EmbeddedBackend.forTest(
      store,
      modelReleaser: () async {},
    );
    final Map<String, dynamic> reply = (await backend.dispatch(
      'model_route',
      <String, dynamic>{'action': 'list'},
    )).payload;
    expect(reply['rollback_available'], isFalse);
  });

  test('model_route 从无历史到真实切换、回滚并校验目标仍存在', () async {
    final File first = await weight('first.gguf');
    final File second = await weight('second.gguf');
    final EmbeddedBackend backend = EmbeddedBackend.forTest(
      store,
      modelReleaser: () async {},
    );

    Map<String, dynamic> reply = (await backend.dispatch(
      'model_route',
      <String, dynamic>{'action': 'rollback'},
    )).payload;
    expect(reply['ok'], isFalse);

    reply = (await backend.dispatch('model_route', <String, dynamic>{
      'action': 'activate',
      'path': first.path,
    })).payload;
    expect(reply['ok'], isTrue, reason: '$reply');
    reply = (await backend.dispatch('model_route', <String, dynamic>{
      'action': 'activate',
      'path': second.path,
    })).payload;
    expect(reply['ok'], isTrue, reason: '$reply');

    reply = (await backend.dispatch('model_route', <String, dynamic>{
      'action': 'list',
    })).payload;
    expect(reply['rollback_available'], isTrue);
    expect(reply['previous_local']['path'], first.path);

    reply = (await backend.dispatch('model_route', <String, dynamic>{
      'action': 'rollback',
    })).payload;
    expect(reply['ok'], isTrue, reason: '$reply');
    expect(reply['rollback'], isTrue);
    expect(reply['path'], first.path);
    Map<String, dynamic> cfg = await store.readJson('model_registry.json');
    expect(cfg['selected_path'], first.path);
    expect(cfg['previous_local']['path'], second.path);

    await second.delete();
    reply = (await backend.dispatch('model_route', <String, dynamic>{
      'action': 'rollback',
    })).payload;
    expect(reply['ok'], isFalse);
    expect(reply['error'], contains('版本池'));

    cfg = await store.readJson('model_registry.json');
    expect(cfg['selected_path'], first.path);
  });
}
