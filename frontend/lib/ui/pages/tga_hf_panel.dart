import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../bridge/backend_client.dart';
import '../../design/tga_design.dart';
import '../../design/tga_glass.dart';
import '../../harness/gguf_probe.dart';
import '../../harness/store.dart';
import '../../services/model_registry.dart';
import '../../design/tga_glass_controls.dart';

class TgaHfPanel extends StatefulWidget {
  const TgaHfPanel({super.key, required this.onDownloaded});

  final VoidCallback onDownloaded;

  @override
  State<TgaHfPanel> createState() => _TgaHfPanelState();
}

class _TgaHfPanelState extends State<TgaHfPanel> {
  static const String _recentsFile = 'hf_recents.json';
  final TextEditingController _ctrl = TextEditingController();
  final List<String> _recents = <String>[];
  List<Map<String, dynamic>> _models = <Map<String, dynamic>>[];
  List<Map<String, dynamic>> _files = <Map<String, dynamic>>[];
  final Map<String, _HfJob> _jobs = <String, _HfJob>{};
  String _repo = '';
  String _error = '';
  String _note = '';
  bool _loading = false;
  bool _loadingFiles = false;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _loadRecents();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _loadRecents() async {
    try {
      final store = await HarnessStore.instance();
      final raw = await store.readJson(_recentsFile);
      final list = raw['items'];
      if (list is List && mounted) {
        setState(() {
          _recents
            ..clear()
            ..addAll(list.map((e) => e.toString()).where((e) => e.isNotEmpty));
        });
      }
    } on Object {}
  }

  Future<void> _remember(String q) async {
    final s = q.trim();
    if (s.isEmpty) return;
    setState(() {
      _recents.remove(s);
      _recents.insert(0, s);
      if (_recents.length > 8) _recents.removeLast();
    });
    try {
      final store = await HarnessStore.instance();
      await store.writeJson(_recentsFile, <String, dynamic>{'items': _recents});
    } on Object {}
  }

  Future<void> _search([String? text]) async {
    final q = (text ?? _ctrl.text).trim();
    if (q.isEmpty) return;
    if (text != null) _ctrl.text = text;
    _poll?.cancel();
    setState(() {
      _loading = true;
      _error = '';
      _note = '';
      _models = <Map<String, dynamic>>[];
      _files = <Map<String, dynamic>>[];
      _repo = '';
    });
    await _remember(q);
    if (!mounted) return;
    try {
      final env = await context.read<BackendClient>().sendControl(
        'model_store',
        <String, dynamic>{'action': 'hf_search', 'query': q},
      );
      final p = env.payload;
      if (!mounted) return;
      if (p is Map && p['ok'] == true && p['models'] is List) {
        final models = (p['models'] as List)
            .whereType<Map>()
            .map((e) => e.cast<String, dynamic>())
            .toList();
        setState(() {
          _models = models;
          _note =
              '结果来自 ${(p['source'] ?? 'huggingface.co')} · '
              '共 ${models.length} 个仓库';
        });

        if (models.length == 1) {
          await _openRepo(models.first);
        }
      } else {
        setState(
          () => _error =
              '搜索失败：${p is Map ? p['error'] ?? '后端返回非预期结构' : '后端返回非预期结构'}',
        );
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = '搜索失败：$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openRepo(Map<String, dynamic> m) async {
    final repo = (m['id'] ?? m['repo'] ?? '').toString();
    if (repo.isEmpty) return;
    setState(() {
      _repo = repo;
      _loadingFiles = true;
      _error = '';
      _files = <Map<String, dynamic>>[];
    });
    try {
      final env = await context.read<BackendClient>().sendControl(
        'model_store',
        <String, dynamic>{'action': 'hf_files', 'repo': repo},
      );
      final p = env.payload;
      if (!mounted) return;
      if (p is Map && p['ok'] == true && p['files'] is List) {
        setState(() {
          _files = (p['files'] as List)
              .whereType<Map>()
              .map((e) => e.cast<String, dynamic>())
              .toList();
          _note = (p['note'] ?? '').toString();
        });
      } else {
        setState(
          () => _error =
              '读取文件失败：${p is Map ? p['error'] ?? '后端返回非预期结构' : '后端返回非预期结构'}',
        );
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = '读取文件失败：$e');
    } finally {
      if (mounted) setState(() => _loadingFiles = false);
    }
  }

  Future<void> _download(Map<String, dynamic> f) async {
    final file = (f['path'] ?? f['name'] ?? '').toString();
    if (_repo.isEmpty || file.isEmpty) return;
    try {
      final env = await context.read<BackendClient>().sendControl(
        'model_store',
        <String, dynamic>{
          'action': 'hf_download',
          'repo': _repo,
          'file': file,
          'size': f['size'] ?? 0,
        },
      );
      final p = env.payload;
      if (p is Map && p['job_id'] != null) {
        setState(() {
          _jobs[file] = _HfJob(
            id: p['job_id'].toString(),
            target: (p['target'] ?? '').toString(),
            status: (p['status'] ?? 'running').toString(),
            error: (p['error'] ?? '').toString(),
          );
        });
        _startPolling();
      } else {
        setState(
          () => _error =
              '下载启动失败：${p is Map ? p['error'] ?? '后端未返回任务' : '后端未返回任务'}',
        );
      }
    } on Object catch (e) {
      setState(() => _error = '下载启动失败：$e');
    }
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 900), (Timer t) async {
      final running = _jobs.entries
          .where((MapEntry<String, _HfJob> e) => e.value.status == 'running')
          .toList();
      if (running.isEmpty) {
        t.cancel();
        return;
      }
      for (final e in running) {
        try {
          final env = await context.read<BackendClient>().sendControl(
            'model_store',
            <String, dynamic>{
              'action': 'download_status',
              'job_id': e.value.id,
            },
          );
          final p = env.payload;
          final job = p is Map ? p['job'] : null;
          if (job is Map && mounted) {
            final status = (job['status'] ?? '').toString();
            setState(() {
              e.value
                ..status = status
                ..received = job['received'] is num
                    ? (job['received'] as num).toInt()
                    : 0
                ..total = job['total'] is num
                    ? (job['total'] as num).toInt()
                    : 0
                ..error = (job['error'] ?? '').toString();
            });
            if (status == 'done') widget.onDownloaded();
          }
        } on Object {}
      }
    });
  }

