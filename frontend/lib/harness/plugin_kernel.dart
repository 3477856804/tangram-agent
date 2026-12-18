import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:tangram/harness/core.dart';
import 'package:tangram/harness/kernel_guard.dart';
import 'package:tangram/harness/plugin_tier.dart';

abstract class KernelPersistence {
  Future<void> appendEvent(Map<String, dynamic> event);
  Future<List<Map<String, dynamic>>> readEvents();
  Future<void> writeConfig(Map<String, dynamic> config);
  Future<Map<String, dynamic>> readConfig();
  Future<void> flush();
}

class FileKernelPersistence implements KernelPersistence {
  FileKernelPersistence(this.dir);
  final Directory dir;

  File get _eventsFile => File('${dir.path}/kernel_events.jsonl');
  File get _configFile => File('${dir.path}/kernel_config.json');

  Future<void> _writeChain = Future<void>.value();

  @override
  Future<void> appendEvent(Map<String, dynamic> event) {
    _writeChain = _writeChain
        .then((_) async {
          if (!await dir.exists()) await dir.create(recursive: true);
          final IOSink sink = _eventsFile.openWrite(mode: FileMode.append);
          sink.writeln(jsonEncode(event));
          await sink.flush();
          await sink.close();
        })
        .catchError((Object _) {});
    return _writeChain;
  }

  @override
  Future<void> flush() async {
    await _writeChain;
  }

  @override
  Future<List<Map<String, dynamic>>> readEvents() async {
    await _writeChain;
    final File f = _eventsFile;
    if (!await f.exists()) return <Map<String, dynamic>>[];
    final String raw = await f.readAsString();
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    for (final String line in const LineSplitter().convert(raw)) {
      if (line.trim().isEmpty) continue;
      try {
        final dynamic d = jsonDecode(line);
        if (d is Map) out.add(Map<String, dynamic>.from(d));
      } on Object {}
    }
    return out;
  }

  @override
  Future<void> writeConfig(Map<String, dynamic> config) async {
    if (!await dir.exists()) await dir.create(recursive: true);
    final File tmp = File('${_configFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(config), flush: true);
    await tmp.rename(_configFile.path);
  }

  @override
  Future<Map<String, dynamic>> readConfig() async {
    final File f = _configFile;
    if (!await f.exists()) return <String, dynamic>{};
    try {
      final dynamic d = jsonDecode(await f.readAsString());
      if (d is Map) return Map<String, dynamic>.from(d);
    } on Object {}
    return <String, dynamic>{};
  }
}

class MemoryKernelPersistence implements KernelPersistence {
  final List<Map<String, dynamic>> _events = <Map<String, dynamic>>[];
  Map<String, dynamic> _config = <String, dynamic>{};

  @override
  Future<void> appendEvent(Map<String, dynamic> event) async {
    _events.add(Map<String, dynamic>.from(event));
  }

  @override
  Future<List<Map<String, dynamic>>> readEvents() async => _events
      .map((Map<String, dynamic> e) => Map<String, dynamic>.from(e))
      .toList();

  @override
  Future<void> flush() async {}

  @override
  Future<void> writeConfig(Map<String, dynamic> config) async {
    _config = Map<String, dynamic>.from(config);
  }

  @override
  Future<Map<String, dynamic>> readConfig() async =>
      Map<String, dynamic>.from(_config);
}

typedef SeamInvoke =
    Future<Map<String, dynamic>> Function(
      String method,
      Map<String, dynamic> args,
    );

typedef KernelControlAction =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> payload);

typedef PromptSectionBuilder = String Function();

class SeamProviderEntry {
  SeamProviderEntry(this.id, this.description, this.invoke, this.ownerPlugin);
  final String id;
  final String description;
  final SeamInvoke invoke;
  final String ownerPlugin;
}

class CapabilitySeam {
  CapabilitySeam(this.name, this.definition);
  final String name;
  final String definition;
  final Map<String, SeamProviderEntry> providers =
      <String, SeamProviderEntry>{};
  final List<String> consumers = <String>[];
  String activeProviderId = '';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'definition': definition,
    'active_provider': activeProviderId,
    'providers': providers.values
        .map(
          (SeamProviderEntry p) => <String, dynamic>{
            'id': p.id,
            'description': p.description,
            'owner': p.ownerPlugin,
          },
        )
        .toList(),
    'consumers': List<String>.of(consumers),
  };
}

class KernelEvent {
  const KernelEvent(this.seq, this.topic, this.source, this.ts, this.data);
  final int seq;
  final String topic;
  final String source;
  final String ts;
  final Map<String, dynamic> data;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'seq': seq,
    'topic': topic,
    'source': source,
    'ts': ts,
    'data': data,
  };

  static KernelEvent fromJson(Map<String, dynamic> m) => KernelEvent(
    (m['seq'] as num?)?.toInt() ?? 0,
    (m['topic'] ?? '').toString(),
    (m['source'] ?? '').toString(),
    (m['ts'] ?? '').toString(),
    m['data'] is Map
        ? Map<String, dynamic>.from(m['data'] as Map)
        : <String, dynamic>{},
  );
}

typedef KernelEventHandler = void Function(KernelEvent event);

class KernelEventBus {
  final Map<int, _Sub> _subs = <int, _Sub>{};
  int _nextId = 1;

  int on(String topic, KernelEventHandler handler, String owner) {
    final int id = _nextId++;
    _subs[id] = _Sub(topic, handler, owner);
    return id;
  }

  void off(int id) => _subs.remove(id);

  int countFor(String owner) =>
      _subs.values.where((_Sub s) => s.owner == owner).length;

  KernelEvent emit(
    String topic,
    String source,
    Map<String, dynamic> data,
    int seq,
  ) {
    final KernelEvent ev = KernelEvent(
      seq,
      topic,
      source,
      DateTime.now().toIso8601String(),
      data,
    );
    for (final _Sub s in List<_Sub>.of(_subs.values)) {
      if (s.topic == topic || s.topic == '*') {
        try {
          s.handler(ev);
        } on Object {}
      }
    }
    return ev;
  }
}

class _Sub {
  _Sub(this.topic, this.handler, this.owner);
  final String topic;
  final KernelEventHandler handler;
  final String owner;
}

typedef Disposable = void Function();

class KernelPage {
  KernelPage(this.id, this.meta, this.owner);
  final String id;
  final Map<String, dynamic> meta;
  final String owner;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'meta': Map<String, dynamic>.from(meta),
    'owner': owner,
  };
}

class PluginContext {
  PluginContext._(
    this._kernel,
    this._effects,
    this.pluginId, {
    List<String>? caps,
    PluginTier tier = PluginTier.official,
  }) : _declaredCaps = caps,
       _declaredTier = tier;
  final PluginKernel _kernel;
  final List<Disposable>? _effects;
  final String pluginId;

  final List<String>? _declaredCaps;

  final PluginTier _declaredTier;

  List<String> _capsOf() =>
      _declaredCaps ?? _kernel.pluginOf(pluginId)?.caps ?? const <String>[];

  PluginKernelFacade get kernel =>
      PluginKernelFacade._(_kernel, pluginId, _capsOf());

  void _track(Disposable d) => _effects?.add(d);

  void provideService(String name, Object service) {
    final _ServiceEntry? previous = _kernel._services[name];
    _kernel._services[name] = _ServiceEntry(name, service, pluginId);
    _track(() {
      if (previous == null) {
        _kernel._services.remove(name);
      } else {
        _kernel._services[name] = previous;
      }
    });
  }

  T? service<T extends Object>(String name) {
    final _ServiceEntry? e = _kernel._services[name];
    final Object? v = e?.value;
    return v is T ? v : null;
  }

  T require<T extends Object>(String name) {
    final T? v = service<T>(name);
    if (v == null) throw StateError('依赖服务 $name 未挂载');
    return v;
  }

  bool hasService(String name) => _kernel._services.containsKey(name);

  SeamView seam(String name, String definition) =>
      SeamView.of(_kernel._ensureSeam(name, definition));

  void provideSeamProvider(
    String seamName,
    String id,
    String description,
    SeamInvoke invoke,
  ) {
    final CapabilitySeam s = _kernel._ensureSeam(seamName, '');
    final SeamProviderEntry? previous = s.providers[id];
    s.providers[id] = SeamProviderEntry(id, description, invoke, pluginId);
    if (s.activeProviderId.isEmpty) s.activeProviderId = id;
    _track(() {
      if (previous == null) {
        s.providers.remove(id);
        if (s.activeProviderId == id) {
          s.activeProviderId = s.providers.keys.isEmpty
              ? ''
              : s.providers.keys.first;
        }
      } else {
        s.providers[id] = previous;
      }
    });
  }

  void consumeSeam(String seamName, String consumerName) {
    final Plugin? registered = _kernel.pluginOf(pluginId);
    final List<String> caps =
        _declaredCaps ?? registered?.caps ?? const <String>[];
    final PluginTier tier = registered?.tier ?? _declaredTier;
    if (!seamAllowed(tier, caps, seamName)) {
      throw CapabilityDenied(
        pluginId,
        seamName,
        'caps 未声明该接缝（tier=${tier.wire}）',
      );
    }
    final CapabilitySeam s = _kernel._ensureSeam(seamName, '');
    if (!s.consumers.contains(consumerName)) s.consumers.add(consumerName);
    _track(() => s.consumers.remove(consumerName));
  }

  void registerTool(AgentTool tool) {
    final ToolRegistry? reg = _kernel.toolRegistry;
    if (reg == null) throw StateError('工具注册表未注入，拒绝注册工具');
    final AgentTool? previous = reg.lookup(tool.name);
    reg.register(tool);
    _track(() {
      if (previous == null) {
        reg.unregister(tool.name);
      } else {
        reg.register(previous);
      }
    });
  }

  void registerControlAction(String action, KernelControlAction handler) {
    final _ControlEntry? previous = _kernel._controlActions[action];
    _kernel._controlActions[action] = _ControlEntry(action, handler, pluginId);
    _track(() {
      if (previous == null) {
        _kernel._controlActions.remove(action);
      } else {
        _kernel._controlActions[action] = previous;
      }
    });
  }

  void registerPromptSection(String id, PromptSectionBuilder builder) {
    final PromptSectionBuilder? previous = _kernel._promptSections[id];
    _kernel._promptSections[id] = builder;
    _track(() {
      if (previous == null) {
        _kernel._promptSections.remove(id);
      } else {
        _kernel._promptSections[id] = previous;
      }
    });
  }

