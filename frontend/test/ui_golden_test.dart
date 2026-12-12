
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:nested/nested.dart';
import 'package:provider/provider.dart';

import 'package:tangram/bridge/backend_client.dart';
import 'package:tangram/flai/core/theme/tangram_palette.dart';
import 'package:tangram/harness/store.dart';
import 'package:tangram/services/model_registry.dart';
import 'package:tangram/services/model_state.dart';
import 'package:tangram/services/persona_store.dart';
import 'package:tangram/services/sandbox.dart';
import 'package:tangram/services/sandbox_runtime.dart';
import 'package:tangram/ui/panels/agent_control_panel.dart';
import 'package:tangram/ui/panels/autonomy_panel.dart';
import 'package:tangram/ui/panels/code_workspace.dart';
import 'package:tangram/ui/panels/dependency_panel.dart';
import 'package:tangram/ui/panels/device_files_panel.dart';
import 'package:tangram/ui/panels/distill_panel.dart';
import 'package:tangram/ui/panels/identity_panel.dart';
import 'package:tangram/ui/panels/identity_settings_panel.dart';
import 'package:tangram/ui/panels/im_panel.dart';
import 'package:tangram/ui/panels/model_manager_panel.dart';
import 'package:tangram/ui/panels/plugin_panel.dart';

final String _fontDir =
    Platform.environment['TGA_UI_FONT_DIR'] ?? '/workspace/tga_build/fonts';
final String _outDir = Platform.environment['TGA_UI_OUT_DIR'] ??
    '${Directory.systemTemp.path}/tga_ui_screenshots';

Future<void> _loadFamily(String family, List<String> files) async {
  final List<String> existing =
      files.where((String f) => File(f).existsSync()).toList();
  if (existing.isEmpty) return;
  final FontLoader loader = FontLoader(family);
  for (final String f in existing) {
    loader.addFont(File(f)
        .readAsBytes()
        .then((Uint8List b) => ByteData.sublistView(b)));
  }
  await loader.load();
}

ThemeData _theme() {
  final ThemeData base = TangramTheme.light();

  return base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'Roboto'));
}

class TestEnv {
  late final BackendClient client;
  late final ModelState modelState;
  late final ModelRegistry registry;
  late final PersonaStore persona;
  late final SandboxView sandboxView;
  late final SandboxRuntime sandboxRuntime;

  Widget wrap(Widget child) => MultiProvider(
        providers: <SingleChildWidget>[
          Provider<BackendClient>.value(value: client),
          ChangeNotifierProvider<ModelState>.value(value: modelState),
          ChangeNotifierProvider<SandboxView>.value(value: sandboxView),
          ChangeNotifierProvider<PersonaStore>.value(value: persona),
          ChangeNotifierProvider<ModelRegistry>.value(value: registry),
          ChangeNotifierProvider<SandboxRuntime>.value(value: sandboxRuntime),
        ],
        child: child,
      );
}

