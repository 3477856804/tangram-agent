/// 液态玻璃组件库（二）：滑块 / 按钮组 / 底部标签栏 / 评分卡片。
///
/// 对应需求图片提示词：
///   * 图1/图5 底部居中浮动玻璃停靠栏，只放图标，悬停当前图标放大、
///     相邻跟随放大、上方显示名称，玻璃胶囊滑动 + 沿移动方向拉长 + 弹性回弹
///   * 图2 点击按钮原位放大为详情视图，关闭原路收回（[LgExpandCard]）
///   * 图3/图4 磨砂玻璃卡片 + Border Beam 边缘流光 + 光标径向光斑 +
///     边框局部提亮 + ≤4° 3D 倾斜 + 移出平滑复原（[LgHoverGlassCard]）
///   * 评分卡片：星星逐颗点亮 + 玻璃材质（[LgRatingCard]）
///
/// 全部基于 [LgSurface] / [LgMath]，零新增依赖。
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'dsh_motion.dart';
import 'dsh_tokens.dart';
import 'liquid_glass.dart';
import 'liquid_glass_math.dart';

/// ⑤ 滑块：玻璃旋钮把下方轨道折射进去（旋钮内可见轨道弯曲），
/// 松手用弹簧自然停稳。
class LgSlider extends StatefulWidget {
  const LgSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.activeColor,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final double min;
  final double max;
  final Color? activeColor;

  @override
  State<LgSlider> createState() => _LgSliderState();
}