  Future<void> _run(_HfJob job) async {
    try {
      final ModelRegistry registry = context.read<ModelRegistry>();
      await registry.refresh();
      ModelEntry? match;
      for (final e in registry.localEntries) {
        if (e.path == job.target) {
          match = e;
          break;
        }
      }
      if (match == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            TgaGlassSnackBar(content: Text('权重还没合并完成，请等下载结束后再点运行')),
          );
        }
        return;
      }
      await registry.setSelected(match.id);
      if (!mounted) return;
      Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(TgaGlassSnackBar(content: Text('启动失败：$e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(Tga.pagePad, 0, Tga.pagePad, 24),
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: TgaSearchField(
                hint: '搜索模型名，或粘贴 HuggingFace 模型链接…',
                controller: _ctrl,
                onChanged: (_) {},
              ),
            ),
            const SizedBox(width: 8),
            TgaGlassButton(
              kind: TgaGlassButtonKind.filled,
              onPressed: _loading ? null : () => _search(),
              child: _loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('搜索'),
            ),
          ],
        ),
        if (_recents.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Text('保存的信息', style: Tga.caption),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: _recents
                .map(
                  (String q) => ActionChip(
                    label: Text(
                      q,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => _search(q),
                  ),
                )
                .toList(),
          ),
        ],
        if (_error.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Text(_error, style: Tga.caption.copyWith(color: Tga.iconRed)),
        ],
        if (_note.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Text(_note, style: Tga.caption),
        ],
        if (_models.isNotEmpty && _repo.isEmpty) ...<Widget>[
          const SizedBox(height: 12),
          for (final Map<String, dynamic> m in _models)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TgaCard(
                padding: EdgeInsets.zero,
                child: ListTile(
                  title: Text((m['id'] ?? '').toString(), style: Tga.body),
                  subtitle: Text(
                    '${(m['downloads'] ?? 0)} 次下载 · '
                    '${(m['pipeline_tag'] ?? '').toString().isEmpty ? '仓库' : m['pipeline_tag']}',
                    style: Tga.caption,
                  ),
                  trailing: Icon(
                    Icons.chevron_right_rounded,
                    color: Tga.textDim,
                  ),
                  onTap: () => _openRepo(m),
                ),
              ),
            ),
        ],
        if (_repo.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              TgaIconButton(
                onPressed: () => setState(() {
                  _repo = '';
                  _files = <Map<String, dynamic>>[];
                }),
                icon: const Icon(Icons.arrow_back_rounded, size: 18),
              ),
              Expanded(
                child: Text(
                  _repo,
                  style: Tga.body,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          if (_loadingFiles)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_files.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(
                _note.isEmpty ? '该仓库没有可直接下载的 GGUF 文件' : _note,
                style: Tga.sub,
              ),
            )
          else
            for (final Map<String, dynamic> f
                in (_files.toList()
                  ..sort((Map<String, dynamic> a, Map<String, dynamic> b) {
                    final GgufPathInfo ra = classifyGgufPath(
                      (a['path'] ?? '').toString(),
                    );
                    final GgufPathInfo rb = classifyGgufPath(
                      (b['path'] ?? '').toString(),
                    );
                    if (ra.canRunAlone != rb.canRunAlone) {
                      return ra.canRunAlone ? -1 : 1;
                    }
                    final int sa = a['size'] is num
                        ? (a['size'] as num).toInt()
                        : 0;
                    final int sb = b['size'] is num
                        ? (b['size'] as num).toInt()
                        : 0;
                    return sa.compareTo(sb);
                  })))
              _fileRow(f),
        ],
      ],
    );
  }

  Widget _fileRow(Map<String, dynamic> f) {
    final file = (f['path'] ?? '').toString();
    final job = _jobs[file];
    final int size = f['size'] is num ? (f['size'] as num).toInt() : 0;
    return HfModelFileCard(
      fileName: file.split('/').last,
      role: classifyGgufPath(file),
      sizeBytes: size,
      running: job != null && job.status == 'running',
      done: job != null && job.status == 'done',
      received: job == null ? 0 : job.received,
      total: job == null ? 0 : job.total,
      error: job == null ? '' : job.error,
      onDownload: () => _download(f),
      onRun: job == null ? null : () => _run(job),
    );
  }
}