  void on(String topic, KernelEventHandler handler) {
    final int id = _kernel._bus.on(topic, handler, pluginId);
    _track(() => _kernel._bus.off(id));
  }

  void emit(String topic, Map<String, dynamic> data) {
    if (!pluginEmitAllowed(topic)) {
      throw StateError('插件 $pluginId 不可发布事件 $topic（不在白名单内）');
    }
    _kernel.emit(topic, pluginId, data);
  }

  Disposable registerPage(String id, Map<String, dynamic> meta) {
    final int idx = _kernel._pages.indexWhere((KernelPage p) => p.id == id);
    final KernelPage? previous = idx >= 0 ? _kernel._pages[idx] : null;
    final KernelPage next = KernelPage(
      id,
      Map<String, dynamic>.from(meta),
      pluginId,
    );
    if (idx >= 0) {
      _kernel._pages[idx] = next;
    } else {
      _kernel._pages.add(next);
    }
    void undo() {
      final int cur = _kernel._pages.indexWhere((KernelPage p) => p.id == id);
      if (cur < 0 || !identical(_kernel._pages[cur], next)) return;
      if (previous == null) {
        _kernel._pages.removeAt(cur);
      } else {
        _kernel._pages[cur] = previous;
      }
    }

    _track(undo);
    return undo;
  }

  Disposable registerWidgetSlot(String id, Map<String, dynamic> meta) {
    final Map<String, dynamic>? previous = _kernel._widgetSlots[id];
    final Map<String, dynamic> next = Map<String, dynamic>.from(meta);
    _kernel._widgetSlots[id] = next;
    void undo() {
      if (!identical(_kernel._widgetSlots[id], next)) return;
      if (previous == null) {
        _kernel._widgetSlots.remove(id);
      } else {
        _kernel._widgetSlots[id] = previous;
      }
    }

    _track(undo);
    return undo;
  }

  Disposable registerTextOverride(String locale, String key, String value) {
    final Map<String, String> byKey = _kernel._textOverrides.putIfAbsent(
      locale,
      () => <String, String>{},
    );
    final String? previous = byKey[key];
    byKey[key] = value;
    void undo() {
      final Map<String, String>? cur = _kernel._textOverrides[locale];
      if (cur == null || !identical(cur, byKey)) return;
      if (previous == null) {
        cur.remove(key);
        if (cur.isEmpty) _kernel._textOverrides.remove(locale);
      } else {
        cur[key] = previous;
      }
    }

    _track(undo);
    return undo;
  }

  Disposable registerPermissionPolicy(String id, Map<String, dynamic> policy) {
    final Map<String, dynamic>? previous = _kernel._permissionPolicies[id];
    final Map<String, dynamic> next = Map<String, dynamic>.from(policy);
    _kernel._permissionPolicies[id] = next;
    void undo() {
      if (!identical(_kernel._permissionPolicies[id], next)) return;
      if (previous == null) {
        _kernel._permissionPolicies.remove(id);
      } else {
        _kernel._permissionPolicies[id] = previous;
      }
    }

    _track(undo);
    return undo;
  }
}

class SeamView {
  SeamView(
    this.name,
    this.definition,
    this.activeProviderId,
    this.providers,
    this.consumers,
  );

  factory SeamView.of(CapabilitySeam s) => SeamView(
    s.name,
    s.definition,
    s.activeProviderId,
    s.providers.values
        .map(
          (SeamProviderEntry p) => <String, dynamic>{
            'id': p.id,
            'description': p.description,
            'owner': p.ownerPlugin,
          },
        )
        .toList(),
    List<String>.of(s.consumers),
  );

  final String name;
  final String definition;
  final String activeProviderId;
  final List<Map<String, dynamic>> providers;
  final List<String> consumers;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'definition': definition,
    'active_provider': activeProviderId,
    'providers': providers,
    'consumers': consumers,
  };
}

class PluginKernelFacade {
  PluginKernelFacade._(this._kernel, this._pluginId, this._caps);

  final PluginKernel _kernel;
  final String _pluginId;
  final List<String> _caps;

  Future<Map<String, dynamic>> invoke(
    String seam,
    String method,
    Map<String, dynamic> args,
  ) => _kernel.invoke(seam, method, args, caller: _pluginId);

  void emit(String topic, Map<String, dynamic> data) {
    if (!pluginEmitAllowed(topic)) {
      throw StateError('插件 $_pluginId 不可发布事件 $topic（不在白名单内）');
    }
    _kernel.emit(topic, _pluginId, data);
  }

  Map<String, dynamic> describe() => <String, dynamic>{
    'ok': true,
    'booted': _kernel._booted,
    'profile': _kernel._profile.id,
    'mode': _kernel._profile.mode.label,
    'mounted': _kernel.mountedCount,
    'seams': _kernel._seams.length,
    'services': _kernel._services.length,
    'control_actions': _kernel._controlActions.length,
    'prompt_sections': _kernel._promptSections.length,
    'event_seq': _kernel._seq,
    'restore_dirty': _kernel._restoreDirty,
    'restore_dirty_reason': _kernel._restoreDirtyReason,
    'restore_dirty_at': _kernel._restoreDirtyAt,
    'restore_dirty_phase': _kernel._restoreDirtyPhase,
    'restore_journal': _kernel._restoreJournalSummary(),
  };

  Future<List<KernelEvent>> replay({int? fromSeq, String? topic}) =>
      _kernel.replay(fromSeq: fromSeq, topic: topic);

  Future<List<KernelEvent>> search(String query) => _kernel.search(query);

  Future<int> fork(int fromSeq) => _kernel.fork(fromSeq);

  String composeSystemPrompt() => _kernel.composeSystemPrompt();

  int get mountedCount => _kernel.mountedCount;

  int get eventSeq => _kernel.eventSeq;

  String get modeLabel => _kernel._profile.mode.label;

  List<Map<String, dynamic>> listPages() => _kernel.listPages();

  Map<String, dynamic> addPage(String id, Map<String, dynamic> meta) {
    if (!_caps.contains('ui:open')) {
      return <String, dynamic>{
        'ok': false,
        'error': '插件 $_pluginId 未声明 ui:open，无权添加页面',
        'missing_caps': <String>['ui:open'],
      };
    }
    return _kernel.addPage(id, meta, owner: _pluginId);
  }

  Map<String, dynamic> removePage(String id) {
    if (!_caps.contains('ui:open')) {
      return <String, dynamic>{
        'ok': false,
        'error': '插件 $_pluginId 未声明 ui:open，无权删除页面',
        'missing_caps': <String>['ui:open'],
      };
    }
    return _kernel.removePage(id);
  }

  Map<String, dynamic> reorderPages(List<String> ids) {
    if (!_caps.contains('ui:open')) {
      return <String, dynamic>{
        'ok': false,
        'error': '插件 $_pluginId 未声明 ui:open，无权重排页面',
        'missing_caps': <String>['ui:open'],
      };
    }
    return _kernel.reorderPages(ids);
  }
}

class _ServiceEntry {
  _ServiceEntry(this.name, this.value, this.owner);
  final String name;
  final Object value;
  final String owner;
}

class _ControlEntry {
  _ControlEntry(this.action, this.handler, this.owner);
  final String action;
  final KernelControlAction handler;
  final String owner;
}

enum PluginNodeState { mounted, failed }

abstract class Plugin {
  String get id;
  String get name;
  String get version;
  String get description;

  List<String> get requires => const <String>[];

  List<String> get providesSeams => const <String>[];

  PluginTier get tier => PluginTier.official;

  List<String> get caps => const <String>[];

  String? get address => null;
  Future<void> apply(PluginContext ctx);
  Future<void> dispose(PluginContext ctx) async {}
}

class PluginNode {
  PluginNode(this.plugin, this.parentId, this.source, this.configLayer);
  final Plugin plugin;
  final String? parentId;
  final String source;
  final String configLayer;
  final List<String> children = <String>[];
  final List<Disposable> effects = <Disposable>[];
  PluginNodeState state = PluginNodeState.mounted;
  String error = '';
  String mountedAt = '';

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': plugin.id,
    'name': plugin.name,
    'version': plugin.version,
    'description': plugin.description,
    'parent': parentId,
    'children': List<String>.of(children),
    'source': source,
    'config_layer': configLayer,
    'state': state.name,
    'error': error,
    'effects': effects.length,
    'provides_seams': plugin.providesSeams,
    'requires': plugin.requires,
    'mounted_at': mountedAt,
  };
}

class Bundle {
  Bundle(this.id, this.name, this.pluginIds, this.patch);
  final String id;
  final String name;
  final List<String> pluginIds;
  final Map<String, dynamic> patch;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'plugins': pluginIds,
    'patch': patch,
  };

  static Bundle fromJson(Map<String, dynamic> m) => Bundle(
    (m['id'] ?? '').toString(),
    (m['name'] ?? '').toString(),
    (m['plugins'] is List)
        ? (m['plugins'] as List).map((dynamic e) => e.toString()).toList()
        : <String>[],
    m['patch'] is Map
        ? Map<String, dynamic>.from(m['patch'] as Map)
        : <String, dynamic>{},
  );
}

class ConfigEntry {
  ConfigEntry(this.key, this.value, this.layer);
  final String key;
  final Object? value;
  final String layer;
  Map<String, dynamic> toJson() => <String, dynamic>{
    'key': key,
    'value': value,
    'layer': layer,
  };
}

enum RunMode { standard, ptc, minimal, creator }

extension RunModeX on RunMode {
  String get label => switch (this) {
    RunMode.standard => 'standard',
    RunMode.ptc => 'ptc',
    RunMode.minimal => 'minimal',
    RunMode.creator => 'creator',
  };
  String get description => switch (this) {
    RunMode.standard => '完整工具组合，日常默认',
    RunMode.ptc => '程序化工具调用：一段代码组合多轮调用',
    RunMode.minimal => '只留 shell + 文件编辑，最小能力环境',
    RunMode.creator => '内存试验插件、组合新模式',
  };
  static RunMode parse(String s) => switch (s) {
    'ptc' => RunMode.ptc,
    'minimal' => RunMode.minimal,
    'creator' => RunMode.creator,
    _ => RunMode.standard,
  };
}

class RuntimeProfile {
  RuntimeProfile(this.id, this.name, this.mode, this.bundles, this.patch);
  final String id;
  final String name;
  RunMode mode;
  final List<Bundle> bundles;
  final Map<String, dynamic> patch;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'mode': mode.label,
    'bundles': bundles.map((Bundle b) => b.toJson()).toList(),
    'patch': patch,
  };
}

