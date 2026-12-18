import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../bridge/backend_client.dart';
import '../../design/tga_design.dart';
import '../../harness/gguf_probe.dart';
import '../../harness/store.dart';
import '../../services/model_registry.dart';
import 'tga_hf_panel.dart';
import '../../design/tga_glass_controls.dart';

class TgaStorePage extends StatefulWidget {
  const TgaStorePage({super.key});

  @override
  State<TgaStorePage> createState() => _TgaStorePageState();
}

class _TgaStorePageState extends State<TgaStorePage> {
  static const List<String> _cats = <String>[
    '全部',
    '文本生成',
    '文生图',
    '视觉多模态',
    '语音合成',
    '其他',
  ];

  static const String _defaultQuery = 'GGUF';

  static const List<_Tier> _tiers = <_Tier>[
    _Tier('超轻量', '0.5B~1.5B', 'Q4_K_M', 1.5, 'Qwen2.5 1.5B GGUF'),
    _Tier('轻量', '3B~4B', 'Q4_K_M', 3.0, 'Qwen2.5 3B GGUF'),
    _Tier('均衡', '7B~8B', 'Q4_K_M', 5.5, 'Qwen2.5 7B GGUF'),
    _Tier('进阶', '14B', 'Q4_K_M', 10.0, 'Qwen2.5 14B GGUF'),
    _Tier('高配', '32B', 'Q4_K_M', 20.0, 'Qwen2.5 32B GGUF'),
  ];

  static const List<_MemChoice> _memChoices = <_MemChoice>[
    _MemChoice('≤4 GB', 4),
    _MemChoice('8 GB', 8),
    _MemChoice('16 GB', 16),
    _MemChoice('24 GB+', 32),
  ];

  String _cat = '全部';

  String _mode = '推荐';
  bool _loading = false;
  String _note = '';
  String _error = '';
  String _localError = '';
  final TextEditingController _searchCtrl = TextEditingController();
  List<_ModelItem> _online = <_ModelItem>[];
  List<_ModelItem> _local = <_ModelItem>[];
  Timer? _debounce;

  double? _memoryGb;

  double? _manualGb;

  final Map<String, int> _ggufCount = <String, int>{};

  int _searchGen = 0;

