import 'dart:async';
import 'dart:io' show Directory;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nested/nested.dart';
import 'package:provider/provider.dart';

import 'bridge/backend_client.dart';
import 'flai/app.dart';
import 'flai/providers/persistent_storage_provider.dart';
import 'flai/providers/tangram_ai_provider.dart';
import 'flai/tangram_config.dart';
import 'harness/store.dart';
import 'harness/ui_customization.dart';
import 'services/background_store.dart';
import 'services/backend_port.dart';
import 'services/group_chat_store.dart';
import 'services/model_registry.dart';
import 'services/model_state.dart';
import 'services/persona_store.dart';
import 'services/pet_store.dart';
import 'services/presence_store.dart';
import 'services/sandbox.dart';
import 'services/sandbox_runtime.dart';
import 'services/task_scheduler.dart';
import 'ui/controllers/audio_stream.dart';
import 'ui/controllers/chat_stream.dart';
import 'ui/controllers/image_controller.dart';
import 'ui/system_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  applyTgaSystemUi(Brightness.light);
  runApp(const TangramServices());
}

class TangramServices extends StatefulWidget {
  const TangramServices({super.key});

  @override
  State<TangramServices> createState() => _TangramServicesState();
}

class _TangramServicesState extends State<TangramServices> {
  late final BridgeBackendPort _port;
  late final BackendClient _backend;
  late final TangramAiProvider _ai;
  late final PersistentStorageProvider _storage;
  late final ChatStreamController _chat;
  late final AudioStreamController _audio;
  late final ImageController _image;
  late final ModelState _modelState;
  late final SandboxView _sandbox;

  PersonaStore? _persona;
  SandboxRuntime? _sandboxRuntime;

  TaskScheduler? _scheduler;

  ModelRegistry? _registry;
  GroupChatStore? _groupChatStore;

  UiCustomizationStore? _uiCustomization;

  PresenceStore? _presence;

  final BackgroundStore _background = BackgroundStore();

  final PetStore _pet = PetStore();
  bool _ready = false;

  @override
  void initState() {
    super.initState();

    _port = BridgeBackendPort(mode: BridgeMode.inProcess);
    _backend = _port.rawClient;
    _ai = TangramAiProvider(client: _backend);
    _storage = PersistentStorageProvider();
    _chat = ChatStreamController(_backend);
    _audio = AudioStreamController(_backend);
    _image = ImageController(_backend);
    _modelState = ModelState();
    _sandbox = SandboxView();
    _init();
  }

  Future<void> _init() async {
    // 启动提速：以下 store 的加载彼此独立，改为并行发起，避免串行 await
    // 累加磁盘 IO 延迟（Windows 上尤为明显）。
    unawaited(_background.load());
    unawaited(_pet.load());

    final Future<UiCustomizationStore> uiFuture = _loadUiCustomization();
    final Future<PresenceStore> presenceFuture = _loadPresence();
    final Future<PersonaStore> personaFuture = PersonaStore.load();
    final Future<ModelRegistry> registryFuture = ModelRegistry.load();
    final Future<GroupChatStore> groupChatFuture = () async {
      try {
        final HarnessStore harness = await HarnessStore.instance();
        return await GroupChatStore.load(harness);
      } on Object {
        HarnessStore.overrideForTest(Directory.systemTemp);
        return GroupChatStore(await HarnessStore.instance());
      }
    }();

    // 后端端口启动与 store 加载并行，不互相依赖。
    final Future<void> portFuture = () async {
      try {
        await _port.start();
        _chat.init();
        _audio.init();
        await _modelState.load(_backend);
        await _sandbox.load(_backend);
      } catch (_) {
        _chat.init();
      }
    }();

    // 等待首帧渲染所需的 store（persona/registry/ui）先就绪。
    final PersonaStore persona = await personaFuture;
    final ModelRegistry registry = await registryFuture;
    final UiCustomizationStore ui = await uiFuture;

    final SandboxRuntime runtime = SandboxRuntime(
      backend: _backend,
      persona: persona,
    );
    _persona = persona;
    _sandboxRuntime = runtime;
    _ai.persona = persona;
    _registry = registry;
    _ai.registry = registry;

    if (mounted) {
      _uiCustomization = ui;
    } else {
      ui.dispose();
    }

    final PresenceStore presence = await presenceFuture;
    _presence = presence;
    _ai.presence = presence;
    _groupChatStore = await groupChatFuture;

    // 等待后端端口就绪后再放行首帧，避免用户过早操作读到未加载状态。
    await portFuture;
    unawaited(runtime.probe());
    final TaskScheduler scheduler = TaskScheduler(
      backend: _backend,
      persona: persona,
    );
    _scheduler = scheduler;
    scheduler.start();

    // 此时 build 所需的全部 store 均已就绪，再放行首帧（避免空断言崩溃）。
    if (mounted) setState(() => _ready = true);
  }