class PluginKernel {
  PluginKernel({
    required this.persistence,
    this.toolRegistry,
    this.onHotEvent,
    this.onBeforeMount,
  });

  final KernelPersistence persistence;

  final ToolRegistry? toolRegistry;

  final void Function(String topic, Map<String, dynamic> data)? onHotEvent;

  Future<void> Function(String pluginId, Map<String, dynamic> info)?
  onBeforeMount;

  InvokeGuard? invokeGuard;

  final Map<String, List<String>> seamCaps = defaultSeamCaps();

  final List<KernelSnapshot> _kernelSnapshots = <KernelSnapshot>[];
  int snapshotLimit = 20;

  bool _restoring = false;

  int _snapshotSeq = 0;

  bool _restoreDirty = false;
  String _restoreDirtyReason = '';

  String _restoreDirtyAt = '';
  String _restoreDirtyPhase = '';

  Map<String, dynamic> _restoreJournal = <String, dynamic>{};

  final Map<String, _ServiceEntry> _services = <String, _ServiceEntry>{};
  final Map<String, CapabilitySeam> _seams = <String, CapabilitySeam>{};
  final Map<String, _ControlEntry> _controlActions = <String, _ControlEntry>{};
  final Map<String, PromptSectionBuilder> _promptSections =
      <String, PromptSectionBuilder>{};
  final Map<String, PluginNode> _nodes = <String, PluginNode>{};
  final KernelEventBus _bus = KernelEventBus();
  final Map<String, Plugin> _registry = <String, Plugin>{};

  final List<KernelPage> _pages = <KernelPage>[];
  final Map<String, Map<String, dynamic>> _widgetSlots =
      <String, Map<String, dynamic>>{};
  final Map<String, Map<String, String>> _textOverrides =
      <String, Map<String, String>>{};
  final Map<String, Map<String, dynamic>> _permissionPolicies =
      <String, Map<String, dynamic>>{};

  int _seq = 0;
  bool _booted = false;
  late RuntimeProfile _profile;
  Map<String, dynamic> _homePatch = <String, dynamic>{};
  Map<String, dynamic> _runtimePatch = <String, dynamic>{};

  final Map<RunMode, Set<String>?> _modePlugins = <RunMode, Set<String>?>{};

  bool get booted => _booted;
  RuntimeProfile get profile => _profile;
  int get mountedCount => _nodes.values
      .where((PluginNode n) => n.state == PluginNodeState.mounted)
      .length;
  int get seamCount => _seams.length;
  int get eventSeq => _seq;

  CapabilitySeam _ensureSeam(String name, String definition) =>
      _seams.putIfAbsent(name, () => CapabilitySeam(name, definition));

  void registerPlugin(Plugin plugin) => _registry[plugin.id] = plugin;

  Plugin? pluginOf(String pluginId) => _nodes[pluginId]?.plugin;

  void defineModePlugins(RunMode mode, Set<String>? ids) =>
      _modePlugins[mode] = ids;

  KernelEvent emit(String topic, String source, Map<String, dynamic> data) {
    final KernelEvent ev = _bus.emit(topic, source, data, ++_seq);
    unawaited(_persistEvent(ev.toJson()));
    final void Function(String, Map<String, dynamic>)? cb = onHotEvent;
    if (cb != null) cb(topic, ev.toJson());
    return ev;
  }

  Future<void> _persistEvent(Map<String, dynamic> json) async {
    try {
      await persistence.appendEvent(json);
    } on Object {}
  }

  Future<void> boot({
    required List<Plugin> builtinPlugins,
    required RuntimeProfile defaultProfile,
  }) async {
    for (final Plugin p in builtinPlugins) {
      registerPlugin(p);
    }
    final Map<String, dynamic> saved = await persistence.readConfig();

    _restorePersistedDirty(saved);

    _restorePersistedSnapshots(saved);
    _profile = _profileFromConfig(saved, defaultProfile);
    _homePatch = saved['home_patch'] is Map
        ? Map<String, dynamic>.from(saved['home_patch'] as Map)
        : <String, dynamic>{};
    _runtimePatch = <String, dynamic>{};
    final List<KernelEvent> past = (await persistence.readEvents())
        .map(KernelEvent.fromJson)
        .toList();
    if (past.isNotEmpty) {
      _seq = past
          .map((KernelEvent e) => e.seq)
          .reduce((int a, int b) => a > b ? a : b);
    }
    _booted = true;
    emit('kernel.boot', 'kernel', <String, dynamic>{
      'profile': _profile.id,
      'mode': _profile.mode.label,
      'builtin': builtinPlugins.length,
    });

    final Map<String, dynamic> applied = await _applyProfile(reset: true);
    final Map<String, dynamic> bootSnapJson = captureSnapshot('启动快照');
    final String bootSnapId = (bootSnapJson['id'] ?? '').toString();

    await _persistSnapshotsBestEffort();
    final Map<String, dynamic> deps = verifyDependencies();
    final Map<String, dynamic> preflight = _preflightSnapshot(
      KernelSnapshot.fromJson(bootSnapJson),
    );
    _markBootDirtyIfNeeded(
      applied: applied,
      deps: deps,
      preflight: preflight,
      bootSnapId: bootSnapId,
    );

    if (_restoreDirty) await _persistDirtyState();
  }

  void _restorePersistedDirty(Map<String, dynamic> saved) {
    final Object? raw = saved['restore_dirty'];
    if (raw == null) return;
    if (raw is! Map) {
      emit('kernel.dirty_record_ignored', 'kernel', <String, dynamic>{
        'detail': 'restore_dirty 不是 Map，按干净处理',
      });
      return;
    }
    final Map<String, dynamic> rec = Map<String, dynamic>.from(raw);
    final Object? dirty = rec['dirty'];
    if (dirty == false) return;
    final Object? reason = rec['reason'];
    if (dirty != true || (reason != null && reason is! String)) {
      emit('kernel.dirty_record_ignored', 'kernel', <String, dynamic>{
        'detail': 'restore_dirty 格式不对（dirty 非 true 或 reason 非字符串），按干净处理',
      });
      return;
    }
    _restoreDirty = true;
    _restoreDirtyReason = (reason as String?) ?? '';
    _restoreDirtyAt = (rec['at'] as String?) ?? '';
    _restoreDirtyPhase = (rec['phase'] as String?) ?? 'restore';

    String targetSnapshot = '';
    String preRestoreSnapshot = '';
    bool idsDamaged = false;
    final Object? targetRaw = rec['target_snapshot'];
    if (targetRaw is String) {
      targetSnapshot = targetRaw;
    } else if (targetRaw != null) {
      idsDamaged = true;
    }
    final Object? preRaw = rec['pre_restore_snapshot'];
    if (preRaw is String) {
      preRestoreSnapshot = preRaw;
    } else if (preRaw != null) {
      idsDamaged = true;
    }
    if (idsDamaged) {
      emit('kernel.dirty_record_ignored', 'kernel', <String, dynamic>{
        'detail':
            'restore_dirty 的 target_snapshot/pre_restore_snapshot 非字符串，按空处理',
      });
    }
    _restoreJournal = <String, dynamic>{
      'target_snapshot': targetSnapshot,
      'pre_restore_snapshot': preRestoreSnapshot,
      'phase': 'restored_dirty',
      'failed_phase': _restoreDirtyPhase,
      'failed_plugin': '',
      'done_unmounts': <String>[],
      'done_mounts': <String>[],
      'failed_mounts': <Map<String, dynamic>>[],
      'failed_unmounts': <Map<String, dynamic>>[],
      'boot_errors': <String>[],
      'at': _restoreDirtyAt,
    };
  }

  void _restorePersistedSnapshots(Map<String, dynamic> saved) {
    final Object? raw = saved['snapshots'];
    if (raw == null) return;
    if (raw is! List) {
      emit('kernel.snapshot_record_ignored', 'kernel', <String, dynamic>{
        'detail': 'snapshots 不是 List，按空处理',
      });
      return;
    }
    final List<KernelSnapshot> restored = <KernelSnapshot>[];
    for (final Object? item in raw) {
      if (item is! Map) continue;
      try {
        final KernelSnapshot snap = KernelSnapshot.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (snap.id.isEmpty) continue;
        restored.add(snap);
      } on Object {
        continue;
      }
    }

    final Set<String> seen = <String>{};
    _kernelSnapshots
      ..clear()
      ..addAll(restored.where((KernelSnapshot s) => seen.add(s.id)));
    while (_kernelSnapshots.length > snapshotLimit) {
      _kernelSnapshots.removeAt(0);
    }

    final Object? seqRaw = saved['snapshot_seq'];
    final int savedSeq = seqRaw is num ? seqRaw.toInt() : 0;
    if (savedSeq > _snapshotSeq) _snapshotSeq = savedSeq;
  }

