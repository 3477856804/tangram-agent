import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';

import '../../bridge/backend_client.dart';
import '../../bridge/bridge_protocol.dart';
import '../../design/tga_design.dart';
import '../../services/model_registry.dart';
import '../../services/persona_store.dart';
import 'tga_models_page.dart';
import 'tga_traces_page.dart';
import '../../design/tga_glass_controls.dart';
import '../../design/tga_training_feedback.dart';

class TgaTrainingPage extends StatefulWidget {
  const TgaTrainingPage({super.key});

  @override
  State<TgaTrainingPage> createState() => _TgaTrainingPageState();
}

class _VendorPreset {
  const _VendorPreset({
    required this.name,
    required this.baseUrl,
    required this.model,
  });
  final String name;
  final String baseUrl;
  final String model;
}

const List<_VendorPreset> _kVendors = <_VendorPreset>[
  _VendorPreset(
    name: 'DeepSeek 深度求索',
    baseUrl: 'https://api.deepseek.com/v1',
    model: 'deepseek-chat',
  ),
  _VendorPreset(
    name: 'Qwen 通义千问',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    model: 'qwen-plus',
  ),
  _VendorPreset(
    name: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    model: 'gpt-4o-mini',
  ),
  _VendorPreset(
    name: 'ZhipuAI 智谱',
    baseUrl: 'https://open.bigmodel.cn/api/paas/v4',
    model: 'glm-4-flash',
  ),
  _VendorPreset(
    name: 'Moonshot Kimi',
    baseUrl: 'https://api.moonshot.cn/v1',
    model: 'moonshot-v1-8k',
  ),
  _VendorPreset(
    name: 'MiniMax',
    baseUrl: 'https://api.minimax.chat/v1',
    model: 'abab6.5s-chat',
  ),
  _VendorPreset(
    name: '豆包（火山方舟）',
    baseUrl: 'https://ark.cn-beijing.volces.com/api/v3',
    model: 'doubao-pro-32k',
  ),
  _VendorPreset(
    name: 'SiliconFlow 硅基流动',
    baseUrl: 'https://api.siliconflow.cn/v1',
    model: 'deepseek-ai/DeepSeek-V3',
  ),
  _VendorPreset(
    name: 'Groq',
    baseUrl: 'https://api.groq.com/openai/v1',
    model: 'llama-3.3-70b-versatile',
  ),
  _VendorPreset(
    name: 'Mistral',
    baseUrl: 'https://api.mistral.ai/v1',
    model: 'mistral-large-latest',
  ),
  _VendorPreset(name: '自定义（OpenAI 兼容）', baseUrl: '', model: ''),
];

List<String> get _kEnvironments => Platform.isAndroid
    ? const <String>['内置沙箱']
    : const <String>['内置沙箱', '远端沙箱(SSH)', '工作区沙箱'];

_VendorPreset? _vendorByName(String name) {
  for (final _VendorPreset p in _kVendors) {
    if (p.name == name) return p;
  }
  return null;
}

String? _vendorByBaseUrl(String base) {
  final String norm = base.replaceAll(RegExp(r'/+$'), '');
  for (final _VendorPreset p in _kVendors) {
    if (p.baseUrl.isNotEmpty &&
        p.baseUrl.replaceAll(RegExp(r'/+$'), '') == norm) {
      return p.name;
    }
  }
  return null;
}

class _TgaTrainingPageState extends State<TgaTrainingPage> {
  String _teacherTab = '调用 API';
  String _vendor = _kVendors.first.name;
  bool _apiKeyVisible = false;
  final TextEditingController _baseUrl = TextEditingController(
    text: _kVendors.first.baseUrl,
  );
  final TextEditingController _apiKey = TextEditingController();
  final TextEditingController _teacher = TextEditingController(
    text: _kVendors.first.model,
  );

  String _environment = '内置沙箱';
  final TextEditingController _cpu = TextEditingController(text: '50');
  final TextEditingController _mem = TextEditingController(text: '128');
  final TextEditingController _timeout = TextEditingController(text: '5');
  String _policy = 'refuse';
  bool _savingPolicy = false;
  String _policySource = '默认值';

  int _traceCount = 0;
  bool _testing = false;

  int _dialogTurns = 0;
  int _distillPairs = 0;
  int _distillMinPairs = 3;
  bool _distillRunning = false;
  Map<String, dynamic>? _distillResult;
  String? _distillError;