  @override
  void initState() {
    super.initState();
    _search();
    _loadHardware();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), () => _search());
  }

  Future<void> _loadHardware() async {
    try {
      final env = await context.read<BackendClient>().sendControl(
        'model_store',
        <String, dynamic>{'action': 'hardware'},
      );
      final dynamic p = env.payload;
      if (!mounted) return;
      final dynamic v = p is Map ? p['memory_gb'] : null;
      setState(() => _memoryGb = v is num ? v.toDouble() : null);
    } on Object {}
  }

  double? get _effectiveGb => _manualGb ?? _memoryGb;

  List<_Tier> get _recommendations {
    final double? gb = _effectiveGb;
    if (gb == null || gb <= 0) return <_Tier>[];
    final double budget = gb * 0.6;
    final List<_Tier> can = _tiers.where((_Tier t) => t.gb <= budget).toList()
      ..sort((_Tier a, _Tier b) => b.gb.compareTo(a.gb));
    return can.take(3).toList();
  }

  void _applyRecommend(_Tier t) {
    _searchCtrl.text = t.query;
    setState(() => _cat = '全部');
    _debounce?.cancel();
    _search();
  }

  Future<void> _search({bool quiet = false}) async {
    final String q = _searchCtrl.text.trim();
    final String query = q.isEmpty ? _defaultQuery : q;
    final BackendClient backend = context.read<BackendClient>();
    final int gen = ++_searchGen;
    if (!quiet) setState(() => _loading = true);

    final List<_ModelItem> online = <_ModelItem>[];
    final List<_ModelItem> local = <_ModelItem>[];
    String error = '';
    String note = '';
    String localError = '';

    try {
      final env = await backend.sendControl('model_store', <String, dynamic>{
        'action': 'ms_search',
        'query': query,
      });
      final dynamic p = env.payload;
      if (p is Map && p['ok'] == true) {
        if (p['models'] is List) {
          for (final dynamic m in p['models'] as List) {
            if (m is! Map) continue;
            final Map<String, dynamic> md = _asMap(m);
            final String path = (md['path'] ?? '').toString();
            if (path.isEmpty) continue;
            final String name = (md['name'] ?? path).toString();
            final String cn = (md['chinese_name'] ?? '').toString();
            final String owner = (md['owner'] ?? '').toString();
            final List<String> tasks = md['tasks'] is List
                ? (md['tasks'] as List)
                      .map((dynamic t) => t.toString())
                      .where((String s) => s.isNotEmpty)
                      .toList()
                : <String>[];
            final List<String> tags = md['tags'] is List
                ? (md['tags'] as List).map((dynamic t) => t.toString()).toList()
                : <String>[];
            final int? downloads = md['downloads'] is num
                ? (md['downloads'] as num).toInt()
                : null;
            online.add(
              _ModelItem(
                id: path,
                name: cn.isNotEmpty ? cn : name,
                desc: path,
                type: _classify(
                  <String>[...tasks, ...tags, name, path].join(' '),
                ),
                owner: owner.isEmpty ? '魔搭社区' : owner,
                downloadsText: downloads != null
                    ? _fmtThousands(downloads)
                    : '—',
                tasks: tasks,
                online: true,
              ),
            );
          }
        }
        note =
            '在线结果来自 ${(p['source'] ?? 'modelscope.cn')} · '
            '本页 ${online.length} 个真实模型仓库';
      } else {
        error =
            '在线搜索失败：'
            '${p is Map ? p['error'] ?? '后端返回非预期结构' : '后端返回非预期结构'}';
      }
    } on Object catch (e) {
      error = '在线搜索失败：$e';
    }

    _ggufCount.clear();
    if (error.isEmpty && online.isNotEmpty) {
      await Future.wait(
        online.map((_ModelItem it) async {
          int n = 0;
          try {
            final env = await backend.sendControl(
              'model_store',
              <String, dynamic>{'action': 'ms_files', 'model_path': it.id},
            );
            final dynamic p = env.payload;
            if (p is Map && p['ok'] == true && p['files'] is List) {
              n = (p['files'] as List).length;
            }
          } on Object {
            n = 0;
          }
          if (gen == _searchGen) _ggufCount[it.id] = n;
        }),
      );
      if (gen != _searchGen) return;

      final List<int> idx = List<int>.generate(online.length, (int i) => i);
      idx.sort((int a, int b) {
        final int ga = (_ggufCount[online[a].id] ?? 0) > 0 ? 0 : 1;
        final int gb = (_ggufCount[online[b].id] ?? 0) > 0 ? 0 : 1;
        return ga != gb ? ga.compareTo(gb) : a.compareTo(b);
      });
      final List<_ModelItem> sorted = idx.map((int i) => online[i]).toList();
      online
        ..clear()
        ..addAll(sorted);
      final int ggufN = _ggufCount.values.where((int v) => v > 0).length;
      note += ' · 其中 $ggufN 个含可直接下载的 GGUF（已优先展示）';
    }

    try {
      final env = await backend.sendControl('model_store', <String, dynamic>{
        'action': 'list',
        'query': '',
      });
      final dynamic p = env.payload;
      if (p is Map && p['local_files'] is List) {
        for (final dynamic f in p['local_files'] as List) {
          if (f is! Map) continue;
          final Map<String, dynamic> fd = _asMap(f);
          final String fname = (fd['name'] ?? '').toString();
          if (fname.isEmpty) continue;
          final int bytes = fd['size'] is num ? (fd['size'] as num).toInt() : 0;
          final GgufPathInfo role = classifyGgufPath(fname);
          local.add(
            _ModelItem(
              id: (fd['path'] ?? 'file:$fname').toString(),
              name: fname,
              desc: role.canRunAlone ? '本地已下载主模型' : role.roleLabel,
              type: _classify(fname),
              owner: '本地',
              sizeText: bytes > 0 ? _fmtBytes(bytes) : '—',
              downloaded: true,
              role: role,
            ),
          );
        }
      } else {
        localError =
            '本地文件扫描失败：'
            '${p is Map ? p['error'] ?? '后端返回非预期结构' : '后端返回非预期结构'}';
      }
    } on Object catch (e) {
      localError = '本地文件扫描失败：$e';
    }

    if (!mounted || gen != _searchGen) return;
    setState(() {
      _online = online;
      _local = local;
      _error = error;
      _localError = localError;
      _note = note;
      _loading = false;
    });
  }

  static String _classify(String raw) {
    final String s = raw.toLowerCase();
    if (s.contains('文生图') ||
        s.contains('图像生成') ||
        s.contains('text-to-image') ||
        s.contains('image-generation') ||
        s.contains('diffusion') ||
        s.contains('stable-diffusion'))
      return '文生图';
    if (s.contains('语音合成') ||
        s.contains('语音') ||
        s.contains('tts') ||
        s.contains('speech-synthesis') ||
        s.contains('cosyvoice') ||
        s.contains('voice-clone'))
      return '语音合成';
    if (s.contains('视觉') ||
        s.contains('多模态') ||
        s.contains('图文') ||
        s.contains('vision') ||
        s.contains('multimodal') ||
        s.contains('visual') ||
        s.contains('image-caption'))
      return '视觉多模态';
    if (s.contains('文本生成') ||
        s.contains('text-generation') ||
        s.contains('instruct') ||
        s.contains('chat') ||
        s.contains('llm') ||
        s.contains('nlp'))
      return '文本生成';
    return '其他';
  }

  Widget _recommendSection() {
    final double? gb = _effectiveGb;
    final List<_Tier> recs = _recommendations;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Tga.pagePad, 12, Tga.pagePad, 0),
      child: TgaCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.tune_rounded, size: 16, color: Tga.primary),
                const SizedBox(width: 8),
                Expanded(child: Text('为你推荐 · 按本机可运行规格', style: Tga.body)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              gb == null
                  ? '未能读取本机内存，请选设备内存档位；推荐仍走魔搭真实搜索。'
                  : '检测到约 ${gb.toStringAsFixed(1)} GB 内存，按约 60% 可用于模型估算；'
                        '以 GGUF 文件实际大小为准。',
              style: Tga.caption,
            ),
            if (_memoryGb == null) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final _MemChoice c in _memChoices)
                    GestureDetector(
                      onTap: () => setState(() => _manualGb = c.gb),
                      child: TgaTag(
                        c.label,
                        color: _manualGb == c.gb ? Tga.primary : Tga.textSub,
                        filled: _manualGb == c.gb,
                      ),
                    ),
                ],
              ),
            ],
            if (recs.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: <Widget>[
                    for (final _Tier t in recs)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: SizedBox(
                          width: 158,
                          child: TgaCard(
                            padding: const EdgeInsets.all(10),
                            onTap: () => _applyRecommend(t),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  '${t.label} · ${t.params}',
                                  style: Tga.sub,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${t.quant} · 约 ${t.gb.toStringAsFixed(1)} GB',
                                  style: Tga.caption,
                                ),
                                const SizedBox(height: 6),
                                Row(
                                  children: <Widget>[
                                    TgaTag('搜索', color: Tga.primary),
                                    const Spacer(),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 16,
                                      color: Tga.textDim,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ] else if (gb != null) ...<Widget>[
              const SizedBox(height: 8),
              Text('该内存档位没有合适的端侧 GGUF 规格，可自行搜索。', style: Tga.caption),
            ],
          ],
        ),
      ),
    );
  }

  void _openLocalSheet(_ModelItem item) {
    showTgaGlassSheet<void>(
      context: context,
      backgroundColor: Tga.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (BuildContext ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(Icons.memory_rounded, size: 18, color: item.color),
                    const SizedBox(width: 8),
                    Expanded(child: Text(item.name, style: Tga.body)),
                  ],
                ),
                const SizedBox(height: 10),
                Text('类型：${item.type}', style: Tga.sub),
                const SizedBox(height: 4),
                Text('来源：${item.owner}', style: Tga.sub),
                if (item.sizeText.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  Text('体积：${item.sizeText}', style: Tga.sub),
                ],
                const SizedBox(height: 8),
                SelectableText(
                  '路径：${_localPathOf(item)}',
                  style: Tga.caption,
                  maxLines: 3,
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TgaButton(
                        label: '设为当前模型并对话',
                        icon: Icons.play_arrow_rounded,
                        onTap: () {
                          Navigator.of(ctx).pop();
                          _runLocal(item);
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _localPathOf(_ModelItem item) =>
      item.id.isNotEmpty ? item.id : item.name;

  Future<void> _runLocal(_ModelItem item) async {
    try {
      final registry = context.read<ModelRegistry>();
      await registry.refresh();
      ModelEntry? match;
      for (final e in registry.localEntries) {
        if (e.path == item.id || e.path?.endsWith('/${item.name}') == true) {
          match = e;
          break;
        }
      }
      if (match == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(TgaGlassSnackBar(content: Text('权重还没合并完成，暂时不能运行')));
        return;
      }
      await registry.setSelected(match.id);
      if (!mounted) return;
      Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(TgaGlassSnackBar(content: Text('启动失败：$e')));
    }
  }

  void _openFilesSheet(_ModelItem item) {
    final BackendClient backend = context.read<BackendClient>();
    showTgaGlassSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Tga.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (BuildContext ctx) => _MsFilesSheet(
        backend: backend,
        item: item,
        onDownloaded: () => _search(quiet: true),
      ),
    );
  }

  Future<void> _importLocal() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['gguf', 'bin'],
        withData: false,
      );
      final path = result?.files.single.path;
      if (path == null || path.isEmpty) return;
      final src = File(path);
      if (!await src.exists()) {
        throw StateError('选择的文件不存在：$path');
      }
      final store = await HarnessStore.instance();
      final dir = store.sub('downloads');
      await dir.create(recursive: true);
      final name = path
          .split(RegExp(r'[\\/]'))
          .last
          .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final target = File('${dir.path}/$name');
      if (await target.exists() &&
          await target.length() == await src.length()) {
      } else {
        await src.copy(target.path);
      }
      if (!mounted) return;
      final registry = context.read<ModelRegistry>();
      await registry.refresh();
      if (!mounted) return;
      setState(() => _mode = '已装');
      await _search(quiet: true);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(TgaGlassSnackBar(content: Text('已导入 $name，可在「已装」里运行')));
    } on Object catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(TgaGlassSnackBar(content: Text('导入失败：$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool installed = _mode == '已装';
    final List<_ModelItem> online = installed || _mode == '抱脸'
        ? <_ModelItem>[]
        : _cat == '全部'
        ? _online
        : _online.where((_ModelItem i) => i.type == _cat).toList();
    final List<_ModelItem> local = _cat == '全部'
        ? _local
        : _local.where((_ModelItem i) => i.type == _cat).toList();
    final bool allEmpty = online.isEmpty && local.isEmpty;

    final String caption = <String>[
      if (_error.isNotEmpty) _error,
      if (_localError.isNotEmpty) _localError,
      if (_note.isNotEmpty) _note,
    ].join('；');

    return TgaPage(
      title: '模型库',
      actions: <Widget>[
        TgaGlassButton.icon(
          kind: TgaGlassButtonKind.text,
          onPressed: _importLocal,
          icon: const Icon(Icons.file_upload_outlined, size: 18),
          label: const Text('导入'),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(Tga.pagePad, 4, Tga.pagePad, 0),
            child: TgaSegmented<String>(
              items: const <String>['推荐', '已装', '抱脸'],
              value: _mode,
              labelOf: (String s) => s,
              onChanged: (String v) {
                setState(() => _mode = v);
                if (v == '已装') _search(quiet: true);
              },
            ),
          ),
          if (_mode != '抱脸')
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Tga.pagePad,
                8,
                Tga.pagePad,
                0,
              ),
              child: TgaSearchField(
                hint: '搜索魔搭模型，例如 qwen',
                controller: _searchCtrl,
                onChanged: _onQueryChanged,
              ),
            ),
          if (_mode != '抱脸')
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Tga.pagePad,
                8,
                Tga.pagePad,
                0,
              ),
              child: Text(
                caption.isNotEmpty
                    ? caption
                    : '魔搭真实模型 · 含 GGUF 的仓库优先 · '
                          '无 GGUF 仓库自动推荐量化版',
                style: Tga.caption,
              ),
            ),
          if (_mode == '推荐') _recommendSection(),
          if (_mode != '抱脸')
            Padding(
              padding: const EdgeInsets.fromLTRB(Tga.pagePad, 12, 0, 10),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: TgaSegmented<String>(
                      items: _cats,
                      value: _cat,
                      labelOf: (String s) => s,
                      onChanged: (String v) => setState(() => _cat = v),
                    ),
                  ),
                  if (_loading)
                    SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Tga.primary,
                      ),
                    ),
                  const SizedBox(width: Tga.pagePad),
                ],
              ),
            ),
          if (_mode == '抱脸')
            Expanded(
              child: TgaHfPanel(onDownloaded: () => _search(quiet: true)),
            )
          else
            Expanded(
              child: allEmpty
                  ? (_loading
                        ? TgaEmpty('正在加载…', icon: Icons.storefront_outlined)
                        : _error.isNotEmpty
                        ? _errorArea()
                        : TgaEmpty(
                            installed
                                ? '还没有已下载的模型'
                                : _cat == '全部'
                                ? '没有找到相关模型'
                                : '该分类暂无模型',
                            icon: Icons.storefront_outlined,
                          ))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(
                        Tga.pagePad,
                        0,
                        Tga.pagePad,
                        24,
                      ),
                      children: <Widget>[
                        if (online.isNotEmpty) _sectionTitle('在线模型 · 魔搭社区'),
                        for (final _ModelItem it in online)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _StoreCard(
                              item: it,
                              ggufCount: _ggufCount[it.id],
                              onTap: () => _openFilesSheet(it),
                            ),
                          ),
                        if (local.isNotEmpty) _sectionTitle('本地已下载'),
                        for (final _ModelItem it in local)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _StoreCard(
                              item: it,
                              onTap: () => _openLocalSheet(it),
                              onRun: () => _runLocal(it),
                            ),
                          ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Widget _errorArea() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.wifi_off_rounded, size: 34, color: Tga.textDim),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              _error,
              style: Tga.sub,
              textAlign: TextAlign.center,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 12),
          TgaButton(
            label: '重试',
            onTap: () => _search(),
            icon: Icons.refresh_rounded,
            filled: false,
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(0, 2, 0, 8),
    child: Text(t, style: Tga.sub),
  );
}