  void _markBootDirtyIfNeeded({
    required Map<String, dynamic> applied,
    required Map<String, dynamic> deps,
    required Map<String, dynamic> preflight,
    required String bootSnapId,
  }) {
    final List<Map<String, dynamic>> failedMounts =
        ((applied['failed_mounts'] as List?) ?? const <dynamic>[])
            .whereType<Map>()
            .map((Map m) => Map<String, dynamic>.from(m))
            .toList();
    final List<Map<String, dynamic>> failedUnmounts =
        ((applied['failed_unmounts'] as List?) ?? const <dynamic>[])
            .whereType<Map>()
            .map((Map m) => Map<String, dynamic>.from(m))
            .toList();
    final List<String> bootErrors = <String>[];
    if (preflight['ok'] != true) {
      bootErrors.addAll(
        ((preflight['errors'] as List?) ?? const <dynamic>[]).map(
          (dynamic e) => e.toString(),
        ),
      );
    }
    if (deps['ok'] != true) {
      for (final Map b
          in ((deps['broken'] as List?) ?? const <dynamic>[])
              .whereType<Map>()) {
        bootErrors.add(
          '插件 ${b['plugin']} 依赖服务 ${b['missing_service']} '
          '在启动后核查中缺失',
        );
      }
    }
    if (failedMounts.isEmpty && failedUnmounts.isEmpty && bootErrors.isEmpty) {
      return;
    }

    final String failedPhase =
        failedMounts.isNotEmpty || failedUnmounts.isNotEmpty
        ? 'boot_apply'
        : 'boot_verify';
    String failedPlugin = '';
    if (failedMounts.isNotEmpty) {
      failedPlugin = (failedMounts.first['plugin'] ?? '').toString();
    } else if (failedUnmounts.isNotEmpty) {
      failedPlugin = (failedUnmounts.first['plugin'] ?? '').toString();
    } else if (deps['ok'] != true) {
      final List<dynamic> broken =
          (deps['broken'] as List?) ?? const <dynamic>[];
      if (broken.isNotEmpty && broken.first is Map) {
        failedPlugin = ((broken.first as Map)['plugin'] ?? '').toString();
      }
    }
    final List<String> reasons = <String>[];
    if (failedMounts.isNotEmpty) {
      reasons.add(
        '启动挂载失败：${failedMounts.map((Map<String, dynamic> m) => '${m['plugin']}（${m['error']}）').join('；')}',
      );
    }
    if (failedUnmounts.isNotEmpty) {
      reasons.add(
        '启动卸载失败：${failedUnmounts.map((Map<String, dynamic> m) => '${m['plugin']}（${m['error']}）').join('；')}',
      );
    }
    if (bootErrors.isNotEmpty) {
      reasons.add('启动预检失败：${bootErrors.join('；')}');
    }
    _restoreDirty = true;
    _restoreDirtyReason = reasons.join('；');
    _restoreDirtyAt = DateTime.now().toIso8601String();
    _restoreDirtyPhase = 'boot';
    _restoreJournal = <String, dynamic>{
      'target_snapshot': bootSnapId,
      'pre_restore_snapshot': '',
      'phase': 'boot_dirty',
      'failed_phase': failedPhase,
      'failed_plugin': failedPlugin,

      'done_unmounts': <String>[],
      'done_mounts': _nodes.keys.toList(),
      'failed_mounts': failedMounts,
      'failed_unmounts': failedUnmounts,
      'boot_errors': bootErrors,
      'at': DateTime.now().toIso8601String(),
    };
    if (failedMounts.isNotEmpty || failedUnmounts.isNotEmpty) {
      emit('kernel.boot_mount_failed', 'kernel', <String, dynamic>{
        'failed_mounts': failedMounts,
        'failed_unmounts': failedUnmounts,
        'snapshot': bootSnapId,
        'dirty': true,
      });
    }
    if (bootErrors.isNotEmpty) {
      emit('kernel.boot_dirty', 'kernel', <String, dynamic>{
        'phase': 'boot_verify',
        'errors': bootErrors,
        'snapshot': bootSnapId,
        'dirty': true,
      });
    }
  }

  RuntimeProfile _profileFromConfig(
    Map<String, dynamic> saved,
    RuntimeProfile fallback,
  ) {
    if (saved['profile'] is Map) {
      final Map<String, dynamic> p = Map<String, dynamic>.from(
        saved['profile'] as Map,
      );
      final List<Bundle> bundles = (p['bundles'] is List)
          ? (p['bundles'] as List)
                .whereType<Map>()
                .map(
                  (Map<dynamic, dynamic> m) =>
                      Bundle.fromJson(Map<String, dynamic>.from(m)),
                )
                .toList()
          : fallback.bundles;
      return RuntimeProfile(
        (p['id'] ?? fallback.id).toString(),
        (p['name'] ?? fallback.name).toString(),
        RunModeX.parse((p['mode'] ?? fallback.mode.label).toString()),
        bundles,
        p['patch'] is Map
            ? Map<String, dynamic>.from(p['patch'] as Map)
            : fallback.patch,
      );
    }
    return fallback;
  }

  Future<Map<String, dynamic>> _applyProfile({required bool reset}) async {
    final List<Map<String, dynamic>> failedMounts = <Map<String, dynamic>>[];
    final List<Map<String, dynamic>> failedUnmounts = <Map<String, dynamic>>[];
    if (reset) {
      for (final String id in List<String>.of(_nodes.keys)) {
        if (!_nodes.containsKey(id)) continue;
        final Map<String, dynamic> r = await unmount(id, reason: 'reset');
        if (r['ok'] != true) {
          failedUnmounts.add(<String, dynamic>{
            'plugin': id,
            'error': r['error'],
          });
        }
      }
    }
    final Set<String>? allowed = _modePlugins[_profile.mode];
    for (final Bundle bundle in _profile.bundles) {
      for (final String pid in bundle.pluginIds) {
        if (allowed != null && !allowed.contains(pid)) continue;
        if (_nodes.containsKey(pid)) continue;
        final Map<String, dynamic> r = await mount(
          pid,
          source: 'bundle:${bundle.id}',
          configLayer: 'bundle',
        );
        if (r['ok'] != true) {
          failedMounts.add(<String, dynamic>{
            'plugin': pid,
            'error': r['error'],
          });
        }
      }
    }

    if (allowed != null) {
      for (final String id in List<String>.of(_nodes.keys)) {
        if (!allowed.contains(id)) {
          if (!_nodes.containsKey(id)) continue;
          final Map<String, dynamic> r = await unmount(
            id,
            reason: 'mode:${_profile.mode.label}',
          );
          if (r['ok'] != true) {
            failedUnmounts.add(<String, dynamic>{
              'plugin': id,
              'error': r['error'],
            });
          }
        }
      }
    }
    await _persistConfig();
    return <String, dynamic>{
      'ok': failedMounts.isEmpty && failedUnmounts.isEmpty,
      'failed_mounts': failedMounts,
      'failed_unmounts': failedUnmounts,
    };
  }

  Future<void> _persistDirtyState() async {
    try {
      await _persistConfig();
    } on Object catch (e) {
      emit('kernel.dirty_persist_failed', 'kernel', <String, dynamic>{
        'error': '$e',
        'dirty': _restoreDirty,
      });
    }
  }

  Future<bool> _persistSnapshotsBestEffort() async {
    try {
      await _persistConfig();
      return true;
    } on Object catch (e) {
      emit('kernel.snapshot_persist_failed', 'kernel', <String, dynamic>{
        'error': '$e',
      });
      return false;
    }
  }

  Future<void> _persistConfig() async {
    final Map<String, dynamic> config = <String, dynamic>{
      'profile': _profile.toJson(),
      'home_patch': _homePatch,
      'updated_at': DateTime.now().toIso8601String(),

      'snapshots': _kernelSnapshots
          .map((KernelSnapshot s) => s.toJson())
          .toList(),
      'snapshot_seq': _snapshotSeq,
    };

    if (_restoreDirty) {
      config['restore_dirty'] = <String, dynamic>{
        'dirty': true,
        'reason': _restoreDirtyReason,
        'at': _restoreDirtyAt,
        'phase': _restoreDirtyPhase,
        'target_snapshot': (_restoreJournal['target_snapshot'] ?? '')
            .toString(),
        'pre_restore_snapshot': (_restoreJournal['pre_restore_snapshot'] ?? '')
            .toString(),
      };
    }
    await persistence.writeConfig(config);
  }

  Future<Map<String, dynamic>> mount(
    String pluginId, {
    String? parentId,
    String source = 'runtime',
    String configLayer = 'runtime',
  }) async {
    final Plugin? plugin = _registry[pluginId];
    if (plugin == null) {
      return <String, dynamic>{'ok': false, 'error': '插件 $pluginId 未注册到内核目录'};
    }
    if (_nodes.containsKey(pluginId)) {
      return <String, dynamic>{'ok': false, 'error': '插件 $pluginId 已挂载'};
    }

    for (final String dep in plugin.requires) {
      if (!_services.containsKey(dep)) {
        return <String, dynamic>{
          'ok': false,
          'error': '插件 $pluginId 依赖服务 $dep 尚未挂载，拒绝挂载（不假装就绪）',
          'missing_dependency': dep,
        };
      }
    }

    if (plugin.tier == PluginTier.thirdParty && plugin.caps.isEmpty) {
      return <String, dynamic>{
        'ok': false,
        'error': '插件 $pluginId 为 T3 第三方且未声明 caps，拒绝挂载（fail-closed）',
      };
    }

    final String? declaredAddress = plugin.address;
    if (declaredAddress != null) {
      try {
        parsePluginAddress(declaredAddress);
      } on FormatException catch (e) {
        return <String, dynamic>{
          'ok': false,
          'error': '插件 $pluginId 地址非法：$declaredAddress（$e）',
        };
      }
    }
    final Future<void> Function(String, Map<String, dynamic>)? before =
        onBeforeMount;
    if (before != null && !_restoring) {
      try {
        await before(pluginId, <String, dynamic>{
          'tier': plugin.tier.wire,
          'address': plugin.address ?? pluginId,
          'provides_seams': plugin.providesSeams,
          'source': source,
        });
      } on Object catch (e) {
        return <String, dynamic>{'ok': false, 'error': '挂载前钩子拒绝：$e'};
      }
    }
    final List<Disposable> effects = <Disposable>[];
    final PluginContext scope = PluginContext._(
      this,
      effects,
      pluginId,
      caps: plugin.caps,
      tier: plugin.tier,
    );
    final PluginNode node = PluginNode(plugin, parentId, source, configLayer);
    try {
      await plugin.apply(scope);
      node.effects.addAll(effects);
      node.mountedAt = DateTime.now().toIso8601String();
      _nodes[pluginId] = node;
      if (parentId != null && _nodes[parentId] != null) {
        _nodes[parentId]!.children.add(pluginId);
      }
      emit('plugin.mounted', 'kernel', <String, dynamic>{
        'plugin': pluginId,
        'source': source,
        'effects': effects.length,
        'provides': plugin.providesSeams,
      });
      return <String, dynamic>{
        'ok': true,
        'plugin': pluginId,
        'effects': effects.length,
      };
    } on Object catch (e) {
      for (final Disposable d in effects.reversed) {
        try {
          d();
        } on Object {}
      }
      node.state = PluginNodeState.failed;
      node.error = '$e';
      emit('plugin.mount_failed', 'kernel', <String, dynamic>{
        'plugin': pluginId,
        'error': '$e',
      });
      return <String, dynamic>{'ok': false, 'error': '挂载失败：$e'};
    }
  }

  Future<Map<String, dynamic>> unmount(
    String pluginId, {
    String reason = 'user',
  }) async {
    final PluginNode? node = _nodes[pluginId];
    if (node == null) {
      return <String, dynamic>{'ok': false, 'error': '插件 $pluginId 未挂载'};
    }
    for (final String child in List<String>.of(node.children)) {
      await unmount(child, reason: 'parent:$pluginId');
    }
    final PluginContext scope = PluginContext._(
      this,
      null,
      pluginId,
      caps: node.plugin.caps,
      tier: node.plugin.tier,
    );
    try {
      await node.plugin.dispose(scope);
    } on Object {}
    for (final Disposable d in List<Disposable>.of(node.effects).reversed) {
      try {
        d();
      } on Object {}
    }
    final String? parentId = node.parentId;
    if (parentId != null && _nodes[parentId] != null) {
      _nodes[parentId]!.children.remove(pluginId);
    }
    _nodes.remove(pluginId);
    emit('plugin.unmounted', 'kernel', <String, dynamic>{
      'plugin': pluginId,
      'reason': reason,
      'effects': node.effects.length,
    });
    return <String, dynamic>{'ok': true, 'plugin': pluginId, 'reason': reason};
  }