class HfModelFileCard extends StatelessWidget {
  const HfModelFileCard({
    super.key,
    required this.fileName,
    required this.role,
    required this.sizeBytes,
    required this.running,
    required this.done,
    required this.received,
    required this.total,
    required this.error,
    required this.onDownload,
    required this.onRun,
  });

  final String fileName;
  final GgufPathInfo role;
  final int sizeBytes;
  final bool running;
  final bool done;
  final int received;
  final int total;
  final String error;
  final VoidCallback onDownload;
  final VoidCallback? onRun;

  static String formatBytes(int n) {
    if (n <= 0) return '—';
    const List<String> units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
    double value = n.toDouble();
    int index = 0;
    while (value >= 1024 && index < units.length - 1) {
      value /= 1024;
      index++;
    }
    return '${value.toStringAsFixed(index == 0 ? 0 : 1)} ${units[index]}';
  }

  @override
  Widget build(BuildContext context) {
    final double value = total > 0 ? (received / total).clamp(0.0, 1.0) : 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      child: TgaLiquidGlass(
        radius: 20,
        padding: const EdgeInsets.all(12),
        blurSigma: 18,
        opacity: 0.07,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    fileName,
                    key: ValueKey<String>('hf-model-$fileName'),
                    style: Tga.body,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(formatBytes(sizeBytes), style: Tga.caption),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              role.roleLabel,
              key: const ValueKey<String>('hf-model-role'),
              style: Tga.caption.copyWith(
                color: role.canRunAlone ? null : Tga.gold,
              ),
            ),
            if (running) ...<Widget>[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: value),
              const SizedBox(height: 4),
              Text(
                '${formatBytes(received)} / ${formatBytes(total)} · '
                '${(value * 100).toStringAsFixed(1)}%',
                style: Tga.caption,
              ),
            ],
            if (error.isNotEmpty)
              Text(error, style: Tga.caption.copyWith(color: Tga.iconRed)),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                if (done && role.canRunAlone)
                  TgaGlassButton.icon(
                    kind: TgaGlassButtonKind.filled,
                    onPressed: onRun,
                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                    label: const Text('运行'),
                  )
                else if (done)
                  const Text('已保存 · 辅助文件')
                else
                  TgaGlassButton.icon(
                    kind: TgaGlassButtonKind.outlined,
                    onPressed: running ? null : onDownload,
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: Text(running ? '下载中' : '下载'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HfJob {
  _HfJob({
    required this.id,
    required this.target,
    required this.status,
    this.error = '',
  });

  final String id;
  final String target;
  String status;
  String error;
  int received = 0;
  int total = 0;
}