class _Tier {
  const _Tier(this.label, this.params, this.quant, this.gb, this.query);

  final String label, params, quant, query;
  final double gb;
}

class _MemChoice {
  const _MemChoice(this.label, this.gb);

  final String label;
  final double gb;
}

class _ModelItem {
  _ModelItem({
    required this.id,
    required this.name,
    required this.desc,
    required this.type,
    required this.owner,
    this.tasks = const <String>[],
    this.downloadsText = '',
    this.sizeText = '',
    this.downloaded = false,
    this.online = false,
    this.role,
  });
  final String id, name, desc, type, owner;
  final List<String> tasks;
  final String downloadsText, sizeText;
  final bool downloaded, online;
  final GgufPathInfo? role;

  Color get color {
    switch (type) {
      case '文生图':
        return Tga.purple;
      case '视觉多模态':
        return Tga.cyan;
      case '语音合成':
        return Tga.gold;
      case '文本生成':
        return Tga.primary;
      default:
        return Tga.textSub;
    }
  }
}

class _StoreCard extends StatelessWidget {
  const _StoreCard({
    required this.item,
    required this.onTap,
    this.onRun,
    this.ggufCount,
  });
  final _ModelItem item;
  final VoidCallback onTap;
  final VoidCallback? onRun;

  final int? ggufCount;