  Future<Map<String, dynamic>> hotSwap(
    String pluginId,
    Plugin replacement,
  ) async {
    final PluginNode? old = _nodes[pluginId];
    if (old == null) {
      return <String, dynamic>{'ok': false, 'error': '插件 $pluginId 未挂载，无法热替换'};
    }
    if (replacement.id != pluginId) {
      return <String, dynamic>{
        'ok': false,
        'error': '替换插件 id(${replacement.id}) 必须等于目标槽位($pluginId)',
      };
    }
    final String? parentId = old.parentId;
    final String source = old.source;
    final String layer = old.configLayer;
    final Plugin previous = old.plugin;

    final Map<String, dynamic> off = await unmount(
      pluginId,
      reason: 'hot-swap',
    );
    if (off['ok'] != true) {
      return <String, dynamic>{'ok': false, 'error': '卸载旧插件失败：${off['error']}'};
    }
    registerPlugin(replacement);
    final Map<String, dynamic> on = await mount(
      pluginId,
      parentId: parentId,
      source: source,
      configLayer: layer,
    );
    if (on['ok'] == true) {
      emit('plugin.hot_swapped', 'kernel', <String, dynamic>{
        'plugin': pluginId,
        'from_version': previous.version,
        'to_version': replacement.version,
      });
      return <String, dynamic>{
        'ok': true,
        'plugin': pluginId,
        'from_version': previous.version,
        'to_version': replacement.version,
      };
    }

    registerPlugin(previous);
    final Map<String, dynamic> rollback = await mount(
      pluginId,
      parentId: parentId,
      source: source,
      configLayer: layer,
    );
    emit('plugin.hot_swap_rolled_back', 'kernel', <String, dynamic>{
      'plugin': pluginId,
      'reason': on['error'],
      'rollback_ok': rollback['ok'] == true,
    });
    return <String, dynamic>{
      'ok': false,
      'error': '热替换失败已回滚：${on['error']}',
      'rollback_ok': rollback['ok'] == true,
    };
  }

  Map<String, dynamic> verifyDependencies() {
    final List<Map<String, dynamic>> broken = <Map<String, dynamic>>[];
    for (final MapEntry<String, PluginNode> e in _nodes.entries) {
      for (final String dep in e.value.plugin.requires) {
        if (!_services.containsKey(dep)) {
          broken.add(<String, dynamic>{
            'plugin': e.key,
            'missing_service': dep,
          });
        }
      }
    }
    final Map<String, dynamic> result = <String, dynamic>{
      'ok': broken.isEmpty,
      'checked': _nodes.length,
      'broken': broken,
    };
    emit('kernel.dependencies_verified', 'kernel', result);
    return result;
  }

  Future<Map<String, dynamic>> setProvider(
    String seamName,
    String providerId,
  ) async {
    final CapabilitySeam? s = _seams[seamName];
    if (s == null) {
      return <String, dynamic>{'ok': false, 'error': '接缝 $seamName 不存在'};
    }
    if (!s.providers.containsKey(providerId)) {
      return <String, dynamic>{
        'ok': false,
        'error': '接缝 $seamName 无 provider $providerId',
        'available': s.providers.keys.toList(),
      };
    }
    final String previous = s.activeProviderId;
    s.activeProviderId = providerId;
    emit('seam.provider_changed', 'kernel', <String, dynamic>{
      'seam': seamName,
      'from': previous,
      'to': providerId,
      'affected_consumers': List<String>.of(s.consumers),
    });
    return <String, dynamic>{
      'ok': true,
      'seam': seamName,
      'previous': previous,
      'active': providerId,
      'affected_consumers': List<String>.of(s.consumers),
    };
  }

  Future<Map<String, dynamic>> invoke(
    String seamName,
    String method,
    Map<String, dynamic> args, {
    String caller = kRootCaller,
    List<String> caps = const <String>[],
    bool trustedRoot = false,
  }) async {
    final CapabilitySeam? s = _seams[seamName];
    if (s == null) {
      return <String, dynamic>{'ok': false, 'error': '接缝 $seamName 不存在'};
    }

    final String effectiveCaller = (caller == kRootCaller && !trustedRoot)
        ? kUntrustedCaller
        : caller;

    if (effectiveCaller != kRootCaller) {
      final Plugin? registered = _nodes[effectiveCaller]?.plugin;
      if (registered == null) {
        emit('seam.denied', 'kernel', <String, dynamic>{
          'seam': seamName,
          'caller': effectiveCaller,
          'reason': 'unknown_caller',
        });
        return <String, dynamic>{
          'ok': false,
          'error': '未知调用方 $effectiveCaller：未在内核登记的插件身份无权调用接缝 $seamName',
        };
      }
      final List<String> need = seamCaps[seamName] ?? const <String>[];
      final List<String> effectiveCaps = registered.caps;
      final List<String> missing = need
          .where((String c) => !effectiveCaps.contains(c))
          .toList();
      if (registered.tier == PluginTier.thirdParty && effectiveCaps.isEmpty) {
        emit('seam.denied', 'kernel', <String, dynamic>{
          'seam': seamName,
          'caller': effectiveCaller,
          'missing_caps': need,
        });
        return <String, dynamic>{
          'ok': false,
          'error': 'T3 插件 $effectiveCaller 未声明 caps，无权调用接缝 $seamName',
          'missing_caps': need,
        };
      }
      if (missing.isNotEmpty) {
        emit('seam.denied', 'kernel', <String, dynamic>{
          'seam': seamName,
          'caller': effectiveCaller,
          'missing_caps': missing,
        });
        return <String, dynamic>{
          'ok': false,
          'error': '调用方 $effectiveCaller 缺少能力令牌：$missing（接缝 $seamName）',
          'missing_caps': missing,
        };
      }
    }
    final InvokeGuard? guard = invokeGuard;
    if (guard != null) {
      bool allowed = false;
      try {
        allowed = await guard(seamName, method, args, effectiveCaller);
      } on Object catch (e) {
        return <String, dynamic>{'ok': false, 'error': '调用守卫异常，拒绝执行：$e'};
      }
      if (!allowed) {
        emit('seam.denied', 'kernel', <String, dynamic>{
          'seam': seamName,
          'caller': effectiveCaller,
          'reason': 'guard_rejected',
        });
        return <String, dynamic>{
          'ok': false,
          'error': '调用被守卫拒绝：$seamName.$method',
        };
      }
    }
    final SeamProviderEntry? p = s.providers[s.activeProviderId];
    if (p == null) {
      return <String, dynamic>{
        'ok': false,
        'error': '接缝 $seamName 未激活任何 provider（绝不伪造执行）',
      };
    }
    try {
      final Map<String, dynamic> result = await p.invoke(method, args);
      emit('seam.invoke', 'kernel', <String, dynamic>{
        'seam': seamName,
        'provider': p.id,
        'method': method,
        'ok': result['ok'] == true,
      });
      return <String, dynamic>{
        'ok': true,
        'seam': seamName,
        'provider': p.id,
        'method': method,
        'result': result,
      };
    } on Object catch (e) {
      return <String, dynamic>{'ok': false, 'error': '接缝调用失败：$e'};
    }
  }

  String composeSystemPrompt() {
    final StringBuffer buf = StringBuffer();
    for (final MapEntry<String, PromptSectionBuilder> e
        in _promptSections.entries) {
      try {
        final String text = e.value();
        if (text.trim().isNotEmpty) buf.writeln(text.trim());
      } on Object {}
    }
    return buf.toString().trim();
  }

  List<ConfigEntry> composeConfig() {
    final Map<String, ConfigEntry> out = <String, ConfigEntry>{};
    void layer(String name, Map<String, dynamic> patch) {
      patch.forEach((String k, dynamic v) {
        out[k] = ConfigEntry(k, v, name);
      });
    }

    for (final Bundle b in _profile.bundles) {
      layer('bundle:${b.id}', b.patch);
    }
    layer('profile:${_profile.id}', _profile.patch);
    layer('home', _homePatch);
    layer('runtime', _runtimePatch);
    return out.values.toList();
  }

  Map<String, dynamic> dumpConfig() => <String, dynamic>{
    'profile': _profile.toJson(),
    'home_patch': _homePatch,
    'runtime_patch': _runtimePatch,
    'mode': _profile.mode.label,
    'layers': <String>[
      ..._profile.bundles.map((Bundle b) => 'bundle:${b.id}'),
      'profile:${_profile.id}',
      'home',
      'runtime',
    ],
    'entries': composeConfig().map((ConfigEntry e) => e.toJson()).toList(),
  };

  Future<List<KernelEvent>> replay({int? fromSeq, String? topic}) async {
    final List<KernelEvent> all = (await persistence.readEvents())
        .map(KernelEvent.fromJson)
        .toList();
    return all
        .where(
          (KernelEvent e) =>
              (fromSeq == null || e.seq >= fromSeq) &&
              (topic == null || e.topic == topic),
        )
        .toList();
  }

  Future<List<KernelEvent>> search(String query) async {
    final List<KernelEvent> all = await replay();
    final String q = query.toLowerCase();
    return all
        .where(
          (KernelEvent e) =>
              e.topic.toLowerCase().contains(q) ||
              jsonEncode(e.data).toLowerCase().contains(q),
        )
        .toList();
  }

  Future<int> fork(int fromSeq) async {
    final KernelEvent ev = emit('session.fork', 'kernel', <String, dynamic>{
      'from_seq': fromSeq,
    });
    return ev.seq;
  }

  List<Map<String, dynamic>> listPages() =>
      _pages.map((KernelPage p) => p.toJson()).toList();

