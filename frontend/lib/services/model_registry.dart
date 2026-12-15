
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../harness/gguf_probe.dart';
import '../harness/store.dart';

enum ModelKind { local, cloud }

class ModelEntry {
  const ModelEntry({
    required this.id,
    required this.name,
    required this.kind,
    this.apiBase,
    this.apiKey,
    this.modelId,
    this.path,
    this.size,
    this.builtin = false,
    this.free = false,
    this.legacyId,
    this.fileRole = GgufFileRole.primary,
  });

  final String id;
  final String name;

  final ModelKind kind;

  final String? apiBase;
  final String? apiKey;
  final String? modelId;

  final String? path;
  final int? size;

  final String? legacyId;

  final GgufFileRole fileRole;

  bool get canRunAlone => fileRole.canRunAlone;

  final bool builtin;

  final bool free;

  String get tag =>
      free ? '云端·免费' : (kind == ModelKind.cloud ? '云端' : '本地');

  String get displayName => '$name（$tag）';

  String get subtitle {
    if (free) {
      return '免费·无需密钥 · Kilo 网关 OpenAI 兼容 · ${modelId ?? ''}';
    }
    if (builtin) return '内置 AgentLoop · 表达式 / 工具 / 记忆 / 自检，离线可用';
    if (kind == ModelKind.cloud) {
      return 'OpenAI 兼容 API · ${apiBase ?? ''} · ${modelId ?? ''}';
    }
    final mb = size != null ? '${(size! / 1048576).toStringAsFixed(1)} MB' : '';
    if (!canRunAlone) return fileRole.roleLabel;
    return '本地权重${mb.isEmpty ? '' : ' · $mb'} · 需端侧推理运行时';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'kind': kind.name,
        if (apiBase != null) 'api_base': apiBase,
        if (apiKey != null) 'api_key': apiKey,
        if (modelId != null) 'model_id': modelId,
        if (path != null) 'path': path,
        if (size != null) 'size': size,
      };

  static ModelEntry fromCloudJson(Map<dynamic, dynamic> m) => ModelEntry(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? '云端模型').toString(),
        kind: ModelKind.cloud,
        apiBase: m['api_base']?.toString(),
        apiKey: m['api_key']?.toString(),
        modelId: m['model_id']?.toString(),
      );
}

final ModelEntry kBuiltinEngine = const ModelEntry(
  id: 'builtin-agent-loop',
  name: 'TGA 内置引擎',
  kind: ModelKind.local,
  builtin: true,
);

// 内置免费模型取自 Kilo 网关 /api/gateway/models 中实际存在的 :free 条目。
// 2026-12-13 实测：以下 ID 均为 HTTP 200 且支持匿名调用（:free 免费路由，
// 每 IP 200 次/小时）；此前列表中的 liquid/lfm-3-1.7b、baidu/ernie-5.5、
// cohere/north-mini-code、particle-ai/particle-1 均已被网关返回 model_not_found。
// 免费模型会随网关动态调整，失效时以 models 端点为准更新此处。
final List<ModelEntry> kBuiltinFreeModels = <ModelEntry>[
  const ModelEntry(
    id: 'kilo-free:kilo-auto/free',
    name: 'Kilo Auto 免费路由',
    kind: ModelKind.cloud,
    apiBase: 'https://api.kilo.ai/api/gateway',
    modelId: 'kilo-auto/free',
    builtin: true,
    free: true,
  ),
  const ModelEntry(
    id: 'kilo-free:meta/muse-ember-1.1:free',
    name: 'Muse Ember 1.1',
    kind: ModelKind.cloud,
    apiBase: 'https://api.kilo.ai/api/gateway',
    modelId: 'meta/muse-ember-1.1:free',
    builtin: true,
    free: true,
  ),
  const ModelEntry(
    id: 'kilo-free:recursive/flint-v1.1:free',
    name: 'Recursive Flint v1.1',
    kind: ModelKind.cloud,
    apiBase: 'https://api.kilo.ai/api/gateway',
    modelId: 'recursive/flint-v1.1:free',
    builtin: true,
    free: true,
  ),
  const ModelEntry(
    id: 'kilo-free:nvidia/nemotron-3.5-lightning:free',
    name: 'NVIDIA Nemotron 3.5 Lightning',
    kind: ModelKind.cloud,
    apiBase: 'https://api.kilo.ai/api/gateway',
    modelId: 'nvidia/nemotron-3.5-lightning:free',
    builtin: true,
    free: true,
  ),
  const ModelEntry(
    id: 'kilo-free:nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free',
    name: 'NVIDIA Nemotron 3 Nano 30B',
    kind: ModelKind.cloud,
    apiBase: 'https://api.kilo.ai/api/gateway',
    modelId: 'nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free',
    builtin: true,
    free: true,
  ),
];

class ModelRegistry extends ChangeNotifier {
  ModelRegistry._(this.store);

  static const String _file = 'model_registry.json';
  final HarnessStore store;