  @override
  Widget build(BuildContext context) {
    final bool hasGguf = ggufCount != null && ggufCount! > 0;
    return TgaCard(
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: item.color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.auto_awesome_outlined,
                  size: 20,
                  color: item.color,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      item.name,
                      style: Tga.body,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (item.desc.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(
                        item.desc,
                        style: Tga.caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        if (item.online && hasGguf)
                          TgaTag('GGUF', color: Tga.green),
                        TgaTag(item.type, color: item.color),
                        for (final String t in item.tasks.take(3))
                          TgaTag(t, color: Tga.textSub),
                        if (item.online) TgaTag('魔搭在线', color: Tga.textSub),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _trailing(),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Icon(Icons.person_outline_rounded, size: 13, color: Tga.textDim),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  item.owner,
                  style: Tga.sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (item.online) ...<Widget>[
                Icon(Icons.download_outlined, size: 13, color: Tga.textDim),
                const SizedBox(width: 5),
                Text('${item.downloadsText} 次下载', style: Tga.sub),
              ] else ...<Widget>[
                Icon(Icons.data_usage_outlined, size: 13, color: Tga.textDim),
                const SizedBox(width: 5),
                Text(item.sizeText, style: Tga.sub),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _trailing() {
    if (item.online) {
      final bool hasGguf = ggufCount != null && ggufCount! > 0;
      return Row(
        children: <Widget>[
          Text(
            ggufCount == null
                ? 'GGUF 文件'
                : hasGguf
                ? 'GGUF×$ggufCount'
                : '切换量化版',
            style: Tga.caption,
          ),
          Icon(Icons.chevron_right_rounded, size: 18, color: Tga.textDim),
        ],
      );
    }
    if (item.downloaded) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TgaTag('已下载', color: Tga.green),
          if (item.role != null && !item.role!.canRunAlone)
            TgaTag('辅助文件', color: Tga.gold)
          else if (onRun != null) ...<Widget>[
            const SizedBox(width: 6),
            TgaGlassButton(
              kind: TgaGlassButtonKind.text,
              onPressed: onRun,
              child: const Text('运行'),
            ),
          ],
        ],
      );
    }
    return const SizedBox.shrink();
  }
}

class _MsFile {
  _MsFile({required this.path, required this.name, required this.size})
    : role = classifyGgufPath(path);
  final String path, name;
  final int size;
  final GgufPathInfo role;
}

class _QuantRepo {
  _QuantRepo({required this.path, required this.name, required this.ggufCount});
  final String path, name;
  final int ggufCount;
}

class _FileJob {
  _FileJob({required this.jobId, required this.fileName});
  final String jobId, fileName;
  double percent = 0;
  int downloaded = 0, total = 0;
  String status = 'running';
  String error = '';
}

class _MsFilesSheet extends StatefulWidget {
  const _MsFilesSheet({
    required this.backend,
    required this.item,
    required this.onDownloaded,
  });
  final BackendClient backend;
  final _ModelItem item;
  final VoidCallback onDownloaded;

  @override
  State<_MsFilesSheet> createState() => _MsFilesSheetState();
}

class _MsFilesSheetState extends State<_MsFilesSheet>
    with WidgetsBindingObserver {
  late String _repoPath;
  late String _repoName;
  late String _repoDesc;
  final List<_MsFile> _files = <_MsFile>[];
  final Map<String, _FileJob> _jobs = <String, _FileJob>{};
  List<_QuantRepo> _quant = <_QuantRepo>[];
  bool _quantSearching = false;
  String _quantError = '';
  bool _loading = true;
  String _error = '';
  Timer? _timer;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _repoPath = widget.item.id;
    _repoName = widget.item.name;
    _repoDesc = widget.item.desc;
    _loadFiles();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_jobs.values.any((_FileJob j) => j.status == 'running')) {
        _ensureTimer();
      }
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      TgaGlassSnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
    );
  }

  Future<void> _loadFiles() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final env = await widget.backend.sendControl(
        'model_store',
        <String, dynamic>{'action': 'ms_files', 'model_path': _repoPath},
      );
      final dynamic p = env.payload;
      if (p is Map && p['ok'] == true) {
        final List<_MsFile> files = <_MsFile>[];
        if (p['files'] is List) {
          for (final dynamic f in p['files'] as List) {
            if (f is! Map) continue;
            final Map<String, dynamic> fd = _asMap(f);
            final String path = (fd['path'] ?? '').toString();
            if (path.isEmpty) continue;
            files.add(
              _MsFile(
                path: path,
                name: (fd['name'] ?? path.split('/').last).toString(),
                size: fd['size'] is num ? (fd['size'] as num).toInt() : 0,
              ),
            );
          }
        }
        if (!mounted) return;
        setState(() {
          _files
            ..clear()
            ..addAll(files);
          _loading = false;
        });

        if (files.isEmpty) _findQuantRepos();
      } else {
        if (!mounted) return;
        setState(() {
          _error =
              '读取文件列表失败：'
              '${p is Map ? p['error'] ?? '后端返回非预期结构' : '后端返回非预期结构'}';
          _loading = false;
        });
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '读取文件列表失败：$e';
        _loading = false;
      });
    }
  }

  Future<void> _findQuantRepos() async {
    setState(() {
      _quantSearching = true;
      _quantError = '';
      _quant = <_QuantRepo>[];
    });
    final String short = _repoPath.split('/').last;
    try {
      final env = await widget.backend.sendControl(
        'model_store',
        <String, dynamic>{'action': 'ms_search', 'query': '$short GGUF'},
      );
      final dynamic p = env.payload;
      final List<String> candidates = <String>[];
      final Map<String, String> names = <String, String>{};
      if (p is Map && p['ok'] == true && p['models'] is List) {
        for (final dynamic m in p['models'] as List) {
          if (m is! Map) continue;
          final Map<String, dynamic> md = _asMap(m);
          final String path = (md['path'] ?? '').toString();
          if (path.isEmpty || path == _repoPath) continue;
          if (candidates.length >= 8) break;
          candidates.add(path);
          final String name = (md['name'] ?? path).toString();
          final String cn = (md['chinese_name'] ?? '').toString();
          names[path] = cn.isNotEmpty ? cn : name;
        }
      }
      final List<_QuantRepo> found = <_QuantRepo>[];
      await Future.wait(
        candidates.map((String path) async {
          try {
            final e2 = await widget.backend.sendControl(
              'model_store',
              <String, dynamic>{'action': 'ms_files', 'model_path': path},
            );
            final dynamic p2 = e2.payload;
            if (p2 is Map && p2['ok'] == true && p2['files'] is List) {
              final int n = (p2['files'] as List).length;
              if (n > 0) {
                found.add(
                  _QuantRepo(
                    path: path,
                    name: names[path] ?? path,
                    ggufCount: n,
                  ),
                );
              }
            }
          } on Object {}
        }),
      );
      if (!mounted) return;
      found.sort((_QuantRepo a, _QuantRepo b) => a.path.compareTo(b.path));
      setState(() {
        _quant = found;
        _quantSearching = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _quantSearching = false;
        _quantError = '搜索量化版失败：$e';
      });
    }
  }

  void _switchRepo(_QuantRepo r) {
    setState(() {
      _repoPath = r.path;
      _repoName = r.name;
      _repoDesc = r.path;
      _quant = <_QuantRepo>[];
      _files.clear();
      _jobs.clear();
    });
    _loadFiles();
  }

  Future<void> _startDownload(_MsFile f) async {
    try {
      final env = await widget.backend
          .sendControl('model_store', <String, dynamic>{
            'action': 'ms_download',
            'model_path': _repoPath,
            'file': f.path,
            'size': f.size,
          });
      final dynamic p = env.payload;
      if (p is Map && p['ok'] == true) {
        setState(() {
          _jobs[f.path] = _FileJob(
            jobId: (p['job_id'] ?? '').toString(),
            fileName: f.name,
          );
        });
        _ensureTimer();
      } else {
        _toast(
          '下载未启动：'
          '${p is Map ? p['error'] ?? '未知原因' : '后端返回非预期结构'}',
        );
      }
    } on Object catch (e) {
      _toast('下载请求失败：$e');
    }
  }

  void _ensureTimer() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(milliseconds: 900), (_) => _poll());
  }

  Future<void> _poll() async {
    if (_polling) return;
    final List<MapEntry<String, _FileJob>> running = _jobs.entries
        .where((MapEntry<String, _FileJob> e) => e.value.status == 'running')
        .toList();
    if (running.isEmpty) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _polling = true;
    bool finished = false;
    try {
      for (final MapEntry<String, _FileJob> e in running) {
        try {
          final env = await widget.backend.sendControl(
            'model_store',
            <String, dynamic>{
              'action': 'download_status',
              'job_id': e.value.jobId,
            },
          );
          final dynamic p = env.payload;
          if (p is Map && p['job'] is Map) {
            final Map<String, dynamic> job = _asMap(p['job'] as Map);
            e.value.percent = job['percent'] is num
                ? (job['percent'] as num).toDouble()
                : 0;
            e.value.downloaded = job['downloaded'] is num
                ? (job['downloaded'] as num).toInt()
                : 0;
            e.value.total = job['total'] is num
                ? (job['total'] as num).toInt()
                : 0;
            final String status = (job['status'] ?? '').toString();
            if (status == 'done') {
              e.value.status = 'done';
              finished = true;
              _toast('「${e.value.fileName}」已下载,可在训练设置-本地基底模型选用');
            } else if (status == 'failed' || status == 'cancelled') {
              e.value.status = status;
              e.value.error = (job['error'] ?? '').toString();
            }
          } else {
            e.value.status = 'failed';
            e.value.error =
                '${p is Map ? p['error'] ?? '后端返回非预期结构' : '后端返回非预期结构'}';
          }
        } on Object catch (err) {
          e.value.status = 'failed';
          e.value.error = '进度查询异常：$err';
        }
      }
    } finally {
      _polling = false;
    }
    if (!mounted) return;
    setState(() {});
    if (_jobs.values.every((_FileJob j) => j.status != 'running')) {
      _timer?.cancel();
      _timer = null;
    }

    if (finished) widget.onDownloaded();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.65,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          _repoName,
                          style: Tga.body,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _repoDesc,
                          style: Tga.caption,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  TgaIconButton(
                    icon: Icon(Icons.close_rounded, color: Tga.textSub),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(strokeWidth: 2, color: Tga.primary),
      );
    }
    if (_error.isNotEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Text(
                _error,
                style: Tga.sub,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 12),
            TgaButton(
              label: '重试',
              onTap: _loadFiles,
              icon: Icons.refresh_rounded,
              filled: false,
            ),
          ],
        ),
      );
    }
    if (_files.isEmpty) {
      if (_quantSearching) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              CircularProgressIndicator(strokeWidth: 2, color: Tga.primary),
              const SizedBox(height: 12),
              Text(
                '该仓库没有 GGUF，正在魔搭自动搜索量化版…',
                style: Tga.sub,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        );
      }
      if (_quant.isNotEmpty) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                '原仓库只有全量权重（safetensors），无端侧可直接下载的 GGUF。\n'
                '已在魔搭找到 ${_quant.length} 个含 GGUF 的量化版仓库，'
                '点选即可切换并下载：',
                style: Tga.sub,
              ),
            ),
            for (final _QuantRepo r in _quant)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TgaCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  onTap: () => _switchRepo(r),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.auto_awesome_outlined,
                        size: 18,
                        color: Tga.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              r.name,
                              style: Tga.body,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              r.path,
                              style: Tga.caption,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      TgaTag('GGUF×${r.ggufCount}', color: Tga.green),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: Tga.textDim,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      }
      if (_quantError.isNotEmpty) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: Text(
                  _quantError,
                  style: Tga.sub,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 12),
              TgaButton(
                label: '重试搜索量化版',
                onTap: _findQuantRepos,
                icon: Icons.refresh_rounded,
                filled: false,
              ),
            ],
          ),
        );
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Text(
            '该仓库没有可直接下载的 GGUF 文件，'
            '也未在魔搭搜到含 GGUF 的量化版仓库',
            style: Tga.sub,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final List<_MsFile> ordered = List<_MsFile>.of(_files)
      ..sort((_MsFile a, _MsFile b) {
        if (a.role.canRunAlone != b.role.canRunAlone) {
          return a.role.canRunAlone ? -1 : 1;
        }
        return a.size.compareTo(b.size);
      });
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      itemCount: ordered.length,
      itemBuilder: (BuildContext context, int i) => _fileRow(ordered[i]),
    );
  }

  Widget _fileRow(_MsFile f) {
    final _FileJob? job = _jobs[f.path];
    final bool running = job != null && job.status == 'running';
    final bool failed =
        job != null && (job.status == 'failed' || job.status == 'cancelled');
    final bool done = job != null && job.status == 'done';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  f.name,
                  key: ValueKey<String>('model-file-${f.path}'),
                  style: Tga.body,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  f.role.roleLabel,
                  style: Tga.caption.copyWith(
                    color: f.role.canRunAlone ? Tga.textSub : Tga.gold,
                  ),
                ),
                const SizedBox(height: 4),
                if (running) ...<Widget>[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (job.percent / 100).clamp(0.0, 1.0),
                      minHeight: 6,
                      backgroundColor: Tga.divider,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${job.percent.toStringAsFixed(1)}% · '
                    '${_fmtShort(job.downloaded)}'
                    '${job.total > 0 ? ' / ${_fmtShort(job.total)}' : ''}',
                    style: Tga.caption,
                  ),
                ] else ...<Widget>[
                  Text(_fmtBytes(f.size), style: Tga.caption),
                  if (failed)
                    Text(
                      '${job.status == 'cancelled' ? '下载已取消' : '下载失败'}'
                      '${job.error.isEmpty ? '' : '：${job.error}'}',
                      style: Tga.caption.copyWith(color: Tga.red),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (running)
            TgaTag('下载中', color: Tga.primary)
          else if (done)
            TgaTag('已下载', color: Tga.green)
          else
            TgaButton(
              label: failed ? '重试' : '下载',
              onTap: () => _startDownload(f),
              icon: Icons.download_rounded,
              filled: false,
            ),
        ],
      ),
    );
  }
}

Map<String, dynamic> _asMap(Map<dynamic, dynamic> m) =>
    m.map((dynamic k, dynamic v) => MapEntry(k.toString(), v));

String _fmtBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '$bytes B';
}

String _fmtShort(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)}G';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}M';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)}K';
  return '${bytes}B';
}

String _fmtThousands(int n) {
  final String s = n.toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}
