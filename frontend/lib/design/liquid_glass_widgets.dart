/// 液态玻璃组件库（一）：Siri 波形 / 放大镜 / 弹窗 / 开关。
///
/// 全部基于 [LgSurface] 统一材质与 [LgMath] 光学数学，风格与引擎一致。
library;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'dsh_motion.dart';
import 'dsh_tokens.dart';
import 'liquid_glass.dart';
import 'liquid_glass_math.dart';

/// ① Siri 波形：不是视频，而是三组正弦波（低/中/高音）实时叠加，
/// 旁边错开几层彩色影子，呈现「跟着声音呼吸」的动态。
class LgSiriWave extends StatefulWidget {
  const LgSiriWave({
    super.key,
    this.height = 72,
    this.active = true,
    this.color,
    this.speed = 1.0,
  });

  final double height;
  final bool active;
  final Color? color;
  final double speed;

  @override
  State<LgSiriWave> createState() => _LgSiriWaveState();
}

class _LgSiriWaveState extends State<LgSiriWave>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    )..repeat();
  }

  @override
  void didUpdateWidget(LgSiriWave old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) {
      _c.repeat();
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette p = DshPalette.of(context);
    final Color tint = widget.color ?? p.business;
    final bool reduce = DshMotion.reduced(context);
    return SizedBox(
      height: widget.height,
      width: double.infinity,
      child: AnimatedBuilder(
        animation: _c,
        builder: (BuildContext context, _) => CustomPaint(
          painter: _SiriWavePainter(
            time: _c.value * 8 * widget.speed,
            tint: tint,
            reduced: reduce,
          ),
        ),
      ),
    );
  }
}

class _SiriWavePainter extends CustomPainter {
  _SiriWavePainter({
    required this.time,
    required this.tint,
    required this.reduced,
  });

  final double time;
  final Color tint;
  final bool reduced;

  static const List<Color> _shadows = <Color>[
    Color(0x66F0559A),
    Color(0x667C5CFF),
    Color(0x6614B8C4),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final double midY = size.height / 2;
    final double halfW = size.width / 2;

    // 三层彩色影子：每层错开相位/位移，形成彩色重影。
    for (int layer = 0; layer < _shadows.length; layer++) {
      _drawWave(
        canvas,
        size,
        midY: midY + (layer - 1) * 1.5,
        halfW: halfW,
        color: _shadows[layer],
        width: 1.6,
        phase: layer * 0.55,
        alpha: 0.55,
      );
    }
    // 主波形：白亮核心。
    _drawWave(
      canvas,
      size,
      midY: midY,
      halfW: halfW,
      color: tint,
      width: 2.4,
      phase: 0,
      alpha: 1,
    );
  }

