import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nested/nested.dart';
import 'package:provider/provider.dart';
import 'package:tangram/bridge/backend_client.dart';
import 'package:tangram/bridge/bridge_protocol.dart';
import 'package:tangram/harness/store.dart';
import 'package:tangram/services/model_registry.dart';
import 'package:tangram/ui/pages/tga_training_page.dart';

/// 只提供训练页初始化所需的真实控制协议，不启动完整 Agent 内核。
class _FakeClient extends BackendClient {
  @override
  Future<BridgeEnvelope> sendControl(String topic, Map<String, dynamic> payload) async {
    if (topic == 'distill' && payload['action'] == 'describe') {
      return BridgeEnvelope.control(topic, <String, dynamic>{
        'ok': true,
        'data': <String, dynamic>{
          'harness': <String, dynamic>{
            'dialog_turns': 6,
            'distill_pairs': 3,
            'distill_min_pairs': 3,
          },
        },
      });
    }
    return BridgeEnvelope.control(topic, <String, dynamic>{'ok': false});
  }
}

void main() {
  late final Directory dir;
  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('tga_training_ui_');
    HarnessStore.overrideForTest(dir);
  });
  tearDownAll(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  testWidgets('训练页呈现真实 SFT 卡片且无布局溢出', (tester) async {
    late ModelRegistry registry;
    await tester.runAsync(() async {
      final store = await HarnessStore.instance();
      registry = await ModelRegistry.forTest(store);
    });
    final client = _FakeClient();
    await tester.pumpWidget(MultiProvider(
      providers: <SingleChildWidget>[
        Provider<BackendClient>.value(value: client),
        ChangeNotifierProvider<ModelRegistry>.value(value: registry),
      ],
      child: const MaterialApp(home: Scaffold(body: TgaTrainingPage())),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('训练设置'), findsOneWidget);
    expect(find.text('知识蒸馏'), findsOneWidget);
    expect(find.textContaining('可蒸馏问答 3 对'), findsOneWidget);
    expect(find.textContaining('JSON 知识条目'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.scrollUntilVisible(
      find.text('本地模型训练'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('本地模型训练'), findsOneWidget);
    expect(find.text('SFT · GGUF'), findsOneWidget);
    expect(find.text('开始训练'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