  Map<String, dynamic> addPage(
    String id,
    Map<String, dynamic> meta, {
    String owner = 'runtime',
  }) {
    if (id.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '页面 id 不能为空'};
    }
    if (_pages.any((KernelPage p) => p.id == id)) {
      return <String, dynamic>{'ok': false, 'error': '页面 $id 已存在'};
    }
    final KernelPage page = KernelPage(
      id,
      Map<String, dynamic>.from(meta),
      owner,
    );
    _pages.add(page);
    emit('kernel.page_added', 'kernel', <String, dynamic>{'page': id});
    return <String, dynamic>{'ok': true, 'page': page.toJson()};
  }

  Map<String, dynamic> removePage(String id) {
    final int idx = _pages.indexWhere((KernelPage p) => p.id == id);
    if (idx < 0) {
      return <String, dynamic>{'ok': false, 'error': '页面 $id 不存在'};
    }
    final KernelPage removed = _pages.removeAt(idx);
    emit('kernel.page_removed', 'kernel', <String, dynamic>{'page': id});
    return <String, dynamic>{'ok': true, 'page': removed.toJson()};
  }

  Map<String, dynamic> reorderPages(List<String> ids) {
    final Set<String> current = _pages.map((KernelPage p) => p.id).toSet();
    if (ids.length != _pages.length ||
        ids.toSet().length != ids.length ||
        !ids.every(current.contains)) {
      return <String, dynamic>{
        'ok': false,
        'error': 'reorder 的 ids 必须是当前页面 id 的一个无重复排列',
        'current': current.toList(),
      };
    }
    final Map<String, KernelPage> byId = <String, KernelPage>{
      for (final KernelPage p in _pages) p.id: p,
    };
    _pages.setAll(0, ids.map((String id) => byId[id]!).toList());
    emit('kernel.page_reordered', 'kernel', <String, dynamic>{'order': ids});
    return <String, dynamic>{'ok': true, 'order': listPages()};
  }

  List<Map<String, dynamic>> listWidgetSlots() => _widgetSlots.entries
      .map(
        (MapEntry<String, Map<String, dynamic>> e) => <String, dynamic>{
          'id': e.key,
          'meta': Map<String, dynamic>.from(e.value),
        },
      )
      .toList();

  Map<String, dynamic> setTextOverride(
    String locale,
    String key,
    String value,
  ) {
    if (locale.isEmpty || key.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': 'locale 与 key 不能为空'};
    }
    _textOverrides.putIfAbsent(locale, () => <String, String>{})[key] = value;
    emit('kernel.text_override_set', 'kernel', <String, dynamic>{
      'locale': locale,
      'key': key,
    });
    return <String, dynamic>{
      'ok': true,
      'entry': <String, dynamic>{'locale': locale, 'key': key, 'value': value},
    };
  }

  String? getTextOverride(String locale, String key) =>
      _textOverrides[locale]?[key];

  List<Map<String, dynamic>> listTextOverrides() {
    final List<Map<String, dynamic>> out = <Map<String, dynamic>>[];
    _textOverrides.forEach((String locale, Map<String, String> byKey) {
      byKey.forEach((String key, String value) {
        out.add(<String, dynamic>{
          'locale': locale,
          'key': key,
          'value': value,
        });
      });
    });
    return out;
  }

  Map<String, dynamic> setPermissionPolicy(
    String id,
    Map<String, dynamic> policy,
  ) {
    if (id.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '权限策略 id 不能为空'};
    }
    _permissionPolicies[id] = Map<String, dynamic>.from(policy);
    emit('kernel.permission_policy_set', 'kernel', <String, dynamic>{'id': id});
    return <String, dynamic>{
      'ok': true,
      'entry': <String, dynamic>{
        'id': id,
        'policy': Map<String, dynamic>.from(_permissionPolicies[id]!),
      },
    };
  }

  List<Map<String, dynamic>> listPermissionPolicies() => _permissionPolicies
      .entries
      .map(
        (MapEntry<String, Map<String, dynamic>> e) => <String, dynamic>{
          'id': e.key,
          'policy': Map<String, dynamic>.from(e.value),
        },
      )
      .toList();

  static const Set<String> _mutationActions = <String>{
    'mount',
    'unmount',
    'set_provider',
    'set_mode',
    'set_patch',
    'rollback',
    'snapshot',
    'fork',

    'resolve_dirty',
  };

  static const Set<String> _ownerAllowedActions = <String>{
    'pages',
    'text_overrides',
    'permission_policies',
  };

  bool _isMutation(String action, Map<String, dynamic> p) {
    if (_mutationActions.contains(action)) return true;
    switch (action) {
      case 'pages':
        return <String>{
          'add',
          'remove',
          'reorder',
        }.contains((p['op'] ?? 'list').toString());
      case 'text_overrides':
        return (p['op'] ?? 'list').toString() == 'set';
      case 'permission_policies':
        return (p['op'] ?? 'list').toString() == 'set';
      case 'describe':
      case 'status':
      case 'tree':
      case 'seams':
      case 'modes':
      case 'dump_config':
      case 'widget_slots':
      case 'compose_prompt':
      case 'events':
      case 'search':
      case 'snapshots':
      case 'invoke':
        return false;
      default:
        return true;
    }
  }

  bool _mutationAllowed(
    String action,
    Map<String, dynamic> p,
    bool trustedRoot,
    String? pluginId,
  ) {
    if (trustedRoot) return true;
    if (pluginId == null || pluginId.isEmpty) return false;
    if (_ownerAllowedActions.contains(action)) {
      return _ownsMutationTarget(action, p, pluginId);
    }

    final _ControlEntry? entry = _controlActions[action];
    if (entry != null) return entry.owner == pluginId;
    return false;
  }

  bool _ownsMutationTarget(
    String action,
    Map<String, dynamic> p,
    String pluginId,
  ) {
    switch (action) {
      case 'pages':
        final String op = (p['op'] ?? 'list').toString();
        if (op == 'add') return true;
        if (op == 'remove') {
          final String id = (p['id'] ?? '').toString();
          for (final KernelPage page in _pages) {
            if (page.id == id) return page.owner == pluginId;
          }
          return false;
        }
        if (op == 'reorder') {
          return _pages.every((KernelPage e) => e.owner == pluginId);
        }
        return false;
      case 'text_overrides':
        return (p['op'] ?? 'list').toString() == 'set';
      case 'permission_policies':
        return (p['op'] ?? 'list').toString() == 'set';
      default:
        return false;
    }
  }

  Future<Map<String, dynamic>> handle(
    String action,
    Map<String, dynamic> p, {
    bool trustedRoot = false,
    String? pluginId,
  }) async {
    if (_isMutation(action, p) &&
        !_mutationAllowed(action, p, trustedRoot, pluginId)) {
      emit('seam.denied', 'kernel', <String, dynamic>{
        'action': action,
        'caller': (p['caller'] ?? kUntrustedCaller).toString(),
        'reason': 'mutation_requires_root',
      });
      return <String, dynamic>{
        'ok': false,
        'error':
            '改动类动作 $action 须由 UI（root）发起，或由动作 owner 插件自身在 allowlist 内发起；未表明身份的调用方无权执行',
      };
    }

    if (_restoreDirty &&
        _isMutation(action, p) &&
        action != 'rollback' &&
        action != 'resolve_dirty') {
      emit('seam.denied', 'kernel', <String, dynamic>{
        'action': action,
        'reason': 'restore_dirty',
        'journal': _restoreJournalSummary(),
      });
      return <String, dynamic>{
        'ok': false,
        'error':
            '内核处于回退脏态，改动类动作 $action 被拒绝：$_restoreDirtyReason。'
            '请先 rollback（重试同一快照或回滚到备份）或 resolve_dirty 显式确认接受',
        'dirty': true,
        'restore_dirty': true,
        'reason': _restoreDirtyReason,
        'journal': _restoreJournalSummary(),
      };
    }
    switch (action) {
      case 'describe':
      case 'status':
        return <String, dynamic>{
          'ok': true,
          'booted': _booted,
          'profile': _profile.id,
          'mode': _profile.mode.label,
          'mounted': mountedCount,
          'seams': _seams.length,
          'services': _services.length,
          'control_actions': _controlActions.length,
          'prompt_sections': _promptSections.length,
          'event_seq': _seq,

          'restore_dirty': _restoreDirty,
          'restore_dirty_reason': _restoreDirtyReason,
          'restore_dirty_at': _restoreDirtyAt,
          'restore_dirty_phase': _restoreDirtyPhase,
          'restore_journal': _restoreJournalSummary(),
        };
      case 'tree':
        return <String, dynamic>{
          'ok': true,
          'nodes': _nodes.values.map((PluginNode n) => n.toJson()).toList(),
          'catalog': _registry.keys.toList(),
        };
      case 'seams':
        return <String, dynamic>{
          'ok': true,
          'seams': _seams.values.map((CapabilitySeam s) => s.toJson()).toList(),
        };
      case 'modes':
        return <String, dynamic>{
          'ok': true,
          'active': _profile.mode.label,
          'modes': RunMode.values
              .map(
                (RunMode m) => <String, dynamic>{
                  'id': m.label,
                  'description': m.description,
                },
              )
              .toList(),
        };
      case 'dump_config':
        return <String, dynamic>{'ok': true, ...dumpConfig()};
      case 'set_provider':
        return await setProvider(
          (p['seam'] ?? '').toString(),
          (p['provider'] ?? '').toString(),
        );
      case 'verify_deps':
        return verifyDependencies();
      case 'invoke':
        final Map<String, dynamic> args = p['args'] is Map
            ? Map<String, dynamic>.from(p['args'] as Map)
            : <String, dynamic>{};

        return await invoke(
          (p['seam'] ?? '').toString(),
          (p['method'] ?? '').toString(),
          args,
          caller: (p['caller'] ?? kUntrustedCaller).toString(),
          trustedRoot: trustedRoot,
        );
      case 'set_mode':
        return await _setMode((p['mode'] ?? '').toString());
      case 'set_patch':
        return await _setPatch(
          (p['layer'] ?? 'runtime').toString(),
          p['key']?.toString() ?? '',
          p['value'],
          bundleId: p['bundle']?.toString(),
        );
      case 'pages':
        return _pagesAction(p, owner: pluginId);
      case 'text_overrides':
        return _textOverridesAction(p);
      case 'permission_policies':
        return _permissionPoliciesAction(p);
      case 'widget_slots':
        return <String, dynamic>{'ok': true, 'slots': listWidgetSlots()};
      case 'compose_prompt':
        return <String, dynamic>{'ok': true, 'prompt': composeSystemPrompt()};
      case 'events':
        final int from = (p['from_seq'] is num)
            ? (p['from_seq'] as num).toInt()
            : 0;
        final String? topic = p['topic']?.toString();
        final List<KernelEvent> evs = await replay(
          fromSeq: from > 0 ? from : null,
          topic: topic,
        );
        return <String, dynamic>{
          'ok': true,
          'events': evs.map((KernelEvent e) => e.toJson()).toList(),
          'count': evs.length,
        };
      case 'search':
        final List<KernelEvent> evs = await search(
          (p['query'] ?? '').toString(),
        );
        return <String, dynamic>{
          'ok': true,
          'events': evs.map((KernelEvent e) => e.toJson()).toList(),
          'count': evs.length,
        };
      case 'fork':
        final int from = (p['from_seq'] is num)
            ? (p['from_seq'] as num).toInt()
            : 0;
        return <String, dynamic>{'ok': true, 'fork_seq': await fork(from)};
      case 'mount':
        return await mount((p['plugin'] ?? '').toString());
      case 'unmount':
        return await unmount((p['plugin'] ?? '').toString());
      case 'snapshot':
        final Map<String, dynamic> snapJson = captureSnapshot(
          (p['label'] ?? '').toString(),
        );

        final bool persisted = await _persistSnapshotsBestEffort();
        return <String, dynamic>{
          'ok': true,
          'snapshot': snapJson,
          'persisted': persisted,
        };
      case 'snapshots':
        return <String, dynamic>{
          'ok': true,
          'snapshots': _kernelSnapshots
              .map((KernelSnapshot s) => s.toJson())
              .toList(),
        };
      case 'rollback':
        return await restoreSnapshot((p['id'] ?? '').toString());
      case 'resolve_dirty':
        if (!_restoreDirty) {
          return <String, dynamic>{
            'ok': false,
            'error': '内核未处于回退脏态，无需 resolve_dirty',
          };
        }
        if (p['accept'] != true) {
          return <String, dynamic>{
            'ok': false,
            'error': 'resolve_dirty 须显式传 accept: true，确认接受当前半回退状态',
          };
        }
        final Map<String, dynamic> resolvedJournal = _restoreJournalSummary();
        _restoreDirty = false;
        _restoreDirtyReason = '';
        _restoreDirtyAt = '';
        _restoreDirtyPhase = '';
        _restoreJournal['phase'] = 'resolved';

        await _persistDirtyState();
        emit('kernel.restore_dirty_resolved', 'kernel', <String, dynamic>{
          'accepted': true,
          'journal': resolvedJournal,
        });
        return <String, dynamic>{
          'ok': true,
          'cleared': true,
          'journal': resolvedJournal,
        };
      default:
        final _ControlEntry? entry = _controlActions[action];
        if (entry != null) {
          try {
            return await entry.handler(p);
          } on Object catch (e) {
            return <String, dynamic>{'ok': false, 'error': '$e'};
          }
        }
        return <String, dynamic>{'ok': false, 'error': '未知内核动作：$action'};
    }
  }

  Map<String, dynamic> captureSnapshot(String label) {
    final KernelSnapshot snap = KernelSnapshot(
      id: 'ksnap-${++_snapshotSeq}-${DateTime.now().millisecondsSinceEpoch}',
      label: label.isEmpty ? '内核快照' : label,
      at: DateTime.now().toIso8601String(),
      nodes: _nodes.values
          .map(
            (PluginNode n) => <String, dynamic>{
              'id': n.plugin.id,
              'parent': n.parentId,
              'source': n.source,
              'config_layer': n.configLayer,
              'tier': n.plugin.tier.wire,
            },
          )
          .toList(),
      seams: _seams.values
          .map(
            (CapabilitySeam sm) => <String, dynamic>{
              'name': sm.name,
              'active': sm.activeProviderId,
              'providers': sm.providers.keys.toList(),
            },
          )
          .toList(),
      services: _services.keys.toList(),
      mode: _booted ? _profile.mode.label : '',
      seq: _seq,
    );
    _kernelSnapshots.add(snap);
    while (_kernelSnapshots.length > snapshotLimit) {
      _kernelSnapshots.removeAt(0);
    }
    emit('kernel.snapshot', 'kernel', <String, dynamic>{
      'id': snap.id,
      'label': snap.label,
      'nodes': snap.nodes.length,
    });
    return snap.toJson();
  }

  Map<String, dynamic> _preflightSnapshot(KernelSnapshot snap) {
    final List<String> errors = <String>[];
    for (final Map<String, dynamic> n in snap.nodes) {
      final String pid = (n['id'] ?? '').toString();
      if (pid.isEmpty) {
        errors.add('快照含空插件 id');
        continue;
      }
      if (!_registry.containsKey(pid)) {
        errors.add('插件 $pid 未注册到内核目录');
      }
    }

    final Set<String> snapServices = snap.services.toSet();
    for (final Map<String, dynamic> n in snap.nodes) {
      final String pid = (n['id'] ?? '').toString();
      final Plugin? plugin = _registry[pid];
      if (plugin == null) continue;
      for (final String dep in plugin.requires) {
        if (!snapServices.contains(dep)) {
          errors.add(
            '插件 $pid 依赖服务 $dep 在快照服务集内不存在，'
            '回退后无法满足',
          );
        }
      }
    }
    final Set<String> snapIds = snap.nodeIds;
    for (final Map<String, dynamic> sm in snap.seams) {
      final String name = (sm['name'] ?? '').toString();
      final String active = (sm['active'] ?? '').toString();
      if (active.isEmpty) continue;
      final CapabilitySeam? seam = _seams[name];
      if (seam == null) continue;
      final SeamProviderEntry? entry = seam.providers[active];
      if (entry == null) continue;
      final String owner = entry.ownerPlugin;
      if (!snapIds.contains(owner) && !_nodes.containsKey(owner)) {
        errors.add(
          '接缝 $name 目标 provider $active 的 owner $owner '
          '既不在快照集内也未挂载，回退后会被卸载',
        );
      }
    }
    if (snap.mode.isNotEmpty &&
        !<String>{
          'standard',
          'ptc',
          'minimal',
          'creator',
        }.contains(snap.mode)) {
      errors.add('快照模式 ${snap.mode} 无法解析');
    }
    return <String, dynamic>{'ok': errors.isEmpty, 'errors': errors};
  }

  Map<String, dynamic> _restoreJournalSummary() => <String, dynamic>{
    'target_snapshot': _restoreJournal['target_snapshot'],
    'pre_restore_snapshot': _restoreJournal['pre_restore_snapshot'],
    'phase': _restoreJournal['phase'],
    'failed_phase': _restoreJournal['failed_phase'],
    'failed_plugin': _restoreJournal['failed_plugin'],
    'done_unmounts': List<String>.from(
      (_restoreJournal['done_unmounts'] as List?) ?? const <String>[],
    ),
    'done_mounts': List<String>.from(
      (_restoreJournal['done_mounts'] as List?) ?? const <String>[],
    ),
    'failed_mounts':
        ((_restoreJournal['failed_mounts'] as List?) ?? const <dynamic>[])
            .whereType<Map>()
            .map((Map m) => Map<String, dynamic>.from(m))
            .toList(),
    'failed_unmounts':
        ((_restoreJournal['failed_unmounts'] as List?) ?? const <dynamic>[])
            .whereType<Map>()
            .map((Map m) => Map<String, dynamic>.from(m))
            .toList(),
    'boot_errors': List<String>.from(
      (_restoreJournal['boot_errors'] as List?) ?? const <String>[],
    ),
    'at': _restoreJournal['at'],
  };

  Future<Map<String, dynamic>> _failRestore({
    required String phase,
    String failedPlugin = '',
    required String error,
    required List<String> doneUnmounts,
    required List<String> doneMounts,
    Map<String, dynamic>? extra,
  }) async {
    _restoreDirty = true;
    _restoreDirtyAt = DateTime.now().toIso8601String();
    _restoreDirtyPhase = 'restore';
    _restoreJournal['phase'] = phase;
    _restoreJournal['failed_phase'] = phase;
    _restoreJournal['failed_plugin'] = failedPlugin;
    _restoreJournal['done_unmounts'] = List<String>.from(doneUnmounts);
    _restoreJournal['done_mounts'] = List<String>.from(doneMounts);
    final String target = (_restoreJournal['target_snapshot'] ?? '').toString();
    final String pre = (_restoreJournal['pre_restore_snapshot'] ?? '')
        .toString();
    _restoreDirtyReason = '回退到快照 $target 在 $phase 阶段失败：$error';
    final Map<String, dynamic> result = <String, dynamic>{
      'ok': false,
      'dirty': true,
      'failed_phase': phase,
      'failed_plugin': failedPlugin,
      'error': error,
      'snapshot': target,
      'pre_restore_snapshot': pre,
      'completed': <String, dynamic>{
        'unmounted': List<String>.from(doneUnmounts),
        'mounted': List<String>.from(doneMounts),
      },
      'resume': <String, dynamic>{'retry_same': target, 'restore_pre': pre},
      'journal': _restoreJournalSummary(),
    };
    if (extra != null) result.addAll(extra);
    emit('kernel.rollback_failed', 'kernel', <String, dynamic>{
      'snapshot': target,
      'phase': phase,
      'failed_plugin': failedPlugin,
      'error': error,
      'pre_restore_snapshot': pre,
    });

    await _persistDirtyState();
    return result;
  }

  Future<Map<String, dynamic>> restoreSnapshot(String id) async {
    KernelSnapshot? snap;
    for (final KernelSnapshot s in _kernelSnapshots) {
      if (s.id == id) snap = s;
    }
    if (snap == null) {
      return <String, dynamic>{'ok': false, 'error': '内核快照不存在：$id'};
    }
    final Map<String, dynamic> preflight = _preflightSnapshot(snap);
    if (preflight['ok'] != true) {
      return <String, dynamic>{
        'ok': false,
        'phase': 'preflight',
        'error': '回退预检失败：${(preflight['errors'] as List).join('；')}',
        'errors': preflight['errors'],
        'snapshot': id,
      };
    }
    final Map<String, dynamic> preSnap = captureSnapshot('回退前自动备份');
    final String preSnapId = (preSnap['id'] ?? '').toString();

    await _persistSnapshotsBestEffort();
    final List<String> doneUnmounts = <String>[];
    final List<String> doneMounts = <String>[];
    _restoring = true;
    _restoreDirty = true;
    _restoreDirtyReason = '正在回退到快照 $id';
    _restoreJournal = <String, dynamic>{
      'target_snapshot': id,
      'pre_restore_snapshot': preSnapId,
      'phase': 'unmount',
      'done_unmounts': <String>[],
      'done_mounts': <String>[],
      'failed_plugin': '',
      'failed_phase': '',
      'at': DateTime.now().toIso8601String(),
    };
    try {
      final Set<String> keep = snap.nodeIds;
      for (final String pid in List<String>.of(_nodes.keys)) {
        if (!keep.contains(pid)) {
          if (!_nodes.containsKey(pid)) continue;
          final Set<String> before = _nodes.keys.toSet();
          final Map<String, dynamic> r = await unmount(pid, reason: 'rollback');
          doneUnmounts.addAll(before.difference(_nodes.keys.toSet()));
          _restoreJournal['done_unmounts'] = List<String>.from(doneUnmounts);
          if (r['ok'] != true) {
            return await _failRestore(
              phase: 'unmount',
              failedPlugin: pid,
              error: '回退失败：插件 $pid 无法卸载（${r['error']}）',
              doneUnmounts: doneUnmounts,
              doneMounts: doneMounts,
            );
          }
        }
      }

      _restoreJournal['phase'] = 'remount';
      for (final Map<String, dynamic> n in snap.nodes) {
        final String pid = (n['id'] ?? '').toString();
        if (pid.isEmpty || _nodes.containsKey(pid)) continue;
        final Map<String, dynamic> r = await mount(
          pid,
          parentId: n['parent']?.toString(),
          source: (n['source'] ?? 'runtime').toString(),
          configLayer: (n['config_layer'] ?? 'runtime').toString(),
        );
        if (r['ok'] != true) {
          return await _failRestore(
            phase: 'remount',
            failedPlugin: pid,
            error: '回退失败：插件 $pid 无法重新挂载（${r['error']}）',
            doneUnmounts: doneUnmounts,
            doneMounts: doneMounts,
          );
        }
        doneMounts.add(pid);
        _restoreJournal['done_mounts'] = List<String>.from(doneMounts);
      }

      _restoreJournal['phase'] = 'seams';
      for (final Map<String, dynamic> sm in snap.seams) {
        final String name = (sm['name'] ?? '').toString();
        final String active = (sm['active'] ?? '').toString();
        if (active.isEmpty) continue;
        final CapabilitySeam? seam = _seams[name];
        if (seam == null || !seam.providers.containsKey(active)) {
          return await _failRestore(
            phase: 'seams',
            error: '回退失败：接缝 $name 的目标 provider $active 不存在',
            doneUnmounts: doneUnmounts,
            doneMounts: doneMounts,
            extra: <String, dynamic>{
              'failed_seam': name,
              'failed_provider': active,
            },
          );
        }
        seam.activeProviderId = active;
      }

      _restoreJournal['phase'] = 'mode';
      if (_booted && snap.mode.isNotEmpty && snap.mode != _profile.mode.label) {
        final Map<String, dynamic> r = await _setMode(snap.mode);
        if (r['ok'] != true) {
          return await _failRestore(
            phase: 'mode',
            error: '回退失败：模式恢复失败（${r['error']}）',
            doneUnmounts: doneUnmounts,
            doneMounts: doneMounts,
            extra: <String, dynamic>{'mode_result': r},
          );
        }
      }
      _restoreJournal['phase'] = 'done';
      _restoreDirty = false;
      _restoreDirtyReason = '';
      _restoreDirtyAt = '';
      _restoreDirtyPhase = '';

      await _persistDirtyState();
      emit('kernel.rollback', 'kernel', <String, dynamic>{
        'snapshot': id,
        'mounted': mountedCount,
        'pre_restore_snapshot': preSnapId,
      });
      return <String, dynamic>{
        'ok': true,
        'snapshot': id,
        'mounted': mountedCount,
        'pre_restore_snapshot': preSnapId,
      };
    } finally {
      _restoring = false;
    }
  }

  Future<Map<String, dynamic>> _setMode(String mode) async {
    final RunMode next = RunModeX.parse(mode);
    final RunMode prev = _profile.mode;
    _profile.mode = next;
    emit('kernel.mode_changed', 'kernel', <String, dynamic>{
      'mode': next.label,
    });

    Map<String, dynamic>? applied;
    Object? applyError;
    try {
      applied = await _applyProfile(reset: false);
    } on Object catch (e) {
      applyError = e;
    }
    if (applyError == null && applied != null && applied['ok'] == true) {
      return <String, dynamic>{
        'ok': true,
        'mode': next.label,
        'mounted': mountedCount,
      };
    }

    final List<dynamic> failedMounts = applied == null
        ? <dynamic>[]
        : (applied['failed_mounts'] as List?) ?? <dynamic>[];
    final List<dynamic> failedUnmounts = applied == null
        ? <dynamic>[]
        : (applied['failed_unmounts'] as List?) ?? <dynamic>[];
    final String error = applyError != null
        ? '切换模式失败：$applyError'
        : '切换模式 ${next.label} 未完全应用';
    Map<String, dynamic> rollback = <String, dynamic>{'ok': false};
    try {
      _profile.mode = prev;
      final Map<String, dynamic> reapplied = await _applyProfile(reset: false);
      if (reapplied['ok'] == true) {
        rollback = <String, dynamic>{'ok': true};
      } else {
        rollback = <String, dynamic>{
          'ok': false,
          'error': '回滚重应用未完全收敛',
          'failed_mounts': reapplied['failed_mounts'],
          'failed_unmounts': reapplied['failed_unmounts'],
        };
      }
    } on Object catch (e) {
      rollback = <String, dynamic>{'ok': false, 'error': '$e'};
    }
    if (rollback['ok'] != true) {
      _restoreDirty = true;
      _restoreDirtyAt = DateTime.now().toIso8601String();
      _restoreDirtyReason =
          'set_mode rollback failed：模式切换 ${next.label} 失败后回滚到 ${prev.label} 未完全收敛';
      _restoreDirtyPhase = 'mode';
      _restoreJournal['phase'] = 'mode';
      _restoreJournal['failed_phase'] = 'mode';
      await _persistDirtyState();
    }
    emit('kernel.mode_rollback', 'kernel', <String, dynamic>{
      'attempted': next.label,
      'restored': prev.label,
      'failed_mounts': failedMounts,
      'failed_unmounts': failedUnmounts,
      'rollback_ok': rollback['ok'] == true,
    });

    emit('kernel.mode_changed', 'kernel', <String, dynamic>{
      'mode': prev.label,
    });
    return <String, dynamic>{
      'ok': false,
      'error': error,
      'mode': next.label,
      'failed_mounts': failedMounts,
      'failed_unmounts': failedUnmounts,
      'restored_mode': prev.label,
      'rollback': rollback,
    };
  }

  Map<String, dynamic> _pagesAction(Map<String, dynamic> p, {String? owner}) {
    final String op = (p['op'] ?? 'list').toString();
    switch (op) {
      case 'list':
        return <String, dynamic>{'ok': true, 'pages': listPages()};
      case 'add':
        return addPage(
          (p['id'] ?? '').toString(),
          p['meta'] is Map
              ? Map<String, dynamic>.from(p['meta'] as Map)
              : <String, dynamic>{},
          owner: owner ?? 'runtime',
        );
      case 'remove':
        return removePage((p['id'] ?? '').toString());
      case 'reorder':
        return reorderPages(
          p['ids'] is List
              ? (p['ids'] as List).map((dynamic e) => e.toString()).toList()
              : <String>[],
        );
      default:
        return <String, dynamic>{
          'ok': false,
          'error': '未知 pages 操作：$op（list/add/remove/reorder）',
        };
    }
  }

  Map<String, dynamic> _textOverridesAction(Map<String, dynamic> p) {
    final String op = (p['op'] ?? 'list').toString();
    final String locale = (p['locale'] ?? '').toString();
    final String key = (p['key'] ?? '').toString();
    switch (op) {
      case 'list':
        return <String, dynamic>{'ok': true, 'overrides': listTextOverrides()};
      case 'get':
        final String? v = getTextOverride(locale, key);
        return <String, dynamic>{
          'ok': true,
          'locale': locale,
          'key': key,
          'value': v,
          'found': v != null,
        };
      case 'set':
        return setTextOverride(locale, key, (p['value'] ?? '').toString());
      default:
        return <String, dynamic>{
          'ok': false,
          'error': '未知 text_overrides 操作：$op（set/get/list）',
        };
    }
  }

  Map<String, dynamic> _permissionPoliciesAction(Map<String, dynamic> p) {
    final String op = (p['op'] ?? 'list').toString();
    switch (op) {
      case 'list':
        return <String, dynamic>{
          'ok': true,
          'policies': listPermissionPolicies(),
        };
      case 'set':
        return setPermissionPolicy(
          (p['id'] ?? '').toString(),
          p['policy'] is Map
              ? Map<String, dynamic>.from(p['policy'] as Map)
              : <String, dynamic>{},
        );
      default:
        return <String, dynamic>{
          'ok': false,
          'error': '未知 permission_policies 操作：$op（set/list）',
        };
    }
  }

  Future<Map<String, dynamic>> _setPatch(
    String layer,
    String key,
    Object? value, {
    String? bundleId,
  }) async {
    if (key.isEmpty) {
      return <String, dynamic>{'ok': false, 'error': '缺少配置 key'};
    }
    String effectiveLayer = layer;
    if (layer == 'bundle' || layer.startsWith('bundle:')) {
      final String bid =
          bundleId ??
          (layer.contains(':') ? layer.substring(layer.indexOf(':') + 1) : '');
      Bundle? target;
      for (final Bundle b in _profile.bundles) {
        if (b.id == bid) {
          target = b;
          break;
        }
      }
      if (target == null) {
        return <String, dynamic>{
          'ok': false,
          'error':
              '未知 bundle：$bid（当前 bundles: '
              '${_profile.bundles.map((Bundle b) => b.id).join(', ')}）',
        };
      }
      target.patch[key] = value;
      effectiveLayer = 'bundle:${target.id}';
      await _persistConfig();
    } else {
      switch (layer) {
        case 'home':
          _homePatch[key] = value;
          await _persistConfig();
          break;
        case 'runtime':
          _runtimePatch[key] = value;
          break;
        case 'profile':
          _profile.patch[key] = value;
          await _persistConfig();
          break;
        default:
          return <String, dynamic>{
            'ok': false,
            'error': '未知配置层：$layer（bundle/bundle:<id>/home/runtime/profile）',
          };
      }
    }
    emit('kernel.patch', 'kernel', <String, dynamic>{
      'layer': effectiveLayer,
      'key': key,
    });
    return <String, dynamic>{
      'ok': true,
      'entry': composeConfig()
          .firstWhere(
            (ConfigEntry e) => e.key == key,
            orElse: () => ConfigEntry(key, value, effectiveLayer),
          )
          .toJson(),
    };
  }

  Future<void> dispose() async {
    for (final String id in List<String>.of(_nodes.keys)) {
      await unmount(id, reason: 'dispose');
    }
    emit('kernel.shutdown', 'kernel', <String, dynamic>{'mounted': 0});
    await persistence.flush();
  }
}