  bool _sftRunning = false;
  bool _sftActivate = true;
  Map<String, dynamic>? _sftResult;
  Map<String, dynamic>? _trainerStatus;
  String? _sftError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadPolicy();
      _loadTraces();
      _loadCorpus();
    });
  }

  @override
  void dispose() {
    _baseUrl.dispose();
    _apiKey.dispose();
    _teacher.dispose();
    _cpu.dispose();
    _mem.dispose();
    _timeout.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      TgaGlassSnackBar(
        content: Text(msg),
        backgroundColor: error ? Tga.red : null,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _loadPolicy() async {
    try {
      final BackendClient backend = context.read<BackendClient>();
      final BridgeEnvelope env = await backend.sendControl(
        'rpc',
        <String, dynamic>{'action': 'sandbox_policy'},
      );
      final dynamic payload = env.payload;
      if (payload is Map && payload['ok'] == true) {
        final String environment = (payload['environment'] ?? '内置沙箱')
            .toString();
        final dynamic gates = payload['gates'];
        final dynamic quota = gates is Map ? gates['quota'] : null;
        setState(() {
          _environment = environment;
          if (quota is Map) {
            _cpu.text = '${quota['cpu_percent'] ?? 50}';
            _mem.text = '${quota['memory_mb'] ?? 128}';
            _timeout.text = '${quota['timeout_seconds'] ?? 5}';

            final String exceed = (quota['action_on_exceed'] ?? 'refuse')
                .toString();
            _policy = exceed == 'kill' ? 'kill' : 'refuse';
          }
          _policySource = '真实策略';
        });
      } else {
        setState(() => _policySource = '默认值（后端未就绪）');
      }
    } on Object {
      if (mounted) setState(() => _policySource = '默认值（后端未就绪）');
    }
  }

  Future<void> _loadTraces() async {
    try {
      final BackendClient backend = context.read<BackendClient>();
      final BridgeEnvelope env = await backend.sendControl(
        'distill',
        <String, dynamic>{'action': 'traces'},
      );
      final dynamic payload = env.payload;
      final dynamic data = payload is Map ? payload['data'] : null;
      if (mounted) {
        setState(() => _traceCount = data is List ? data.length : 0);
      }
    } on Object {
      if (mounted) setState(() => _traceCount = 0);
    }
  }

  Future<void> _loadCorpus() async {
    try {
      final BackendClient backend = context.read<BackendClient>();
      final BridgeEnvelope env = await backend.sendControl(
        'distill',
        <String, dynamic>{'action': 'describe'},
      );
      final dynamic payload = env.payload;
      final dynamic data = payload is Map ? payload['data'] : null;
      final dynamic harness = data is Map ? data['harness'] : null;
      final dynamic turns = harness is Map ? harness['dialog_turns'] : null;
      final dynamic pairs = harness is Map ? harness['distill_pairs'] : null;
      final dynamic min = harness is Map ? harness['distill_min_pairs'] : null;
      final dynamic trainer = harness is Map ? harness['trainer'] : null;
      if (mounted) {
        setState(() {
          _dialogTurns = turns is num ? turns.toInt() : 0;
          _distillPairs = pairs is num ? pairs.toInt() : 0;
          _distillMinPairs = min is num ? min.toInt() : 3;
          _trainerStatus = trainer is Map
              ? trainer.map((dynamic k, dynamic v) => MapEntry(k.toString(), v))
              : null;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _dialogTurns = 0;
          _distillPairs = 0;
        });
      }
    }
  }

  Future<void> _runDistill() async {
    setState(() {
      _distillRunning = true;
      _distillError = null;
    });
    try {
      final BackendClient backend = context.read<BackendClient>();
      final BridgeEnvelope env = await backend.sendControl(
        'distill',
        <String, dynamic>{'action': 'run'},
      );
      final dynamic payload = env.payload;
      if (!mounted) return;
      if (payload is Map && payload['ok'] == true && payload['data'] is Map) {
        final Map<dynamic, dynamic> d = payload['data'] as Map;
        setState(() {
          _distillResult = d.map(
            (dynamic k, dynamic v) => MapEntry(k.toString(), v),
          );
          _distillError = null;
          _distillRunning = false;
        });
      } else {
        setState(() {
          _distillResult = null;
          _distillError = payload is Map
              ? (payload['error'] ?? '后端返回了非预期结构').toString()
              : '后端返回了非预期结构';
          _distillRunning = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _distillResult = null;
          _distillError = '蒸馏失败：$e';
          _distillRunning = false;
        });
      }
    }
  }

  Future<void> _runSft(ModelEntry? selectedLocal) async {
    if (selectedLocal == null) {
      _toast('请先在模型选择器中选择本地 GGUF 基底', error: true);
      return;
    }
    if (_distillPairs < _distillMinPairs) {
      _toast('至少需要 $_distillMinPairs 对真实问答，当前 $_distillPairs 对', error: true);
      return;
    }
    setState(() {
      _sftRunning = true;
      _sftError = null;
      _sftResult = null;
    });
    try {
      final BackendClient backend = context.read<BackendClient>();
      final BridgeEnvelope env = await backend
          .sendControl('distill', <String, dynamic>{
            'action': 'train_sft',
            'model_path': selectedLocal.path,
            'epochs': 1,
            'context_size': 128,
            'batch_size': 16,
            'timeout_seconds': 900,
            'activate': _sftActivate,
          });
      if (!mounted) return;
      final dynamic payload = env.payload;
      final Map<String, dynamic>? result = payload is Map
          ? payload.map((dynamic k, dynamic v) => MapEntry(k.toString(), v))
          : null;
      if (result != null && result['ok'] == true) {
        setState(() {
          _sftResult = result;
          _sftRunning = false;
        });
        if (_sftActivate) {
          await context.read<ModelRegistry>().refresh();
          if (mounted) _toast('训练完成，已切换到新 GGUF');
        }
      } else {
        setState(() {
          _sftError = (result?['error'] ?? '训练未完成').toString();
          _sftRunning = false;
        });
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _sftError = '训练失败：$e';
          _sftRunning = false;
        });
      }
    }
  }

  void _openModelsPage() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext _) => const TgaModelsPage(),
      ),
    );
  }

  Future<void> _applyEnvironment(String picked) async {
    if (picked == _environment) return;
    try {
      final BackendClient backend = context.read<BackendClient>();
      final BridgeEnvelope env = await backend.sendControl(
        'rpc',
        <String, dynamic>{
          'action': 'sandbox_policy_set',
          'environment': picked,
        },
      );
      final dynamic payload = env.payload;
      if (!mounted) return;
      if (payload is Map && payload['ok'] == true) {
        final String saved = (payload['environment'] ?? picked).toString();
        setState(() => _environment = saved);
        context.read<PersonaStore>().setSandboxEnvironment(saved);
        _toast('环境已切换为「$saved」');
      } else {
        _toast(
          '切换环境失败：${payload is Map ? payload['error'] : '后端返回异常'}',
          error: true,
        );
      }
    } on Object catch (e) {
      _toast('切换环境失败：$e', error: true);
    }
  }

  Future<void> _savePolicy() async {
    final int cpu = int.tryParse(_cpu.text.trim()) ?? -1;
    final int mem = int.tryParse(_mem.text.trim()) ?? -1;
    final int timeout = int.tryParse(_timeout.text.trim()) ?? -1;
    if (cpu < 0 || mem < 0 || timeout < 0) {
      _toast('CPU / 内存 / 超时必须是整数', error: true);
      return;
    }
    setState(() => _savingPolicy = true);
    try {
      final BackendClient backend = context.read<BackendClient>();
      final BridgeEnvelope env = await backend
          .sendControl('rpc', <String, dynamic>{
            'action': 'sandbox_policy_set',
            'cpu_percent': cpu,
            'memory_mb': mem,
            'timeout_seconds': timeout,
            'action_on_exceed': _policy,
            'environment': _environment,
          });
      final dynamic payload = env.payload;
      if (!mounted) return;
      if (payload is Map && payload['ok'] == true) {
        final dynamic q = payload['quota'];
        final String summary = q is Map
            ? 'CPU ≤${q['cpu_percent']}% · 内存 ≤${q['memory_mb']}MB · '
                  '超时 ${q['timeout_seconds']}s · 超限 ${q['action_on_exceed']}'
            : '';
        _toast(summary.isEmpty ? '策略已保存' : '策略已保存：$summary');
        setState(() => _policySource = '真实策略');
      } else {
        _toast(
          '保存失败：${payload is Map ? payload['error'] : '后端返回异常'}',
          error: true,
        );
      }
    } on Object catch (e) {
      if (mounted) _toast('保存失败：$e', error: true);
    }
    if (mounted) setState(() => _savingPolicy = false);
  }

  Future<void> _testApi() async {
    final String base = _baseUrl.text.trim().replaceAll(RegExp(r'/+$'), '');
    final String key = _apiKey.text.trim();
    final String model = _teacher.text.trim();
    if (base.isEmpty) {
      _toast('请先填写 API Base URL', error: true);
      return;
    }
    if (!base.startsWith('http://') && !base.startsWith('https://')) {
      _toast('Base URL 需以 http(s):// 开头', error: true);
      return;
    }
    setState(() => _testing = true);
    final Stopwatch watch = Stopwatch()..start();
    try {
      final http.Response resp = await http
          .post(
            Uri.parse('$base/chat/completions'),
            headers: <String, String>{
              'Content-Type': 'application/json',
              if (key.isNotEmpty) 'Authorization': 'Bearer $key',
            },
            body: jsonEncode(<String, dynamic>{
              'model': model.isEmpty ? 'gpt-3.5-turbo' : model,
              'messages': <Map<String, String>>[
                <String, String>{'role': 'user', 'content': 'ping'},
              ],
              'max_tokens': 1,
            }),
          )
          .timeout(const Duration(seconds: 15));
      watch.stop();
      if (!mounted) return;
      if (resp.statusCode == 200) {
        _toast('连通成功 · ${watch.elapsedMilliseconds} ms');
      } else {
        _toast(
          '连通失败：HTTP ${resp.statusCode} · ${_brief(resp.body)}'
          ' · ${watch.elapsedMilliseconds} ms',
          error: true,
        );
      }
    } on TimeoutException {
      watch.stop();
      if (mounted) _toast('连通失败：请求超时（15s）', error: true);
    } on Object catch (e) {
      watch.stop();
      if (mounted) _toast('连通失败：$e', error: true);
    }
    if (mounted) setState(() => _testing = false);
  }

  static String _brief(String body) {
    final String one = body.replaceAll('\n', ' ').trim();
    return one.length <= 120 ? one : '${one.substring(0, 120)}…';
  }

  Future<void> _saveCloud() async {
    final ModelRegistry registry = context.read<ModelRegistry>();
    final String? err = await registry.addCloud(
      name: _teacher.text.trim(),
      apiBase: _baseUrl.text.trim(),
      apiKey: _apiKey.text.trim(),
      modelId: _teacher.text.trim(),
    );
    if (!mounted) return;
    if (err != null) {
      _toast(err, error: true);
      return;
    }

    _toast('已保存为云端模型（同 base+模型 重复保存即更新）');
  }

  void _editCloud(ModelEntry e) {
    setState(() {
      _teacherTab = '调用 API';
      _baseUrl.text = e.apiBase ?? '';
      _apiKey.text = e.apiKey ?? '';
      _teacher.text = e.modelId ?? '';
      _vendor = _vendorByBaseUrl(e.apiBase ?? '') ?? _kVendors.last.name;
    });
  }

  Future<void> _deleteCloud(ModelEntry e) async {
    final bool? yes = await showTgaGlassDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => TgaGlassAlertDialog(
        title: const Text('删除云端模型'),
        content: Text('确认删除「${e.name}」？删除后右下角选择器不再出现。'),
        actions: <Widget>[
          TgaGlassButton(
            kind: TgaGlassButtonKind.text,
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TgaGlassButton(
            kind: TgaGlassButtonKind.text,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('删除', style: TextStyle(color: Tga.red)),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await context.read<ModelRegistry>().removeCloud(e.id);
    if (mounted) _toast('已删除云端模型「${e.name}」');
  }

  Future<void> _deleteLocalWeight(ModelEntry e) async {
    final bool? yes = await showTgaGlassDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => TgaGlassAlertDialog(
        title: const Text('删除本地权重'),
        content: Text(
          '确认删除「${e.name}」的权重文件？'
          '文件将从磁盘真实移除，需重新下载才能恢复。',
        ),
        actions: <Widget>[
          TgaGlassButton(
            kind: TgaGlassButtonKind.text,
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TgaGlassButton(
            kind: TgaGlassButtonKind.text,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('删除', style: TextStyle(color: Tga.red)),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final String path = e.path ?? '';
    final String fileName = path.split('/').last;
    bool deleted = false;
    String? failReason;
    try {
      if (fileName.isNotEmpty && path.contains('/models/')) {
        final BridgeEnvelope env = await context
            .read<BackendClient>()
            .sendControl('distill', <String, dynamic>{
              'action': 'delete_model',
              'name': fileName,
            });
        final dynamic payload = env.payload;
        deleted = payload is Map && payload['ok'] == true;
        if (!deleted) {
          failReason = payload is Map
              ? (payload['error'] ?? '').toString()
              : null;
        }
      } else if (path.isNotEmpty) {
        final File f = File(path);
        if (await f.exists()) {
          await f.delete();
          deleted = true;
        }
      }
    } on Object catch (e) {
      failReason = '$e';
    }
    if (!mounted) return;
    final ModelRegistry registry = context.read<ModelRegistry>();
    await registry.refresh();
    if (!mounted) return;
    if (deleted) {
      _toast('已删除权重「${e.name}」');
    } else {
      _toast(
        '删除失败：${(failReason?.isNotEmpty ?? false) ? failReason : '权重文件不存在'}',
        error: true,
      );
    }
  }

  Future<void> _selectLocal(ModelEntry e) async {
    await context.read<ModelRegistry>().setSelected(e.id);
    if (mounted) _toast('已选为当前模型：${e.name}');
  }

  Future<void> _openTraces() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (BuildContext _) => const TgaTracesPage(),
      ),
    );

    _loadTraces();
  }

  @override
  Widget build(BuildContext context) {
    final ModelRegistry registry = context.watch<ModelRegistry>();
    final bool backendReady = context.read<BackendClient>().ready;
    final List<ModelEntry> cloud = registry.cloudEntries;
    final List<ModelEntry> local = registry.localEntries;
    ModelEntry? selectedLocal;
    for (final ModelEntry entry in local) {
      if (entry.id == registry.selectedId) {
        selectedLocal = entry;
        break;
      }
    }
    final bool apiTab = _teacherTab == '调用 API';

    return TgaPage(
      title: '训练设置',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(Tga.pagePad, 6, Tga.pagePad, 40),
        children: <Widget>[
          TgaCard(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: <Widget>[
                TgaTag(
                  backendReady ? '沙箱已连接' : '后端未就绪',
                  color: backendReady ? Tga.green : Tga.orange,
                ),
                const Spacer(),
                TgaPopupMenuButton<String>(
                  tooltip: '切换沙箱环境',
                  initialValue: _environment,
                  position: PopupMenuPosition.under,
                  itemBuilder: (BuildContext ctx) => _kEnvironments
                      .map(
                        (String e) => PopupMenuItem<String>(
                          value: e,
                          child: Text(
                            e,
                            style: TextStyle(
                              fontWeight: e == _environment
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                              color: e == _environment ? Tga.primary : Tga.text,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                  onSelected: _applyEnvironment,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: Tga.cardAlt,
                      borderRadius: BorderRadius.circular(Tga.rChip),
                      border: Border.all(color: Tga.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          _environment,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: Tga.text,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: Tga.textDim,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          TgaCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text('隔离策略', style: Tga.h2),
                    const Spacer(),
                    Text(_policySource, style: Tga.caption),
                  ],
                ),
                const SizedBox(height: 10),
                _NumRow(label: 'CPU %', controller: _cpu, hint: '1~100'),
                const SizedBox(height: 8),
                _NumRow(label: '内存 MB', controller: _mem, hint: '16~4096'),
                const SizedBox(height: 8),
                _NumRow(label: '超时 s', controller: _timeout, hint: '1~300'),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Text('超限动作', style: Tga.sub),
                    const SizedBox(width: 10),
                    TgaDropdownButton<String>(
                      value: _policy,
                      underline: const SizedBox.shrink(),
                      isDense: true,
                      items: const <DropdownMenuItem<String>>[
                        DropdownMenuItem<String>(
                          value: 'refuse',
                          child: Text('refuse'),
                        ),
                        DropdownMenuItem<String>(
                          value: 'kill',
                          child: Text('kill'),
                        ),
                      ],
                      onChanged: (String? v) =>
                          setState(() => _policy = v ?? 'refuse'),
                    ),
                    const Spacer(),
                    TgaButton(
                      label: _savingPolicy ? '保存中…' : '保存策略',
                      onTap: _savingPolicy ? () {} : _savePolicy,
                      icon: Icons.save_outlined,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          TgaCard(
            padding: EdgeInsets.zero,
            child: InkWell(
              borderRadius: BorderRadius.circular(Tga.rCard),
              onTap: _openTraces,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Tga.iconCyanBg,
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.receipt_long_outlined,
                        size: 20,
                        color: Tga.iconCyan,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text('工作轨迹', style: Tga.h2)),
                    TgaTag('$_traceCount 条', color: Tga.cyan),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 19,
                      color: Tga.textDim,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),

          _distillCard(),
          const SizedBox(height: 10),
          _neuralSftCard(selectedLocal),

          const _GroupTitle('模型配置'),
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text('选一个教师来源', style: Tga.sub),
          ),
          _SegTab(
            items: const <String>['调用 API', '本地基底模型'],
            value: _teacherTab,
            onChanged: (String v) => setState(() => _teacherTab = v),
          ),
          const SizedBox(height: 10),
          if (apiTab) _apiCard() else ..._localForm(local, registry),

          if (apiTab) ...<Widget>[
            _GroupTitle(
              '我添加的云端模型',
              trailing: TgaTag('${cloud.length} 个', color: Tga.textSub),
            ),
            if (cloud.isEmpty)
              const TgaCard(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: TgaEmpty('还没有云端模型', icon: Icons.cloud_off_outlined),
              )
            else
              ...cloud.map(
                (ModelEntry e) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _CloudRow(
                    entry: e,
                    selected: registry.selectedId == e.id,
                    onEdit: () => _editCloud(e),
                    onDelete: () => _deleteCloud(e),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _distillCard() {
    final Map<String, dynamic>? result = _distillResult;
    return TgaCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Tga.iconPurpleBg,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  Icons.psychology_outlined,
                  size: 20,
                  color: Tga.iconPurple,
                ),
              ),
              const SizedBox(width: 12),
              Text('知识蒸馏', style: Tga.h2),
              const Spacer(),
              TgaTag('可蒸馏 $_distillPairs 对', color: Tga.purple),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '对话消息 $_dialogTurns 条 · 可蒸馏问答 $_distillPairs 对 · '
            '工作轨迹 $_traceCount 条，满 $_distillMinPairs 对即可蒸馏。'
            '从你的真实对话里统计蒸馏出知识包：话题簇、高频问答对、偏好摘要。'
            '产物是知识蒸馏包（JSON 知识条目），不是神经网络权重。',
            style: Tga.sub,
          ),
          const SizedBox(height: 12),
          _FormButton(
            label: _distillRunning ? '蒸馏中…' : '开始蒸馏',
            icon: Icons.science_outlined,
            filled: true,
            busy: _distillRunning,
            onTap: _distillRunning ? null : _runDistill,
          ),
          if (result != null) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Tga.iconGreenBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.check_circle_rounded,
                    size: 18,
                    color: Tga.iconGreen,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '${result['name'] ?? '知识蒸馏包'}',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: Tga.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '问答对 ${result['pairs'] ?? 0} 条 · '
                          '话题簇 ${result['topics'] ?? 0} 个 · '
                          '蒸馏语料 ${result['corpus_turns'] ?? 0} 轮',
                          style: Tga.caption,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TgaButton(
                label: '去蒸馏模型管理查看',
                icon: Icons.arrow_forward_rounded,
                filled: false,
                onTap: _openModelsPage,
              ),
            ),
          ],
          if (_distillError != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _distillError!,
              style: TextStyle(fontSize: 12.5, color: Tga.red, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _neuralSftCard(ModelEntry? selectedLocal) {
    final Map<String, dynamic>? result = _sftResult;
    return TgaCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: <Color>[
                      Tga.primary.withValues(alpha: 0.20),
                      Tga.cyan.withValues(alpha: 0.12),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Tga.primary.withValues(alpha: 0.18),
                  ),
                ),
                child: Icon(
                  Icons.model_training_outlined,
                  size: 20,
                  color: Tga.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text('本地模型训练', style: Tga.h2)),
              TgaTag('SFT · GGUF', color: Tga.cyan),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '基底：${selectedLocal?.name ?? '未选择本地 GGUF'}\n'
            '使用 $_distillPairs 对真实问答训练 1 epoch。数据留在本机，'
            '由内置沙箱调用 llama.cpp 更新神经网络权重；'
            '语料至少需 385 tokens，不足会明确提示。'
            '首次使用需编译训练工具；产物是完整 GGUF，不是独立 LoRA adapter。',
            style: Tga.sub.copyWith(height: 1.55),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              SizedBox(
                width: 24,
                height: 24,
                child: Checkbox(
                  value: _sftActivate,
                  onChanged: _sftRunning
                      ? null
                      : (bool? value) =>
                            setState(() => _sftActivate = value ?? true),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(child: Text('校验通过后立即切换到新模型', style: Tga.sub)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _trainerStatus?['installed'] == true
                ? '训练器已就绪${_trainerStatus?['commit'] != null && _trainerStatus!['commit'].toString().isNotEmpty ? ' · ${_trainerStatus!['commit'].toString().substring(0, 8)}' : ''}'
                : (_trainerStatus?['installing'] == true
                      ? '训练工具正在编译安装…'
                      : '训练器未安装；首次开始训练会自动下载并编译（可能需要数分钟）'),
            style: Tga.caption,
          ),
          const SizedBox(height: 8),
          _FormButton(
            label: _sftRunning
                ? (_trainerStatus?['installed'] == true
                      ? '训练中，请保持应用在前台…'
                      : '正在准备训练工具，请保持应用在前台…')
                : '开始训练',
            icon: Icons.fitness_center_outlined,
            filled: true,
            busy: _sftRunning,
            onTap: _sftRunning ? null : () => _runSft(selectedLocal),
          ),
          if (result != null) ...<Widget>[
            const SizedBox(height: 12),
            TgaTrainingFeedback.success(result: result),
          ],
          if (_sftError != null) ...<Widget>[
            const SizedBox(height: 10),
            TgaTrainingFeedback.failure(error: _sftError!),
          ],
        ],
      ),
    );
  }

  Widget _apiCard() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TgaCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _LabeledRow(
                label: '模型厂商',
                child: TgaDropdownButton<String>(
                  value: _vendor,
                  isExpanded: true,
                  isDense: true,
                  underline: const SizedBox.shrink(),
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: Tga.text,
                  ),
                  items: _kVendors
                      .map(
                        (_VendorPreset v) => DropdownMenuItem<String>(
                          value: v.name,
                          child: Text(v.name, overflow: TextOverflow.ellipsis),
                        ),
                      )
                      .toList(),
                  onChanged: (String? v) {
                    if (v == null) return;
                    final _VendorPreset? preset = _vendorByName(v);
                    setState(() {
                      _vendor = v;

                      if (preset != null && preset.baseUrl.isNotEmpty) {
                        _baseUrl.text = preset.baseUrl;
                        _teacher.text = preset.model;
                      }
                    });
                  },
                ),
              ),
              const SizedBox(height: 10),
              _LabeledRow(
                label: 'API Base URL',
                child: _InputBox(
                  child: TgaTextField(
                    controller: _baseUrl,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Tga.text,
                    ),
                    decoration: const InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _LabeledRow(
                label: 'API Key',
                child: _InputBox(
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: TgaTextField(
                          controller: _apiKey,
                          obscureText: !_apiKeyVisible,
                          style: TextStyle(fontSize: 14, color: Tga.text),
                          decoration: InputDecoration(
                            isCollapsed: true,
                            border: InputBorder.none,
                            hintText: '请输入 API Key',
                            hintStyle: TextStyle(
                              fontSize: 13,
                              color: Tga.textDim,
                            ),
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: () =>
                            setState(() => _apiKeyVisible = !_apiKeyVisible),
                        child: Icon(
                          _apiKeyVisible
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 17,
                          color: Tga.textDim,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              _LabeledRow(
                label: '教师模型',
                child: _InputBox(
                  child: TgaTextField(
                    controller: _teacher,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Tga.text,
                    ),
                    decoration: const InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),

              Row(
                children: <Widget>[
                  Expanded(
                    child: _FormButton(
                      label: _testing ? '测试中…' : '测试 API 连通',
                      icon: Icons.wifi_rounded,
                      filled: false,
                      busy: _testing,
                      onTap: _testing ? null : _testApi,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _FormButton(
                      label: '保存为云端模型',
                      icon: Icons.link_rounded,
                      filled: true,
                      onTap: _testing ? null : _saveCloud,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8, left: 4, right: 4),
          child: Text(
            '保存后出现在右下角选择器里（带「云端」标记），选中即可用。可添加多个。'
            'API Key 仅本机存储，不写进日志。',
            style: Tga.sub,
          ),
        ),
      ],
    );
  }

  List<Widget> _localForm(List<ModelEntry> local, ModelRegistry registry) =>
      <Widget>[
        TgaCard(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('本地基底模型', style: Tga.h2),
              const SizedBox(height: 8),
              Text(
                '选择一个已下载的本地 GGUF 权重作为基底，'
                '通过 harness 跑「模型 → 工具 → 沙箱 → 回写」循环蒸馏。',
                style: Tga.sub,
              ),
              const SizedBox(height: 12),
              if (local.isEmpty)
                TgaTag('暂无本地权重', color: Tga.textSub)
              else
                ...local.map(
                  (ModelEntry e) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _LocalRow(
                      entry: e,
                      selected: registry.selectedId == e.id,
                      onSelect: () => _selectLocal(e),
                      onDelete: () => _deleteLocalWeight(e),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ];
}

class _NumRow extends StatelessWidget {
  const _NumRow({
    required this.label,
    required this.controller,
    required this.hint,
  });
  final String label;
  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(width: 64, child: Text(label, style: Tga.sub)),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Tga.cardAlt,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: Tga.border),
            ),
            child: TgaTextField(
              controller: controller,
              keyboardType: TextInputType.number,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Tga.text,
              ),
              decoration: InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText: hint,
                hintStyle: TextStyle(fontSize: 11, color: Tga.textDim),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FormButton extends StatelessWidget {
  const _FormButton({
    required this.label,
    required this.icon,
    required this.filled,
    this.busy = false,
    this.onTap,
  });
  final String label;
  final IconData icon;
  final bool filled;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          color: filled ? Tga.primary : Tga.card,
          borderRadius: BorderRadius.circular(12),
          border: filled ? null : Border.all(color: Tga.border),
        ),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (busy)
              SizedBox(
                width: 15,
                height: 15,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Tga.textSub,
                ),
              )
            else
              Icon(icon, size: 18, color: filled ? Tga.onPrimary : Tga.text),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: filled ? Tga.onPrimary : Tga.text,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CloudRow extends StatelessWidget {
  const _CloudRow({
    required this.entry,
    required this.selected,
    required this.onEdit,
    required this.onDelete,
  });
  final ModelEntry entry;
  final bool selected;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return TgaCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Tga.iconBlueBg,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.cloud_outlined, size: 19, color: Tga.iconBlue),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Flexible(
                      child: Text(
                        entry.name,
                        style: Tga.body,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (selected) ...<Widget>[
                      const SizedBox(width: 8),
                      TgaTag('当前', color: Tga.green),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${entry.apiBase ?? ''} · ${entry.modelId ?? ''}',
                  style: Tga.caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          TgaPopupMenuButton<String>(
            tooltip: '更多操作',
            icon: Icon(Icons.more_vert_rounded, size: 18, color: Tga.textDim),
            itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
              const PopupMenuItem<String>(value: 'edit', child: Text('修改')),
              PopupMenuItem<String>(
                value: 'delete',
                child: Text('删除', style: TextStyle(color: Tga.red)),
              ),
            ],
            onSelected: (String v) => v == 'edit' ? onEdit() : onDelete(),
          ),
        ],
      ),
    );
  }
}

class _LocalRow extends StatelessWidget {
  const _LocalRow({
    required this.entry,
    required this.selected,
    required this.onSelect,
    required this.onDelete,
  });
  final ModelEntry entry;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final String size = entry.size != null
        ? '${(entry.size! / 1048576).toStringAsFixed(1)} MB'
        : '大小未知';
    return Container(
      decoration: BoxDecoration(
        color: selected ? Tga.iconBlueBg : Tga.cardAlt,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(
          color: selected ? Tga.primary : Tga.border,
          width: selected ? 1.4 : 1,
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.memory_rounded,
            size: 18,
            color: selected ? Tga.primary : Tga.textSub,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              entry.name,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                color: selected ? Tga.primaryDeep : Tga.text,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(size, style: Tga.caption),
          if (selected) ...<Widget>[
            const SizedBox(width: 8),
            Icon(Icons.check_circle_rounded, size: 16, color: Tga.primary),
          ],
          TgaPopupMenuButton<String>(
            tooltip: '更多操作',
            icon: Icon(Icons.more_vert_rounded, size: 18, color: Tga.textDim),
            itemBuilder: (BuildContext ctx) => <PopupMenuEntry<String>>[
              if (!selected)
                const PopupMenuItem<String>(
                  value: 'select',
                  child: Text('选为当前'),
                ),
              PopupMenuItem<String>(
                value: 'delete',
                child: Text('删除', style: TextStyle(color: Tga.red)),
              ),
            ],
            onSelected: (String v) => v == 'select' ? onSelect() : onDelete(),
          ),
        ],
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text, {this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
      child: Row(
        children: <Widget>[
          Text(
            text,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: Tga.groupTitle,
            ),
          ),
          const Spacer(),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _LabeledRow extends StatelessWidget {
  const _LabeledRow({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(width: 84, child: Text(label, style: Tga.sub)),
        Expanded(child: child),
      ],
    );
  }
}

class _InputBox extends StatelessWidget {
  const _InputBox({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    decoration: BoxDecoration(
      color: Tga.cardAlt,
      borderRadius: BorderRadius.circular(9),
      border: Border.all(color: Tga.border),
    ),
    child: child,
  );
}

class _SegTab extends StatelessWidget {
  const _SegTab({
    required this.items,
    required this.value,
    required this.onChanged,
  });
  final List<String> items;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Tga.card,
        borderRadius: BorderRadius.circular(12),
      ),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: <Widget>[
          for (final String it in items) ...<Widget>[
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(it),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 110),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: it == value ? Tga.card : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: it == value
                        ? <BoxShadow>[Tga.softShadow]
                        : <BoxShadow>[],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    it,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: it == value ? Tga.primary : Tga.textSub,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