  List<ModelEntry> _cloud = <ModelEntry>[];
  List<ModelEntry> _local = <ModelEntry>[];
  String _selectedId = kBuiltinEngine.id;
  String _selectedPath = '';
  Map<String, dynamic>? _previousLocal;
  bool _previousLocalValid = false;
  bool _loaded = false;

  static Future<ModelRegistry> load() async {
    final s = await HarnessStore.instance();
    final r = ModelRegistry._(s);
    await r.refresh();
    return r;
  }

  static Future<ModelRegistry> forTest(HarnessStore s) async {
    final r = ModelRegistry._(s);
    await r.refresh();
    return r;
  }

  bool get loaded => _loaded;

  List<ModelEntry> get entries =>
      List<ModelEntry>.unmodifiable(<ModelEntry>[
        ..._cloud,
        ..._local.where((ModelEntry e) => e.canRunAlone),
        ...kBuiltinFreeModels,
        kBuiltinEngine,
      ]);

  List<ModelEntry> get freeEntries =>
      List<ModelEntry>.unmodifiable(kBuiltinFreeModels);

  List<ModelEntry> get cloudEntries => List<ModelEntry>.unmodifiable(_cloud);
  List<ModelEntry> get localEntries => List<ModelEntry>.unmodifiable(_local);

  String get selectedId => _selectedId;

  ModelEntry? byId(String id) {

    if (_selectedPath.isNotEmpty) {
      for (final e in _local) {
        if (e.path == _selectedPath &&
            (e.id == id || e.legacyId == id)) {
          return e;
        }
      }
    }
    for (final e in entries) {
      if (e.id == id) return e;
    }

    for (final e in entries) {
      if (e.legacyId == id &&
          _local.where((m) => m.legacyId == id).length == 1) {
        return e;
      }
    }
    return null;
  }

  ModelEntry get selected => byId(_selectedId) ?? kBuiltinEngine;

  ModelEntry? _previousEntry() {
    final Object? rawPath = _previousLocal?['path'];
    if (rawPath is! String || rawPath.isEmpty) return null;
    for (final ModelEntry entry in _local) {
      if (entry.path == rawPath && entry.canRunAlone) return entry;
    }
    return null;
  }

  /// 最近一次本地切换前的模型；文件已消失、损坏或不是主模型时不提供回滚。
  ModelEntry? get rollbackModel =>
      _previousLocalValid ? _previousEntry() : null;

  Future<void> refresh() async {
    final cfg = await store.readJson(_file);
    final rawCloud = cfg['cloud'];
    final cloud = <ModelEntry>[];
    if (rawCloud is List) {
      for (final dynamic m in rawCloud) {
        if (m is Map && (m['id'] ?? '').toString().isNotEmpty) {
          cloud.add(ModelEntry.fromCloudJson(m));
        }
      }
    }
    final sel = (cfg['selected_id'] ?? kBuiltinEngine.id).toString();
    _selectedPath = (cfg['selected_path'] ?? '').toString();
    final Object? rawPrevious = cfg['previous_local'];
    _previousLocal = rawPrevious is Map
        ? rawPrevious.map((dynamic k, dynamic v) => MapEntry(k.toString(), v))
        : null;

    final local = <ModelEntry>[];
    final seenPaths = <String>{};
    final usedNames = <String>{};
    final downloadNames = store
        .scanFiles('downloads', extensions: <String>{'.gguf', '.bin'})
        .map((f) => (f['name'] ?? '').toString())
        .where((name) => name.isNotEmpty)
        .toSet();
    for (final dir in <String>['downloads', 'models']) {
      for (final f in store.scanFiles(dir,
          extensions: <String>{'.gguf', '.bin'})) {
        final path = (f['path'] ?? '').toString();
        if (path.isEmpty || seenPaths.contains(path)) continue;
        seenPaths.add(path);
        final fileName = (f['name'] ?? '').toString();
        final friendly = fileName.replaceAll(RegExp(r'\.(gguf|bin)$',
            caseSensitive: false), '');
        final bool duplicateName = !usedNames.add(fileName) ||
            (dir == 'models' && downloadNames.contains(fileName));
        local.add(ModelEntry(
          id: duplicateName ? 'local:models/$fileName' : 'local:$fileName',
          legacyId: 'local:$fileName',
          name: friendly.isEmpty ? fileName : friendly,
          kind: ModelKind.local,
          path: path,
          size: f['size'] is int ? f['size'] as int : null,
          fileRole: classifyGgufPath(path).role,
        ));
      }
    }
    local.sort((a, b) => a.name.compareTo(b.name));

    _cloud = cloud;
    _local = local;

    final candidate = byId(sel);

    _selectedId = candidate != null &&
            (candidate.kind != ModelKind.local || candidate.canRunAlone) &&
            !(candidate.kind == ModelKind.cloud &&
                !candidate.free &&
                (candidate.apiKey ?? '').trim().isEmpty)
        ? candidate.id
        : kBuiltinEngine.id;
    _selectedPath = _selectedId == candidate?.id ? candidate?.path ?? '' : '';
    _previousLocalValid = false;
    final ModelEntry? previous = _previousEntry();
    if (previous != null && (previous.size ?? 0) >= 32 * 1024) {
      _previousLocalValid =
          await checkGgufMagicFile(File(previous.path!)) == null;
    }
    _loaded = true;

    notifyListeners();
  }