  Future<UiCustomizationStore> _loadUiCustomization() async {
    HarnessStore harness;
    try {
      harness = await HarnessStore.instance();
    } on Object {

      HarnessStore.overrideForTest(Directory.systemTemp);
      harness = await HarnessStore.instance();
    }
    try {
      return await UiCustomizationStore.load(
        harness,
      ).timeout(const Duration(seconds: 3));
    } on Object catch (e) {
      return UiCustomizationStore.defaults(
        harness,
        loadError: '加载 UI 配置失败，已回退默认配置：$e',
      );
    }
  }

  Future<PresenceStore> _loadPresence() async {
    final HarnessStore harness = await HarnessStore.instance();
    try {

      return await PresenceStore.load(
        harness,
      ).timeout(const Duration(seconds: 3));
    } on Object {
      return PresenceStore.load(harness);
    }
  }

  @override
  void dispose() {
    _chat.dispose();
    _audio.dispose();
    _image.dispose();
    _modelState.dispose();
    _sandbox.dispose();
    _sandboxRuntime?.dispose();
    _scheduler?.dispose();
    _persona?.dispose();
    _uiCustomization?.dispose();
    _presence?.dispose();
    _background.dispose();
    _pet.dispose();
    unawaited(_ai.dispose());
    unawaited(_port.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready || _registry == null || _uiCustomization == null) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          // 启动页仍是实底（此时背景层尚未建立），但用统一冷白色温，
          // 避免与进入 App 后的高透玻璃基底出现色温差。
          backgroundColor: Color(0xFFEAF0F8),
          body: Center(
            child: SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: Color(0xFF8A97A8),
              ),
            ),
          ),
        ),
      );
    }
    return MultiProvider(
      providers: <SingleChildWidget>[
        Provider<BridgeBackendPort>.value(value: _port),
        Provider<BackendClient>.value(value: _backend),
        Provider<TangramAiProvider>.value(value: _ai),
        ChangeNotifierProvider<ModelState>.value(value: _modelState),
        ChangeNotifierProvider<SandboxView>.value(value: _sandbox),
        ChangeNotifierProvider<PersonaStore>.value(value: _persona!),
        ChangeNotifierProvider<ModelRegistry>.value(value: _registry!),
        ChangeNotifierProvider<GroupChatStore>.value(value: _groupChatStore!),
        ChangeNotifierProvider<UiCustomizationStore>.value(
          value: _uiCustomization!,
        ),
        ChangeNotifierProvider<PresenceStore>.value(value: _presence!),
        ChangeNotifierProvider<BackgroundStore>.value(value: _background),
        ChangeNotifierProvider<PetStore>.value(value: _pet),
        ChangeNotifierProvider<SandboxRuntime>.value(value: _sandboxRuntime!),
        ChangeNotifierProvider<ChatStreamController>.value(value: _chat),
        ChangeNotifierProvider<AudioStreamController>.value(value: _audio),
        ChangeNotifierProvider<ImageController>.value(value: _image),
      ],
      child: FlaiApp(
        config: buildTangramConfig(
          aiProvider: _ai,
          storageProvider: _storage,

          visibleNavKeys: _uiCustomization!
              .apply(_uiCustomization!.scope)
              .visibleNavKeys,
        ),
      ),
    );
  }
}
