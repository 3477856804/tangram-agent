import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../bridge/backend_client.dart';
import '../../bridge/bridge_protocol.dart';
import '../../design/tga_design.dart';
import '../../design/tga_glass_controls.dart';

class TgaSphereGraphPage extends StatefulWidget {
  const TgaSphereGraphPage({super.key});

  @override
  State<TgaSphereGraphPage> createState() => _TgaSphereGraphPageState();
}

class _TgaSphereGraphPageState extends State<TgaSphereGraphPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  double _rotY = 0.5;
  double _rotX = -0.35;
  double _zoom = 1.0;
  double _lastScale = 1.0;
  double _velY = 0.0;
  double _velX = 0.0;
  bool _dragging = false;
  bool _appResumed = true;

  int _selected = -1;
  double _selT = 1.0;

  late final Ticker _ticker;

  List<String> _names = <String>[];
  List<int> _degrees = <int>[];
  List<_V3> _pos = <_V3>[];
  List<_Edge> _edges = <_Edge>[];
  Map<int, List<int>> _neighbors = <int, List<int>>{};
  List<int> _rank = <int>[];
  int _maxWeight = 1;
  int _revision = 0;

  bool _loading = true;
  String _error = '';

  final TextEditingController _searchCtl = TextEditingController();
  String _searchTerm = '';

  bool _searchNode(String term) {
    final String q = term.trim();
    if (q.isEmpty) return false;
    int? exact;
    int? partial;
    for (int i = 0; i < _names.length; i++) {
      if (_names[i] == q) {
        exact = i;
        break;
      }
      if (partial == null && _names[i].contains(q)) partial = i;
    }
    final int? hit = exact ?? partial;
    if (hit == null) return false;
    final _V3 v = _pos[hit];

    setState(() {
      _searchTerm = q;
      _selected = hit;
      _selT = 0;
      _rotY = math.atan2(v.x, v.z);
      _rotX = -math.asin(v.y.clamp(-1.0, 1.0));
      _velY = 0;
      _velX = 0;
    });
    _syncTicker();
    return true;
  }

  final List<Offset> _screen = <Offset>[];
  final List<double> _zs = <double>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _ticker = createTicker(_onTick);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchCtl.dispose();
    _ticker.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bool resumed = state == AppLifecycleState.resumed;
    if (resumed != _appResumed) {
      _appResumed = resumed;
      _syncTicker();
    }
  }

  bool get _needsFrames =>
      _appResumed &&
      !_dragging &&
      _names.isNotEmpty &&
      (_velY.abs() >= 0.00012 || _velX.abs() >= 0.00012 || _selT < 1.0);

  void _syncTicker() {
    if (!mounted) return;
    if (_needsFrames) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration dt) {
    if (!_needsFrames) {
      _ticker.stop();
      return;
    }
    setState(() {
      if (_selT < 1.0) _selT = math.min(1.0, _selT + 0.07);
      if (_velY.abs() >= 0.00012 || _velX.abs() >= 0.00012) {
        _rotY += _velY;
        _rotX = (_rotX + _velX).clamp(-1.4, 1.4).toDouble();
        _velY *= 0.94;
        _velX *= 0.94;
      } else {
        _velY = 0;
        _velX = 0;
      }
    });
  }

  Future<void> _load() async {
    final BackendClient client = context.read<BackendClient>();
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final BridgeEnvelope env = await client.sendControl(
        'rpc',
        <String, dynamic>{'action': 'graph_query'},
      );
      final dynamic p = env.payload;
      final Map<String, dynamic> m = p is Map
          ? Map<String, dynamic>.from(p)
          : <String, dynamic>{};
      if (m['ok'] != true) {
        throw StateError((m['error'] ?? 'graph_query 未返回数据').toString());
      }
      final List<String> names = <String>[];
      final List<int> degrees = <int>[];
      final Map<String, int> index = <String, int>{};
      for (final dynamic n in (m['nodes'] as List? ?? <dynamic>[])) {
        if (n is! Map) continue;
        final String name = (n['name'] ?? '').toString();
        if (name.isEmpty || index.containsKey(name)) continue;
        index[name] = names.length;
        names.add(name);
        degrees.add((n['degree'] is num) ? (n['degree'] as num).toInt() : 1);
      }

      final Map<String, int> wmap = <String, int>{};
      final Map<int, List<int>> neighbors = <int, List<int>>{};
      for (final dynamic e in (m['edges'] as List? ?? <dynamic>[])) {
        if (e is! Map) continue;
        final int? a = index[(e['subject'] ?? '').toString()];
        final int? b = index[(e['obj'] ?? '').toString()];
        if (a == null || b == null || a == b) continue;
        final int lo = math.min(a, b);
        final int hi = math.max(a, b);
        final String key = '$lo-$hi';
        wmap[key] = (wmap[key] ?? 0) + 1;
        neighbors.putIfAbsent(lo, () => <int>[]).add(hi);
        neighbors.putIfAbsent(hi, () => <int>[]).add(lo);
      }
      final List<_Edge> edges = <_Edge>[];
      int maxW = 1;
      wmap.forEach((String key, int w) {
        final List<String> ab = key.split('-');
        edges.add(_Edge(int.parse(ab[0]), int.parse(ab[1]), w));
        if (w > maxW) maxW = w;
      });

      final Map<int, List<int>> dedup = <int, List<int>>{};
      neighbors.forEach((int k, List<int> v) {
        dedup[k] = v.toSet().toList();
      });

      final List<int> order = List<int>.generate(names.length, (int i) => i)
        ..sort((int a, int b) => degrees[b].compareTo(degrees[a]));
      final List<int> rank = List<int>.filled(names.length, 0);
      for (int i = 0; i < order.length; i++) {
        rank[order[i]] = i;
      }
      if (!mounted) return;
      setState(() {
        _names = names;
        _degrees = degrees;
        _edges = edges;
        _neighbors = dedup;
        _rank = rank;
        _maxWeight = maxW;
        _pos = _fibonacciSphere(names.length);
        _revision++;
        _selected = -1;
        _selT = 1.0;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  static List<_V3> _fibonacciSphere(int n) {
    if (n <= 0) return <_V3>[];
    if (n == 1) return <_V3>[_V3(0, 0, 1)];
    final List<_V3> pts = <_V3>[];
    final double golden = math.pi * (3 - math.sqrt(5));
    for (int i = 0; i < n; i++) {
      final double y = 1 - (i / (n - 1)) * 2;
      final double r = math.sqrt(math.max(0, 1 - y * y));
      final double t = golden * i;
      pts.add(_V3(math.cos(t) * r, y, math.sin(t) * r));
    }
    return pts;
  }

  void _onTapUp(TapUpDetails d) {
    if (_names.isEmpty) return;
    double best = 16 * 16;
    int bi = -1;
    for (int i = 0; i < _screen.length && i < _names.length; i++) {
      if (_zs[i] < 0) continue;
      final double dd = (_screen[i] - d.localPosition).distanceSquared;
      if (dd < best) {
        best = dd;
        bi = i;
      }
    }
    if (bi >= 0) {
      setState(() {
        _selected = bi;
        _selT = 0.0;
      });
      _syncTicker();
      _showDetails(bi);
    } else if (_selected >= 0) {
      setState(() => _selected = -1);
    }
  }

  void _showDetails(int idx) {
    showTgaGlassSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (BuildContext ctx) => _NodeDetailSheet(
        client: context.read<BackendClient>(),
        name: _names[idx],
        degree: _degrees[idx],
        related: (_neighbors[idx] ?? <int>[])
            .take(12)
            .map((int i) => _names[i])
            .toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return TgaPage(
      title: '知识图谱',
      actions: <Widget>[
        if (!_loading && _names.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: TgaTag('${_names.length} 节点', color: Tga.cyan),
          ),
        TgaIconButton(
          icon: Icon(Icons.refresh_rounded, color: Tga.textSub),
          tooltip: '重新拉取图谱',
          onPressed: _loading ? null : _load,
        ),
        TgaIconButton(
          icon: Icon(Icons.center_focus_strong_outlined, color: Tga.textSub),
          tooltip: '复位视角',
          onPressed: () => setState(() {
            _rotY = 0.5;
            _rotX = -0.35;
            _zoom = 1.0;
            _velY = 0;
            _velX = 0;
          }),
        ),
      ],
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('拖拽旋转（带惯性）· 双指/滚轮缩放 · 点击节点查看详情', style: Tga.sub),
            ),
          ),
          if (!_loading && _names.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TgaTextField(
                controller: _searchCtl,
                style: TextStyle(color: Tga.text, fontSize: 13),
                decoration: InputDecoration(
                  hintText: '搜索实体节点，回车定位高亮',
                  hintStyle: TextStyle(color: Tga.textDim, fontSize: 13),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: 18,
                    color: Tga.textSub,
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: Tga.card,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: Tga.divider),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(color: Tga.divider),
                  ),
                ),
                onSubmitted: (String value) {
                  if (!_searchNode(value)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      TgaGlassSnackBar(
                        content: Text('未找到匹配“${value.trim()}”的节点'),
                      ),
                    );
                  } else {
                    _showDetails(_selected);
                  }
                },
              ),
            ),
          Expanded(
            child: _loading
                ? Center(
                    child: SizedBox(
                      width: 30,
                      height: 30,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.6,
                        color: Tga.primary,
                      ),
                    ),
                  )
                : _names.isEmpty
                ? _emptyState()
                : _sphereView(),
          ),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
              child: TgaCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: <Widget>[
                    Icon(Icons.error_outline_rounded, size: 16, color: Tga.red),
                    const SizedBox(width: 10),
                    Expanded(child: Text('图谱数据获取失败：$_error', style: Tga.sub)),
                    TgaButton(label: '重试', onTap: _load, filled: false),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _emptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.account_tree_outlined, size: 42, color: Tga.textDim),
          const SizedBox(height: 12),
          Text('还没有对话记录，聊几句就会生成知识图谱', style: Tga.sub),
          const SizedBox(height: 16),
          TgaButton(
            label: '刷新',
            onTap: _load,
            icon: Icons.refresh_rounded,
            filled: false,
          ),
        ],
      ),
    );
  }

  Widget _sphereView() {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double size =
            math.min(constraints.maxWidth, constraints.maxHeight) * 0.86;
        return Container(
          decoration: BoxDecoration(
            color: Tga.bg,
            gradient: RadialGradient(
              center: const Alignment(0, -0.06),
              radius: 1.15,
              colors: <Color>[
                Tga.primary.withValues(alpha: 0.08),
                Tga.primary.withValues(alpha: 0.02),
                Tga.primary.withValues(alpha: 0.0),
              ],
            ),
          ),
          child: Center(
            child: SizedBox(
              width: size,
              height: size,
              child: GestureDetector(
                onTapUp: _onTapUp,
                onScaleStart: (ScaleStartDetails _) {
                  _lastScale = 1.0;
                  _dragging = true;
                  _syncTicker();
                },
                onScaleUpdate: (ScaleUpdateDetails d) {
                  setState(() {
                    if (d.pointerCount >= 2) {
                      _zoom = (_zoom * (d.scale / _lastScale))
                          .clamp(0.6, 2.4)
                          .toDouble();
                      _lastScale = d.scale;
                    } else {
                      final double dy = d.focalPointDelta.dx * 0.008;
                      final double dx = -d.focalPointDelta.dy * 0.008;
                      _rotY += dy;
                      _rotX = (_rotX + dx).clamp(-1.4, 1.4).toDouble();
                      _velY = _velY * 0.6 + dy * 0.4;
                      _velX = _velX * 0.6 + dx * 0.4;
                    }
                  });
                },
                onScaleEnd: (ScaleEndDetails _) {
                  _dragging = false;
                  _syncTicker();
                },
                child: Listener(
                  onPointerSignal: (PointerSignalEvent e) {
                    if (e is PointerScrollEvent) {
                      setState(() {
                        _zoom = (_zoom - e.scrollDelta.dy * 0.0012)
                            .clamp(0.6, 2.4)
                            .toDouble();
                      });
                    }
                  },
                  child: CustomPaint(
                    painter: _SpherePainter(
                      rotX: _rotX,
                      rotY: _rotY,
                      zoom: _zoom,
                      pos: _pos,
                      degrees: _degrees,
                      names: _names,
                      rank: _rank,
                      edges: _edges,
                      maxWeight: _maxWeight,
                      revision: _revision,
                      screen: _screen,
                      zs: _zs,
                      selected: _selected,
                      selT: _selT,
                      searchTerm: _searchTerm,
                    ),
                    size: Size(size, size),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Edge {
  const _Edge(this.a, this.b, this.weight);
  final int a, b, weight;
}

class _SpherePainter extends CustomPainter {
  _SpherePainter({
    required this.rotX,
    required this.rotY,
    required this.zoom,
    required this.pos,
    required this.degrees,
    required this.names,
    required this.rank,
    required this.edges,
    required this.maxWeight,
    required this.revision,
    required this.screen,
    required this.zs,
    required this.selected,
    required this.selT,
    this.searchTerm = '',
  });

  final String searchTerm;
  final double rotX, rotY, zoom;
  final List<_V3> pos;
  final List<int> degrees;
  final List<String> names;
  final List<int> rank;
  final List<_Edge> edges;
  final int maxWeight;
  final int revision;
  final int selected;
  final double selT;

  final List<Offset> screen;
  final List<double> zs;

  static const int _labelTop = 5;

  static const double _backDim = 0.32;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = math.min(size.width, size.height) / 2 * 0.82 * zoom;

    final Rect glowRect = Rect.fromCircle(center: center, radius: radius * 1.4);
    canvas.drawCircle(
      center,
      radius * 1.4,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            Tga.primary.withValues(alpha: 0.12),
            Tga.primary.withValues(alpha: 0.0),
          ],
        ).createShader(glowRect),
    );

    canvas.drawCircle(
      center,
      radius * 1.02,
      Paint()
        ..color = Tga.primary.withValues(alpha: 0.18)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1,
    );

    screen.clear();
    zs.clear();
    final List<_V3> rot = <_V3>[];
    for (final _V3 v in pos) {
      final _V3 r = v.rotateX(rotX).rotateY(rotY);
      final double persp = 1 + r.z * 0.32;
      screen.add(
        Offset(
          center.dx + r.x * radius * persp,
          center.dy + r.y * radius * persp,
        ),
      );
      zs.add(r.z);
      rot.add(r);
    }

    _drawMesh(canvas, center, radius);
    _drawTopHighlight(canvas, center, radius);

    _drawEdges(canvas, center, radius, rot);
    final List<double> nodeRs = _drawNodes(canvas);
    _drawLabels(canvas, size, nodeRs);
  }

  static Color nodeColorFor(String name) =>
      Tga.sphereNodes[name.hashCode.abs() % Tga.sphereNodes.length];

  void _drawEdges(Canvas canvas, Offset center, double radius, List<_V3> rot) {
    final double viewR = radius * 1.6;
    final List<_Edge> sortedEdges = List<_Edge>.from(edges)
      ..sort((_Edge a, _Edge b) {
        final double za = (zs[a.a] + zs[a.b]) / 2;
        final double zb = (zs[b.a] + zs[b.b]) / 2;
        return za.compareTo(zb);
      });
    final double invMax = 1.0 / math.max(1, maxWeight);
    for (final _Edge e in sortedEdges) {
      final Offset sea = screen[e.a], seb = screen[e.b];
      if ((sea.dx - center.dx).abs() > viewR &&
          (seb.dx - center.dx).abs() > viewR &&
          (sea.dy - center.dy).abs() > viewR &&
          (seb.dy - center.dy).abs() > viewR) {
        continue;
      }
      final double avgZ = (zs[e.a] + zs[e.b]) / 2;
      final double depth = (avgZ + 1) / 2;
      final double w = (e.weight * invMax).clamp(0.0, 1.0);
      double alpha = (0.05 + depth * depth * 0.30) * (0.45 + w * 0.55);
      if (avgZ < 0) alpha *= _backDim;
      if (alpha < 0.012) continue;

      final _V3 a = rot[e.a], b = rot[e.b];
      final _V3 sum = _V3(a.x + b.x, a.y + b.y, a.z + b.z);
      final double sl = math.sqrt(
        sum.x * sum.x + sum.y * sum.y + sum.z * sum.z,
      );
      final _V3 ctrl = sl < 1e-3
          ? _V3(a.x, a.y + 0.5, a.z)
          : _V3(sum.x / sl * 1.05, sum.y / sl * 1.05, sum.z / sl * 1.05);
      final double cp = 1 + ctrl.z * 0.32;
      final Offset c = Offset(
        center.dx + ctrl.x * radius * cp,
        center.dy + ctrl.y * radius * cp,
      );

      final Path path = Path()
        ..moveTo(screen[e.a].dx, screen[e.a].dy)
        ..quadraticBezierTo(c.dx, c.dy, screen[e.b].dx, screen[e.b].dy);

      final Offset pa = screen[e.a], pb = screen[e.b];
      final Color ca = nodeColorFor(names[e.a]);
      final Color cb = nodeColorFor(names[e.b]);
      final double gx = (pa.dx - pb.dx).abs() < 1.0
          ? 0.0
          : (pa.dx <= pb.dx ? -1.0 : 1.0);
      final double gy = (pa.dy - pb.dy).abs() < 1.0
          ? 0.0
          : (pa.dy <= pb.dy ? -1.0 : 1.0);
      final Paint p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.45 + w * 1.7 + depth * 0.6
        ..strokeCap = StrokeCap.round;
      if (gx == 0 && gy == 0) {
        p.color = Color.lerp(ca, cb, 0.5)!.withValues(alpha: alpha);
      } else {
        p.shader = LinearGradient(
          begin: Alignment(gx, gy),
          end: Alignment(-gx, -gy),
          colors: <Color>[
            ca.withValues(alpha: alpha),
            cb.withValues(alpha: alpha),
          ],
        ).createShader(Rect.fromPoints(pa, pb));
      }
      canvas.drawPath(path, p);
    }
  }

  List<double> _drawNodes(Canvas canvas) {
    final List<int> order = List<int>.generate(pos.length, (int i) => i)
      ..sort((int a, int b) => zs[a].compareTo(zs[b]));
    final List<double> nodeRs = List<double>.filled(pos.length, 0);
    for (final int i in order) {
      final double depth = (zs[i] + 1) / 2;
      final bool back = zs[i] < 0;
      final bool isSel = i == selected;

      final double degFactor =
          1.0 + math.sqrt((degrees[i] > 0 ? degrees[i] : 1).toDouble()) / 12;
      double nodeR = (1.05 + depth * 1.15) * math.min(degFactor, 1.55) * zoom;
      if (isSel) nodeR *= 1 + 0.45 * _easeOutBack(selT);
      nodeRs[i] = nodeR;

      final Color base = nodeColorFor(names[i]);

      final double glowA =
          (back ? 0.22 * 0.35 : 0.22 * (0.45 + depth * 0.55)) +
          (isSel ? 0.10 : 0.0);
      final double haloR = nodeR * 1.85;
      canvas.drawCircle(
        screen[i],
        haloR,
        Paint()
          ..shader = RadialGradient(
            colors: <Color>[
              base.withValues(alpha: glowA),
              base.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromCircle(center: screen[i], radius: haloR)),
      );

      final double bodyA = back ? _backDim + 0.02 : 0.72 + depth * 0.28;
      final Color inner = Color.lerp(base, Colors.white, 0.30 + depth * 0.30)!;
      final Color outer = Color.lerp(base, Tga.bg, 0.45)!;
      canvas.drawCircle(
        screen[i],
        nodeR,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(-0.3, -0.35),
            colors: <Color>[
              inner.withValues(alpha: bodyA),
              outer.withValues(alpha: bodyA),
            ],
          ).createShader(Rect.fromCircle(center: screen[i], radius: nodeR)),
      );

      if (isSel) {
        canvas.drawCircle(
          screen[i],
          nodeR + 1.6,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.92)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }

      if (searchTerm.isNotEmpty && names[i].contains(searchTerm)) {
        canvas.drawCircle(
          screen[i],
          nodeR + (isSel ? 4.2 : 2.6),
          Paint()
            ..color = Tga.cyan.withValues(alpha: 0.9)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
      }
    }
    return nodeRs;
  }

  void _drawLabels(Canvas canvas, Size size, List<double> nodeRs) {
    final List<int> cands = <int>[];
    for (int i = 0; i < names.length && i < zs.length; i++) {
      if (i == selected) continue;
      if (zs[i] > 0.5 || rank[i] < _labelTop) cands.add(i);
    }
    cands.sort((int a, int b) {
      final int c = zs[b].compareTo(zs[a]);
      return c != 0 ? c : rank[a].compareTo(rank[b]);
    });
    if (selected >= 0 && selected < names.length && selected < zs.length) {
      cands.add(selected);
    }

    const double padX = 4.5, padY = 2.0;

    const double cell = 96.0;
    final Map<int, List<Rect>> grid = <int, List<Rect>>{};
    for (final int i in cands) {
      final bool isSel = i == selected;
      final double alpha = zs[i] < 0
          ? 0.32
          : 0.55 + 0.45 * zs[i].clamp(0.0, 1.0);
      final TextPainter tp = TextPainter(
        text: TextSpan(
          text: names[i],
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w600,
            color: Tga.text.withValues(alpha: alpha),
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 100);

      double dx = screen[i].dx + nodeRs[i] + 5;
      if (dx + tp.width + padX * 2 > size.width - 2) {
        dx = screen[i].dx - nodeRs[i] - 5 - tp.width - padX * 2;
      }
      final double dy = (screen[i].dy - tp.height / 2)
          .clamp(padY, size.height - tp.height - padY * 2)
          .toDouble();
      final Rect pill = Rect.fromLTWH(
        dx,
        dy,
        tp.width + padX * 2,
        tp.height + padY * 2,
      );
      if (!isSel) {
        bool hit = false;
        final int x0 = (pill.left ~/ cell), x1 = (pill.right ~/ cell);
        final int y0 = (pill.top ~/ cell), y1 = (pill.bottom ~/ cell);
        for (int gx = x0; gx <= x1 && !hit; gx++) {
          for (int gy = y0; gy <= y1 && !hit; gy++) {
            final List<Rect>? bucket = grid[gx * 100003 + gy];
            if (bucket == null) continue;
            for (final Rect r in bucket) {
              if (r.overlaps(pill)) {
                hit = true;
                break;
              }
            }
          }
        }
        if (hit) continue;
      }

      final int px0 = (pill.left ~/ cell), px1 = (pill.right ~/ cell);
      final int py0 = (pill.top ~/ cell), py1 = (pill.bottom ~/ cell);
      for (int gx = px0; gx <= px1; gx++) {
        for (int gy = py0; gy <= py1; gy++) {
          final int k = gx * 100003 + gy;
          (grid[k] ??= <Rect>[]).add(pill);
        }
      }

      final RRect bg = RRect.fromRectAndRadius(pill, const Radius.circular(5));
      canvas.drawRRect(
        bg,
        Paint()
          ..color = Tga.card.withValues(alpha: 0.82 * alpha.clamp(0.35, 1.0)),
      );
      canvas.drawRRect(
        bg,
        Paint()
          ..color = (isSel ? Tga.primary : Tga.divider).withValues(
            alpha: isSel ? 0.75 : 0.6 * alpha,
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSel ? 1.1 : 0.7,
      );
      tp.paint(canvas, Offset(dx + padX, dy + padY));
    }
  }

  static double _easeOutBack(double t) {
    const double c1 = 1.70158, c3 = c1 + 1;
    final double p = t - 1;
    return 1 + c3 * p * p * p + c1 * p * p;
  }

  void _drawMesh(Canvas canvas, Offset center, double radius) {
    final Paint p = Paint()
      ..color = Tga.primary.withValues(alpha: 0.06)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7;
    void drawCircle3D(_V3 Function(int k, int steps) gen) {
      const int steps = 72;
      final Path path = Path();
      bool started = false;
      for (int k = 0; k <= steps; k++) {
        final _V3 r = gen(k % steps, steps).rotateX(rotX).rotateY(rotY);
        final double persp = 1 + r.z * 0.32;
        final Offset o = Offset(
          center.dx + r.x * radius * persp,
          center.dy + r.y * radius * persp,
        );
        if (!started) {
          path.moveTo(o.dx, o.dy);
          started = true;
        } else {
          path.lineTo(o.dx, o.dy);
        }
      }
      canvas.drawPath(path, p);
    }

    for (final double y in <double>[-0.72, -0.24, 0.24, 0.72]) {
      final double r = math.sqrt(math.max(0, 1 - y * y));
      drawCircle3D((int k, int steps) {
        final double t = k / steps * 2 * math.pi;
        return _V3(math.cos(t) * r, y, math.sin(t) * r);
      });
    }

    for (final double ph in <double>[
      0.0,
      math.pi / 4,
      math.pi / 2,
      3 * math.pi / 4,
    ]) {
      drawCircle3D((int k, int steps) {
        final double t = k / steps * 2 * math.pi;
        return _V3(
          math.cos(t) * math.cos(ph),
          math.sin(t),
          -math.cos(t) * math.sin(ph),
        );
      });
    }
  }

  void _drawTopHighlight(Canvas canvas, Offset center, double radius) {
    final Color hi = Color.lerp(Tga.primary, Tga.text, 0.35)!;
    final Rect ring = Rect.fromCircle(center: center, radius: radius * 1.02);
    canvas.drawArc(
      ring,
      -math.pi * 0.90,
      math.pi * 0.42,
      false,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.topRight,
          colors: <Color>[
            hi.withValues(alpha: 0.0),
            hi.withValues(alpha: 0.22),
            hi.withValues(alpha: 0.0),
          ],
        ).createShader(ring)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _SpherePainter old) =>
      old.rotX != rotX ||
      old.rotY != rotY ||
      old.zoom != zoom ||
      old.revision != revision ||
      old.selected != selected ||
      old.selT != selT ||
      old.searchTerm != searchTerm;
}

class _V3 {
  const _V3(this.x, this.y, this.z);
  final double x, y, z;

  _V3 rotateY(double a) {
    final double c = math.cos(a), s = math.sin(a);
    return _V3(x * c + z * s, y, -x * s + z * c);
  }

  _V3 rotateX(double a) {
    final double c = math.cos(a), s = math.sin(a);
    return _V3(x, y * c - z * s, y * s + z * c);
  }
}

class _Excerpt {
  const _Excerpt(this.day, this.role, this.text);
  final String day, role, text;
}

class _NodeDetailSheet extends StatefulWidget {
  const _NodeDetailSheet({
    required this.client,
    required this.name,
    required this.degree,
    required this.related,
  });
  final BackendClient client;
  final String name;
  final int degree;
  final List<String> related;

  @override
  State<_NodeDetailSheet> createState() => _NodeDetailSheetState();
}

class _NodeDetailSheetState extends State<_NodeDetailSheet> {
  static final RegExp _urlRe = RegExp(r"""https?://[^\s，。；、！？)）】>"'<>]+""");

  bool _loading = true;
  String _error = '';
  List<_Excerpt> _excerpts = <_Excerpt>[];

  @override
  void initState() {
    super.initState();
    _loadExcerpts();
  }

  Future<void> _loadExcerpts() async {
    try {
      final BridgeEnvelope env = await widget.client.sendControl(
        'memory_event',
        <String, dynamic>{'action': 'diary'},
      );
      final dynamic p = env.payload;
      final Map<String, dynamic> m = p is Map
          ? Map<String, dynamic>.from(p)
          : <String, dynamic>{};
      final List<_Excerpt> out = <_Excerpt>[];
      for (final dynamic d in (m['days'] as List? ?? <dynamic>[])) {
        if (d is! Map) continue;
        final String day = (d['day'] ?? '').toString();
        for (final dynamic e in (d['entries'] as List? ?? <dynamic>[])) {
          if (e is! Map) continue;
          final String text = (e['text'] ?? '').toString();
          if (text.contains(widget.name)) {
            out.add(_Excerpt(day, (e['role'] ?? '').toString(), text));
            if (out.length >= 5) break;
          }
        }
        if (out.length >= 5) break;
      }
      if (!mounted) return;
      setState(() {
        _excerpts = out;
        _loading = false;
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  String _roleLabel(String role) => switch (role) {
    'user' => '我',
    'assistant' => 'AI',
    'memory' => '记忆',
    _ => role.isEmpty ? '记录' : role,
  };

  Future<void> _copyUrl(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(TgaGlassSnackBar(content: Text('链接已复制到剪贴板')));
  }

  @override
  Widget build(BuildContext context) {
    final List<String> urls = <String>[];
    for (final _Excerpt e in _excerpts) {
      for (final RegExpMatch m in _urlRe.allMatches(e.text)) {
        final String u = m.group(0)!;
        if (!urls.contains(u)) urls.add(u);
      }
    }
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      minChildSize: 0.3,
      maxChildSize: 0.85,
      builder: (BuildContext ctx, ScrollController scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: Tga.card,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
          children: <Widget>[
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: Tga.divider,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    widget.name,
                    style: Tga.h2,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TgaTag('度数 ${widget.degree}', color: Tga.cyan),
              ],
            ),
            const SizedBox(height: 14),
            Text('关联实体（${widget.related.length}）', style: Tga.h2),
            const SizedBox(height: 8),
            if (widget.related.isEmpty)
              Text('暂无共现关联词', style: Tga.sub)
            else
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final String r in widget.related)
                    TgaTag(r, color: Tga.purple),
                ],
              ),
            const SizedBox(height: 16),
            Text('对话摘录（真实检索，最多 5 条）', style: Tga.h2),
            const SizedBox(height: 8),
            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Tga.primary,
                    ),
                  ),
                ),
              )
            else if (_error.isNotEmpty)
              Text('摘录检索失败：$_error', style: Tga.sub)
            else if (_excerpts.isEmpty)
              Text('没有找到包含「${widget.name}」的对话记录', style: Tga.sub)
            else
              for (final _Excerpt e in _excerpts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Tga.bgSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '${e.day} · ${_roleLabel(e.role)}',
                          style: Tga.caption,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          e.text,
                          style: Tga.sub,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
            if (urls.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text('来源链接', style: Tga.h2),
              const SizedBox(height: 6),
              for (final String u in urls)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          u,
                          style: TextStyle(fontSize: 12, color: Tga.primary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      TgaIconButton(
                        icon: Icon(
                          Icons.copy_rounded,
                          size: 16,
                          color: Tga.textSub,
                        ),
                        tooltip: '复制链接',
                        onPressed: () => _copyUrl(u),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