class _LgSliderState extends State<LgSlider>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring;
  bool _dragging = false;

  static const SpringDescription _kSpring = SpringDescription(
    stiffness: 320,
    damping: 20,
    mass: 1,
  );

  @override
  void initState() {
    super.initState();
    _spring = AnimationController(vsync: this, value: _norm(widget.value));
  }

  double _norm(double v) =>
      ((v - widget.min) / (widget.max - widget.min)).clamp(0.0, 1.0).toDouble();

  @override
  void didUpdateWidget(LgSlider old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_dragging) {
      _spring.animateWith(SpringSimulation(
        _kSpring, _spring.value, _norm(widget.value), 0));
    }
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final Color active = widget.activeColor ?? c.business;
    const double h = 8;
    const double knob = 26;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints bc) {
        final double trackW = bc.maxWidth - knob;
        return AnimatedBuilder(
          animation: _spring,
          builder: (BuildContext context, _) {
            final double t = _spring.value.clamp(0.0, 1.0).toDouble();
            return SizedBox(
              height: knob + 8,
              width: double.infinity,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: <Widget>[
                  // 轨道（底层），旋钮玻璃会折射它。
                  Container(
                    height: h,
                    margin: const EdgeInsets.symmetric(horizontal: knob / 2),
                    decoration: BoxDecoration(
                      color: c.switchTrackOff.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(h / 2),
                    ),
                  ),
                  Container(
                    height: h,
                    width: math.max(0, trackW * t),
                    margin: const EdgeInsets.only(left: knob / 2),
                    decoration: BoxDecoration(
                      color: active,
                      borderRadius: BorderRadius.circular(h / 2),
                    ),
                  ),
                  Positioned(
                    left: trackW * t,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart: (_) => _dragging = true,
                      onPanUpdate: (DragUpdateDetails d) {
                        final double nt = ((_spring.value +
                                    d.delta.dx / trackW)
                                .clamp(0.0, 1.0))
                            .toDouble();
                        _spring.value = nt;
                        widget.onChanged(widget.min + nt * (widget.max - widget.min));
                      },
                      onPanEnd: (_) {
                        _dragging = false;
                        _spring.animateWith(SpringSimulation(
                          _kSpring, _spring.value, _spring.value, 0));
                      },
                      // 玻璃旋钮：LgSurface 的 blur 让下方轨道在旋钮内弯曲可见。
                      child: LgSurface(
                        material: const LgMaterial(
                          radius: 40,
                          blur: 5,
                          opacity: 0.22,
                          refraction: 8,
                          rim: 0.42,
                          shadow: true,
                        ),
                        padding: EdgeInsets.zero,
                        child: const SizedBox(width: knob, height: knob),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// ⑥ 按钮组：透明 / 表面 / 彩色三种玻璃按钮。按下那一刻，一团光跟着
/// 手指走（按在哪里哪里亮），模拟 iOS 按压反馈。
enum LgButtonStyle { clear, surface, colored }

class LgGlassButton extends StatefulWidget {
  const LgGlassButton({
    super.key,
    required this.label,
    this.icon,
    this.style = LgButtonStyle.surface,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final LgButtonStyle style;
  final VoidCallback? onTap;

  @override
  State<LgGlassButton> createState() => _LgGlassButtonState();
}

class _LgGlassButtonState extends State<LgGlassButton> {
  Offset _glow = const Offset(-1000, -1000);

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    LgMaterial material;
    Color fg;
    switch (widget.style) {
      case LgButtonStyle.clear:
        material = LgMaterial.clear.copyWith(radius: 16);
        fg = c.labelPrimary;
        break;
      case LgButtonStyle.colored:
        material = LgMaterial(
          radius: 16,
          opacity: 0,
          tint: c.business.withValues(alpha: 0.88),
          refraction: 7,
          rim: 0.30,
        );
        fg = c.labelOnPrimary;
        break;
      case LgButtonStyle.surface:
        material = LgMaterial.surface.copyWith(radius: 16);
        fg = c.labelPrimary;
        break;
    }

    return Listener(
      onPointerDown: (PointerDownEvent e) => setState(() => _glow = e.localPosition),
      onPointerMove: (PointerMoveEvent e) => setState(() => _glow = e.localPosition),
      child: LgSurface(
        material: material,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        onTap: widget.onTap,
        semanticsLabel: widget.label,
        child: Stack(
          children: <Widget>[
            // 跟随手指的按压光斑。
            Positioned.fill(
              child: IgnorePointer(
                child: CustomPaint(
                  painter: _PressGlowPainter(center: _glow, tint: fg),
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (widget.icon != null) ...<Widget>[
                  Icon(widget.icon, size: 17, color: fg),
                  const SizedBox(width: 7),
                ],
                Text(
                  widget.label,
                  style: TextStyle(
                    color: fg,
                    fontWeight: FontWeight.w600,
                    fontSize: 13.5,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PressGlowPainter extends CustomPainter {
  _PressGlowPainter({required this.center, required this.tint});

  final Offset center;
  final Color tint;

  @override
  void paint(Canvas canvas, Size size) {
    if (center.dx < 0) return;
    final double radius = math.max(size.width, size.height) * 0.7;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            tint.withValues(alpha: 0.22),
            tint.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  @override
  bool shouldRepaint(_PressGlowPainter old) => old.center != center;
}

/// ⑦ 底部标签栏：一块玻璃胶囊滑到当前项，胶囊里能看到图标被放大折射；
/// 按住胶囊可拖拽，松手吸附到最近标签（弹簧）；悬停当前项图标放大，
/// 相邻项跟随放大，上方显示名称。
class LgGlassDock extends StatefulWidget {
  const LgGlassDock({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
    this.height = 64,
  });

  final List<LgDockItem> items;
  final int selected;
  final ValueChanged<int> onSelected;
  final double height;

  @override
  State<LgGlassDock> createState() => _LgGlassDockState();
}

@immutable
class LgDockItem {
  const LgDockItem({
    required this.icon,
    required this.label,
    this.activeIcon,
  });

  final IconData icon;
  final IconData? activeIcon;
  final String label;
}

class _LgGlassDockState extends State<LgGlassDock>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring;
  int? _hovered;
  double? _dragX;

  static const SpringDescription _kSpring = SpringDescription(
    stiffness: 280,
    damping: 18,
    mass: 1,
  );

  @override
  void initState() {
    super.initState();
    _spring = AnimationController(vsync: this, value: widget.selected.toDouble());
  }

  @override
  void didUpdateWidget(LgGlassDock old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) _snapTo(widget.selected);
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  void _snapTo(int index) {
    _spring.animateWith(SpringSimulation(
      _kSpring, _spring.value, index.toDouble(), 0));
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final int n = widget.items.length;
    if (n == 0) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints bc) {
        final double slot = bc.maxWidth / n;
        return AnimatedBuilder(
          animation: _spring,
          builder: (BuildContext context, _) {
            final double current = _dragX ?? _spring.value;
            final int base = current.round().clamp(0, n - 1);
            // 胶囊沿移动方向拉长：位移偏离整数位越多，拉得越长。
            final double stretch = 1.0 +
                (current - base).abs().clamp(0.0, 1.0) * 0.22;
            return SizedBox(
              height: widget.height,
              width: double.infinity,
              child: Stack(
                alignment: Alignment.centerLeft,
                children: <Widget>[
                  // 玻璃胶囊底。
                  Positioned(
                    left: current * slot + slot * 0.06,
                    width: slot * 0.88 * stretch,
                    height: widget.height - 8,
                    child: LgSurface(
                      material: const LgMaterial(
                        radius: 40,
                        blur: 12,
                        opacity: 0.20,
                        refraction: 9,
                        rim: 0.40,
                      ),
                      padding: EdgeInsets.zero,
                      child: const SizedBox.expand(),
                    ),
                  ),
                  // 图标 + 名称行。
                  Row(
                    children: List<Widget>.generate(n, (int i) {
                      final LgDockItem item = widget.items[i];
                      final bool isCurrent = i == base;
                      final bool isHovered = i == _hovered;
                      final bool isNeighbor =
                          _hovered != null && (i - _hovered!).abs() == 1;
                      final double scale = isHovered
                          ? 1.28
                          : isNeighbor
                              ? 1.12
                              : isCurrent
                                  ? 1.08
                                  : 1.0;
                      return Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            _snapTo(i);
                            widget.onSelected(i);
                          },
                          child: MouseRegion(
                            onEnter: (_) => setState(() => _hovered = i),
                            onExit: (_) => setState(() => _hovered = null),
                            child: Stack(
                              alignment: Alignment.center,
                              clipBehavior: Clip.none,
                              children: <Widget>[
                                AnimatedScale(
                                  scale: DshMotion.reduced(context) ? 1 : scale,
                                  duration: DshMotion.fast,
                                  curve: DshMotion.standard,
                                  child: Icon(
                                    isCurrent && item.activeIcon != null
                                        ? item.activeIcon!
                                        : item.icon,
                                    size: 24,
                                    color: isCurrent
                                        ? c.business
                                        : c.labelSecondary,
                                  ),
                                ),
                                // 悬停时上方显示名称。
                                if (isHovered)
                                  Positioned(
                                    top: -26,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: c.bgLayer2.withValues(alpha: 0.92),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: c.borderL2.withValues(alpha: 0.6),
                                          width: 0.5,
                                        ),
                                      ),
                                      child: Text(
                                        item.label,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: c.labelPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                  // 拖拽吸附层：按住整条 dock 拖动胶囊，松手弹到最近项。
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onPanStart: (_) => _dragX = _spring.value,
                      onPanUpdate: (DragUpdateDetails d) {
                        setState(() {
                          _dragX = ((_dragX ?? 0) + d.delta.dx / slot)
                              .clamp(0.0, (n - 1).toDouble())
                              .toDouble();
                        });
                      },
                      onPanEnd: (_) {
                        final int snapped =
                            (_dragX ?? _spring.value).round().clamp(0, n - 1);
                        setState(() => _dragX = null);
                        _snapTo(snapped);
                        widget.onSelected(snapped);
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// ⑧-1 评分卡片：星星逐颗点亮 + 玻璃材质（风格与其他组件统一）。
class LgRatingCard extends StatefulWidget {
  const LgRatingCard({
    super.key,
    required this.title,
    this.maxStars = 5,
    this.initial = 0,
    this.onChanged,
  });

  final String title;
  final int maxStars;
  final int initial;
  final ValueChanged<int>? onChanged;

  @override
  State<LgRatingCard> createState() => _LgRatingCardState();
}

class _LgRatingCardState extends State<LgRatingCard> {
  late int _value;

  @override
  void initState() {
    super.initState();
    _value = widget.initial;
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return LgSurface(
      material: LgMaterial.surface.copyWith(radius: 20, opacity: 0.28),
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            widget.title,
            style: TextStyle(
              color: c.labelPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: List<Widget>.generate(widget.maxStars, (int i) {
              final bool lit = i < _value;
              return GestureDetector(
                onTap: () {
                  setState(() => _value = i + 1);
                  widget.onChanged?.call(_value);
                },
                child: AnimatedScale(
                  scale: lit ? 1.0 : 0.86,
                  duration: DshMotion.fast,
                  curve: DshMotion.standard,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Icon(
                      lit ? Icons.star_rounded : Icons.star_border_rounded,
                      size: 30,
                      color: lit ? const Color(0xFFFFC633) : c.labelDimmed,
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

/// ⑧-2 磨砂玻璃卡片 + Border Beam 边缘流光 + 光标径向光斑 +
/// 边框局部提亮 + ≤4° 3D 倾斜 + 移出平滑复原（图3/图4 提示词）。
class LgHoverGlassCard extends StatefulWidget {
  const LgHoverGlassCard({
    super.key,
    required this.child,
    this.beam = true,
    this.spot = true,
    this.tilt = true,
    this.maxTilt = 4.0,
    this.radius = 20,
    this.onTap,
  });

  final Widget child;
  final bool beam;
  final bool spot;
  final bool tilt;
  final double maxTilt;
  final double radius;
  final VoidCallback? onTap;

  @override
  State<LgHoverGlassCard> createState() => _LgHoverGlassCardState();
}

class _LgHoverGlassCardState extends State<LgHoverGlassCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _beam;
  Offset? _pointer;
  double _tx = 0;
  double _ty = 0;

  @override
  void initState() {
    super.initState();
    _beam = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
  }

  @override
  void dispose() {
    _beam.dispose();
    super.dispose();
  }

  void _onMove(PointerEvent e, Size size) {
    final double nx = (e.localPosition.dx / size.width) * 2 - 1;
    final double ny = (e.localPosition.dy / size.height) * 2 - 1;
    setState(() {
      _pointer = e.localPosition;
      _tx = LgMath.tiltDegrees(normalized: ny, maxDeg: widget.maxTilt);
      _ty = LgMath.tiltDegrees(normalized: -nx, maxDeg: widget.maxTilt);
    });
  }

  void _reset() => setState(() {
        _pointer = null;
        _tx = 0;
        _ty = 0;
      });

  @override
  Widget build(BuildContext context) {
    final bool reduce = DshMotion.reduced(context);
    final DshPalette c = DshPalette.of(context);

    Widget card = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints bc) => MouseRegion(
        onHover: (PointerEvent e) {
          if (!reduce && widget.tilt) _onMove(e, bc.biggest);
        },
        onExit: (_) => _reset(),
        child: Listener(
          onPointerMove: (PointerMoveEvent e) {
            if (!reduce && widget.tilt) _onMove(e, bc.biggest);
          },
          onPointerUp: (_) => _reset(),
          onPointerCancel: (_) => _reset(),
          child: LgSurface(
            material: LgMaterial.surface.copyWith(
              radius: widget.radius,
              opacity: 0.26,
              refraction: 8,
              rim: 0.22,
            ),
            padding: const EdgeInsets.all(16),
            onTap: widget.onTap,
            child: Stack(
              children: <Widget>[
                widget.child,
                // 光标径向光斑 + 边框局部提亮。
                if (widget.spot && _pointer != null && !reduce)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _SpotPainter(
                          center: _pointer!,
                          tint: c.business,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    // ≤maxTilt° 3D 倾斜，移出后 Tween 平滑复原。
    if (widget.tilt && !reduce) {
      card = AnimatedContainer(
        duration: DshMotion.normal,
        curve: DshMotion.standard,
        transform: Matrix4.identity()
          ..setEntry(3, 2, 0.001)
          ..rotateX(_tx * math.pi / 180)
          ..rotateY(_ty * math.pi / 180),
        child: card,
      );
    }

    // Border Beam：沿 squircle 边缘流动的渐变高光。
    if (widget.beam && !reduce) {
      card = Stack(
        children: <Widget>[
          card,
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _beam,
                builder: (BuildContext context, _) => CustomPaint(
                  painter: _BeamPainter(
                    progress: LgMath.beamProgress(
                      _beam.value * 3,
                      1 / 3,
                    ),
                    radius: widget.radius,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return card;
  }
}

/// 光标径向光斑：一团柔和渐变跟随光标，靠近光标的边框局部提亮。
class _SpotPainter extends CustomPainter {
  _SpotPainter({required this.center, required this.tint});

  final Offset center;
  final Color tint;

  @override
  void paint(Canvas canvas, Size size) {
    final double radius = math.max(size.width, size.height) * 0.55;
    // 径向光斑。
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = RadialGradient(
          colors: <Color>[
            tint.withValues(alpha: 0.18),
            tint.withValues(alpha: 0.0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
    // 边缘局部提亮：沿边框画一圈，用径向渐变让靠近光标处更亮。
    final Rect box = Rect.fromLTWH(0.8, 0.8, size.width - 1.6, size.height - 1.6);
    canvas.drawRRect(
      RRect.fromRectAndRadius(box, const Radius.circular(20)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = RadialGradient(
          colors: <Color>[
            Colors.white.withValues(alpha: 0.62),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: center, radius: radius)),
    );
  }

  @override
  bool shouldRepaint(_SpotPainter old) => old.center != center;
}

/// Border Beam：一段沿圆角矩形周界流动的亮线，模拟边缘流光。
class _BeamPainter extends CustomPainter {
  _BeamPainter({required this.progress, required this.radius});

  final double progress;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final Rect box = Rect.fromLTWH(1, 1, size.width - 2, size.height - 2);
    final RRect rrect = RRect.fromRectAndRadius(box, Radius.circular(radius));
    final Path path = Path()..addRRect(rrect);
    final double perimeter = 2 * (size.width + size.height);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..shader = const LinearGradient(
          colors: <Color>[
            Color(0x00FFFFFF),
            Color(0xB4FFFFFF),
            Color(0x00FFFFFF),
          ],
        ).createShader(box),
    );
    // 用 dash 偏移实现流光沿边跑动。
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = const Color(0xCCFFFFFF)
        ..shader = null,
    );
    // 用 strokeDashOffset 的等效：截取一小段圆弧亮点。
    final double t = progress * perimeter;
    final Offset p = _pointOnRRect(rrect, t);
    canvas.drawCircle(
      p,
      2.6,
      Paint()..color = Colors.white.withValues(alpha: 0.9),
    );
  }

  Offset _pointOnRRect(RRect r, double distance) {
    final double w = r.width, h = r.height;
    final double per = 2 * (w + h);
    double d = distance % per;
    if (d < w) return Offset(r.left + d, r.top);
    d -= w;
    if (d < h) return Offset(r.right, r.top + d);
    d -= h;
    if (d < w) return Offset(r.right - d, r.bottom);
    d -= w;
    return Offset(r.left, r.bottom - d);
  }

  @override
  bool shouldRepaint(_BeamPainter old) =>
      old.progress != progress || old.radius != radius;
}