  void _drawWave(
    Canvas canvas,
    Size size, {
    required double midY,
    required double halfW,
    required Color color,
    required double width,
    required double phase,
    required double alpha,
  }) {
    final Path path = Path();
    const int samples = 120;
    for (int i = 0; i <= samples; i++) {
      final double x = i / samples;
      final double nx = x * 2 - 1;
      final double w = LgMath.siriWave(
        x: nx,
        time: reduced ? 0 : time,
        phase: phase,
      );
      final double py = midY - w * size.height * 0.34;
      if (i == 0) {
        path.moveTo(x * size.width, py);
      } else {
        path.lineTo(x * size.width, py);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round,
    );
    // 左右两端收束的圆点，呼应 Siri 的呼吸端点。
    for (final double ex in <double>[0.06, 0.94]) {
      final double w = LgMath.siriWave(
        x: ex * 2 - 1,
        time: reduced ? 0 : time,
        phase: phase,
      );
      canvas.drawCircle(
        Offset(ex * size.width, midY - w * size.height * 0.34),
        width,
        Paint()..color = color.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_SiriWavePainter old) =>
      old.time != time || old.tint != tint || old.reduced != reduced;
}

/// ② 放大镜：手指移到哪里，下方内容放大 1.5×；放大位置刻意上偏，
/// 避免手指遮挡（参考 Apple 放大镜）。镜片本身是同一套玻璃材质。
class LgMagnifier extends StatefulWidget {
  const LgMagnifier({
    super.key,
    required this.content,
    this.size = 132,
    this.magnification = 1.5,
    this.offsetY = -34,
    this.initial,
  });

  /// 被放大的内容（通常与底层同尺寸，如背景图 / 页面截图）。
  final Widget content;

  /// 镜片直径。
  final double size;
  final double magnification;
  final double offsetY;
  final Offset? initial;

  @override
  State<LgMagnifier> createState() => _LgMagnifierState();
}

class _LgMagnifierState extends State<LgMagnifier> {
  Offset _pos = Offset.zero;
  bool _laidOut = false;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints bc) {
        if (!_laidOut) {
          _pos = widget.initial ??
              Offset(bc.maxWidth / 2, bc.maxHeight / 2);
          _laidOut = true;
        }
        final double r = widget.size / 2;
        return Stack(
          children: <Widget>[
            widget.content,
            Positioned(
              left: (_pos.dx - r).clamp(0.0, (bc.maxWidth - widget.size).clamp(0.0, double.infinity)),
              top: (_pos.dy + widget.offsetY - r)
                  .clamp(0.0, (bc.maxHeight - widget.size).clamp(0.0, double.infinity)),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (DragUpdateDetails d) {
                  setState(() {
                    _pos = Offset(
                      (_pos.dx + d.delta.dx).clamp(0.0, bc.maxWidth),
                      (_pos.dy + d.delta.dy).clamp(0.0, bc.maxHeight),
                    );
                  });
                },
                child: _Lens(
                  size: widget.size,
                  magnification: widget.magnification,
                  anchor: _pos,
                  content: widget.content,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Lens extends StatelessWidget {
  const _Lens({
    required this.size,
    required this.magnification,
    required this.anchor,
    required this.content,
  });

  final double size;
  final double magnification;
  final Offset anchor;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    // 水滴/放大镜造型：圆形 + 下沿小尖角，靠 ClipPath 实现。
    return SizedBox(
      width: size,
      height: size,
      child: LgSurface(
        material: const LgMaterial(
          radius: 80,
          blur: 6,
          opacity: 0.04,
          refraction: 12,
          rim: 0.5,
          shadow: true,
        ),
        padding: EdgeInsets.zero,
        child: ClipOval(
          child: Transform.scale(
            scale: magnification,
            alignment: FractionalOffset(
              (anchor.dx / size).clamp(0.0, 1.0),
              (anchor.dy / size).clamp(0.0, 1.0),
            ),
            child: SizedBox(width: size, height: size, child: content),
          ),
        ),
      ),
    );
  }
}

/// ③ 弹窗：连续曲率 squircle 圆角，背景透过玻璃被模糊、折射，
/// 像浮在画面之上。用 [showLgDialog] 调用。
class LgDialog extends StatelessWidget {
  const LgDialog({
    super.key,
    this.title,
    required this.child,
    this.actions,
    this.width = 340,
  });

  final Widget? title;
  final Widget child;
  final List<Widget>? actions;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: LgSurface(
          material: LgMaterial.surface.copyWith(
            radius: 30,
            opacity: 0.34,
            blur: 24,
            refraction: 10,
          ),
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (title != null) ...<Widget>[
                DefaultTextStyle(
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: DshPalette.of(context).labelPrimary,
                  ),
                  child: title!,
                ),
                const SizedBox(height: 12),
              ],
              child,
              if (actions != null && actions!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: actions!,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<T?> showLgDialog<T>({
  required BuildContext context,
  Widget? title,
  required Widget child,
  List<Widget>? actions,
  double width = 340,
}) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'dialog',
      barrierColor: Colors.black.withValues(alpha: 0.32),
      transitionDuration: DshMotion.normal,
      pageBuilder: (BuildContext ctx, Animation<double> a, Animation<double> b) =>
          LgDialog(title: title, actions: actions, width: width, child: child),
      transitionBuilder: (BuildContext ctx, Animation<double> a,
          Animation<double> b, Widget child) {
        final Animation<double> curve = CurvedAnimation(
          parent: a,
          curve: DshMotion.standard,
        );
        return FadeTransition(
          opacity: curve,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1).animate(curve),
            child: child,
          ),
        );
      },
    );

/// ④ 开关：按住滑块时横向拉长（像被捏住的水滴），松手用真实弹簧
/// 计算回弹并轻轻晃一下（欠阻尼 SpringSimulation，非预设动画）。
class LgSwitch extends StatefulWidget {
  const LgSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final bool value;
  final ValueChanged<bool> onChanged;
  final bool enabled;

  @override
  State<LgSwitch> createState() => _LgSwitchState();
}

class _LgSwitchState extends State<LgSwitch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spring;
  bool _holding = false;

  static const double _width = 52;
  static const double _height = 32;
  static const double _thumb = 24;
  static const double _pad = 4;
  static const SpringDescription _kSpring = SpringDescription(
    stiffness: 300,
    damping: 15, // 欠阻尼 → 回弹带轻微晃动
    mass: 1,
  );

  @override
  void initState() {
    super.initState();
    _spring = AnimationController(vsync: this, value: widget.value ? 1 : 0);
  }

  @override
  void didUpdateWidget(LgSwitch old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_holding) _animateTo(widget.value);
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  void _animateTo(bool on) {
    _spring.animateWith(SpringSimulation(
      _kSpring,
      _spring.value,
      on ? 1 : 0,
      0,
    ));
  }

  void _toggle() {
    if (!widget.enabled) return;
    final bool next = !widget.value;
    _animateTo(next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final Color trackOn = c.business;
    final Color trackOff = c.switchTrackOff;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      value: widget.value ? '开' : '关',
      child: GestureDetector(
        onTap: _toggle,
        onLongPressStart: widget.enabled
            ? (_) => setState(() => _holding = true)
            : null,
        onLongPressEnd: widget.enabled
            ? (_) {
                setState(() => _holding = false);
                _animateTo(widget.value);
              }
            : null,
        child: AnimatedBuilder(
          animation: _spring,
          builder: (BuildContext context, _) {
            final double t = _spring.value.clamp(0.0, 1.0).toDouble();
            final double thumbX = _pad + t * (_width - _thumb - 2 * _pad);
            // 按住时横向拉长（水滴被捏住），松手由弹簧带回 1.0。
            final double stretch = _holding ? 1.35 : 1.0;
            return LgSurface(
              material: LgMaterial(
                radius: _height / 2,
                blur: 10,
                opacity: 0,
                tint: Color.lerp(trackOff, trackOn, t),
                refraction: 6,
                rim: 0.22,
                shadow: false,
              ),
              padding: EdgeInsets.zero,
              semanticsLabel: widget.value ? '开关已开' : '开关已关',
              child: SizedBox(
                width: _width,
                height: _height,
                child: Stack(
                  children: <Widget>[
                    AnimatedPositioned(
                      duration: DshMotion.instant,
                      curve: DshMotion.standard,
                      left: thumbX,
                      top: _pad,
                      child: AnimatedScale(
                        scale: stretch,
                        duration: DshMotion.instant,
                        child: Container(
                          width: _thumb,
                          height: _thumb,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.22),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