  Future<void> _rememberPreviousLocal() async {
    final ModelEntry current = selected;
    final String path = current.path ?? '';
    if (_selectedPath.isEmpty ||
        path != _selectedPath ||
        current.kind != ModelKind.local ||
        !current.canRunAlone) {
      return;
    }
    _previousLocal = <String, dynamic>{
      'id': current.id,
      'path': path,
      'name': current.name,
      'switched_at': DateTime.now().toUtc().toIso8601String(),
    };
    _previousLocalValid = (current.size ?? 0) >= 32 * 1024 &&
        await checkGgufMagicFile(File(path)) == null;
  }

  Future<void> _persist() async {
    final ModelEntry? entry = byId(_selectedId);
    final String localPath = entry != null &&
            entry.kind == ModelKind.local &&
            !entry.builtin
        ? (entry.path ?? '')
        : '';
    final String now = DateTime.now().toIso8601String();
    await store.writeJson(_file, <String, dynamic>{
      'cloud': _cloud.map((ModelEntry e) => e.toJson()).toList(),
      'selected_id': _selectedId,
      if (_selectedPath.isNotEmpty) 'selected_path': _selectedPath,
      if (_previousLocal != null) 'previous_local': _previousLocal,
      'updated_at': now,
    });
    await store.writeJson('active.json', <String, dynamic>{
      'active': <String, dynamic>{'base': localPath, 'chat': localPath},
      if (localPath.isNotEmpty) 'active_tag': entry!.name,
      'active_path': localPath,
      'selected_id': _selectedId,
      'updated_at': now,
    });
  }

  Future<String?> addCloud({
    required String name,
    required String apiBase,
    required String apiKey,
    required String modelId,
  }) async {
    final n = name.trim();
    final b = apiBase.trim().replaceAll(RegExp(r'/+$'), '');
    final k = apiKey.trim();
    final m = modelId.trim();
    if (b.isEmpty) return '请填写 API Base URL';
    if (k.isEmpty) return '请填写 API Key';
    if (m.isEmpty) return '请填写模型名称（如 deepseek-chat）';
    final display = n.isEmpty ? m : n;
    final id = 'cloud:${Uri.encodeComponent(b)}:${Uri.encodeComponent(m)}';
    final entry = ModelEntry(
      id: id,
      name: display,
      kind: ModelKind.cloud,
      apiBase: b,
      apiKey: k,
      modelId: m,
    );

    await _rememberPreviousLocal();
    _cloud.removeWhere((ModelEntry e) => e.id == id);
    _cloud.insert(0, entry);

    _selectedId = id;
    _selectedPath = '';
    await _persist();
    await refresh();
    return null;
  }

  Future<void> removeCloud(String id) async {
    _cloud.removeWhere((ModelEntry e) => e.id == id);
    if (_selectedId == id) {
      _selectedId = kBuiltinEngine.id;
      _selectedPath = '';
    }
    await _persist();
    await refresh();
  }

  Future<void> setSelected(String id) async {
    final ModelEntry? requested = byId(id);
    final ModelEntry? entry =
        requested != null &&
            (requested.kind != ModelKind.local || requested.canRunAlone)
        ? requested
        : null;
    final String nextId = entry?.id ?? kBuiltinEngine.id;
    final String nextPath = entry?.path ?? '';
    final bool sameSelection =
        nextId == _selectedId && nextPath == _selectedPath;
    if (!sameSelection) await _rememberPreviousLocal();
    _selectedId = nextId;
    _selectedPath = nextPath;
    await _persist();
    notifyListeners();
  }

  Map<String, dynamic> chatParams() => paramsOf(selected);

  Map<String, dynamic> paramsOf(ModelEntry e) {
    if (e.free) {
      return <String, dynamic>{
        'api_base': e.apiBase ?? '',
        'api_key': '',
        'model': e.modelId ?? '',
        'model_kind': 'cloud',
        'free': true,
      };
    }
    if (e.kind == ModelKind.cloud) {
      return <String, dynamic>{
        'api_base': e.apiBase ?? '',
        'api_key': e.apiKey ?? '',
        'model': e.modelId ?? '',
        'model_kind': 'cloud',
      };
    }
    if (!e.builtin && e.path != null) {
      return <String, dynamic>{
        'model': e.id,
        'model_kind': 'local',
        'local_model_path': e.path,
      };
    }
    return <String, dynamic>{
      'model': kBuiltinEngine.id,
      'model_kind': 'builtin',
    };
  }
}