Future<TestEnv> _createEnv(WidgetTester tester, Directory dataDir) async {
  final TestEnv env = TestEnv();

  await tester.runAsync(() async {
    HarnessStore.overrideForTest(dataDir);
    env.client = BackendClient(
      mode: BridgeMode.inProcess,

      requestTimeout: const Duration(milliseconds: 800),
    );
    await env.client.connect();
    final HarnessStore store = await HarnessStore.instance();
    env.registry = await ModelRegistry.forTest(store);
    env.modelState = ModelState();
    env.persona = PersonaStore();
    env.sandboxView = SandboxView();
    env.sandboxRuntime =
        SandboxRuntime(backend: env.client, persona: env.persona);
  });
  return env;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late final Directory dataDir;
  setUpAll(() async {
    Directory(_outDir).createSync(recursive: true);
    dataDir = Directory('${Directory.systemTemp.path}/tga_ui_test_$pid');
    if (dataDir.existsSync()) dataDir.deleteSync(recursive: true);
    dataDir.createSync(recursive: true);
    HarnessStore.overrideForTest(dataDir);

    await _loadFamily('Roboto', <String>[
      '$_fontDir/NotoSansSC-Regular.otf',
      '$_fontDir/NotoSansSC-Bold.otf',
    ]);
    await _loadFamily('monospace', <String>[
      '$_fontDir/NotoSansMonoSC-Regular.otf',
    ]);
    await _loadFamily('MaterialIcons', <String>[
      '$_fontDir/MaterialIcons-Regular.otf',
    ]);
  });

  Future<void> snap(
    WidgetTester tester,
    String name,
    TestEnv env,
    Widget child, {
    double width = 390,
    double height = 1400,
  }) async {
    final GlobalKey repaintKey = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            height: height,
            child: RepaintBoundary(
              key: repaintKey,
              child: env.wrap(child),
            ),
          ),
        ),
      ),
    ));

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final String? info = await tester.runAsync<String?>(() async {
      final RenderRepaintBoundary boundary =
          repaintKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
      final ByteData? bytes =
          await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return null;
      final Uint8List png = bytes.buffer.asUint8List();
      await File('$_outDir/$name.png').writeAsBytes(png);
      return '${image.width}x${image.height}, '
          '${(png.length / 1024).toStringAsFixed(0)}KB';
    });
    // ignore: avoid_print
    print('[screenshot] $name: ${info ?? "FAILED"}');
    expect(info, isNotNull, reason: '$name 截图生成失败');

    await tester.pump(const Duration(seconds: 1));
  }

  void expectNoLayoutErrors(WidgetTester tester, String name) {
    final List<String> all = <String>[];
    Object? ex;
    while ((ex = tester.takeException()) != null) {
      all.add(ex.toString());
    }
    final List<String> layout = all
        .where((String s) =>
            s.contains('overflowed') ||
            s.contains('RenderFlex') ||
            s.contains('unbounded') ||
            s.contains('RenderConstrainedBox'))
        .toList();
    if (all.isNotEmpty) {
      // ignore: avoid_print
      print('[errors] $name (${all.length}): ${all.take(3).join(' | ')}');
    }
    expect(layout, isEmpty, reason: '$name 出现布局异常：\n${layout.join('\n')}');
  }

  void setupViewport(WidgetTester tester, {double height = 2600}) {
    tester.view.physicalSize = Size(1200, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  final Map<String, Widget> panels = <String, Widget>{
    'im': const PersonalIMPanel(),
    'model_manager': const ModelManagerPanel(),
    'agent_control': const AgentControlPanel(),
    'autonomy': const ProactiveSection(),
    'code_workspace': const CodeWorkspacePanel(),
    'sandbox_controls': const SandboxControls(),
    'dependency': const DependencyPanel(),
    'device_files': const DeviceFilesPanel(),
    'distill': const DistillPanel(),
    'identity': const IdentityPanel(),
    'identity_settings': const IdentitySettingsPanel(),
    'plugin_lifecycle': const PluginLifecycleSection(),
  };

  for (final MapEntry<String, Widget> entry in panels.entries) {
    testWidgets('面板 ${entry.key} 渲染无 overflow', (WidgetTester tester) async {
      setupViewport(tester);
      final TestEnv env = await _createEnv(tester, dataDir);
      addTearDown(() => tester.runAsync(() async {
            env.client.disconnect();
          }));
      await snap(tester, 'panel_${entry.key}', env, entry.value);
      expectNoLayoutErrors(tester, entry.key);
    });
  }

  group('更多通信（IM / OpenClaw 网关）专项', () {
    testWidgets('手机首屏 390x844', (WidgetTester tester) async {
      setupViewport(tester);
      final TestEnv env = await _createEnv(tester, dataDir);
      addTearDown(() => tester.runAsync(() async {
            env.client.disconnect();
          }));
      await snap(tester, 'im_panel_phone', env, const PersonalIMPanel(),
          height: 844);
      expectNoLayoutErrors(tester, 'im_panel_phone');
    });

    testWidgets('完整长图 390x2000', (WidgetTester tester) async {
      setupViewport(tester, height: 2800);
      final TestEnv env = await _createEnv(tester, dataDir);
      addTearDown(() => tester.runAsync(() async {
            env.client.disconnect();
          }));
      await snap(tester, 'im_panel_full', env, const PersonalIMPanel(),
          height: 2000);
      expectNoLayoutErrors(tester, 'im_panel_full');
    });

    testWidgets('展开网关配置表单后无 overflow', (WidgetTester tester) async {
      setupViewport(tester, height: 2400);
      final TestEnv env = await _createEnv(tester, dataDir);
      addTearDown(() => tester.runAsync(() async {
            env.client.disconnect();
          }));

      final GlobalKey repaintKey = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _theme(),
        home: Scaffold(
          body: Center(
            child: RepaintBoundary(
              key: repaintKey,
              child: SizedBox(
                width: 390,
                height: 1200,
                child: env.wrap(const PersonalIMPanel()),
              ),
            ),
          ),
        ),
      ));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final Finder expand = find.byIcon(Icons.expand_more);
      expect(expand, findsOneWidget,
          reason: '未找到网关配置展开按钮，UI 结构可能已变化');
      await tester.tap(expand);
      for (int i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final String? info = await tester.runAsync<String?>(() async {
        final RenderRepaintBoundary boundary =
            repaintKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final ui.Image image = await boundary.toImage(pixelRatio: 2.0);
        final ByteData? bytes =
            await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) return null;
        await File('$_outDir/im_panel_config.png')
            .writeAsBytes(bytes.buffer.asUint8List());
        return '${image.width}x${image.height}';
      });
      // ignore: avoid_print
      print('[screenshot] im_panel_config: ${info ?? "FAILED"}');
      expect(info, isNotNull, reason: '配置展开态截图生成失败');
      await tester.pump(const Duration(seconds: 1));
      expectNoLayoutErrors(tester, 'im_panel_config');
    });

    testWidgets('IM 面板提供「获取登录二维码」入口', (WidgetTester tester) async {
      setupViewport(tester, height: 2800);
      final TestEnv env = await _createEnv(tester, dataDir);
      addTearDown(() => tester.runAsync(() async {
            env.client.disconnect();
          }));
      await snap(tester, 'im_panel_qr_entry', env, const PersonalIMPanel(),
          height: 2000);

      expect(find.text('获取登录二维码'), findsOneWidget);
      expect(find.textContaining('二维码由网关生成'), findsOneWidget);
      expectNoLayoutErrors(tester, 'im_panel_qr_entry');
    });
  });

  group('扫码登录弹窗', () {
    testWidgets('网关未配置时如实报错、绝不显示假二维码',
        (WidgetTester tester) async {
      setupViewport(tester, height: 1400);
      final TestEnv env = await _createEnv(tester, dataDir);
      addTearDown(() => tester.runAsync(() async {
            env.client.disconnect();
          }));
      await snap(
        tester,
        'qr_login_error',
        env,
        QrLoginSheet(
          client: env.client,
          connector: 'wechat',
          connectorName: '微信',

          gatewayUrl: 'http://127.0.0.1:1',
        ),
        height: 900,
      );

      expect(find.text('接入失败'), findsOneWidget);
      expect(find.byIcon(Icons.link_off), findsOneWidget);
      expect(find.text('要新码'), findsOneWidget);
      expectNoLayoutErrors(tester, 'qr_login_error');
    });
  });
}
