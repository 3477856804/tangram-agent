import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../design/dsh_motion.dart';
import '../../design/tga_glass.dart';
import '../../services/pet_store.dart';

/// 鹿灵桌宠：按项目鹿 logo 做的全局可拖动小助手。
///
/// 真实行为（不是装饰动画）：
///  * 拖动后把相对坐标落盘，下次启动仍在原位置；
///  * 单击醒来并吹一条对应真实能力的提示气泡；
///  * 双击在「睡 / 醒」间切换，睡眠状态持久化；
///  * 长按打开菜单：唤回默认位置 / 隐藏桌宠 / 睡醒切换；
///  * 全部动效遵循系统「减少动态效果」，不做无限抖动。
class TgaDeerPet extends StatefulWidget {
  const TgaDeerPet({super.key, this.size = 82});

  final double size;

  @override
  State<TgaDeerPet> createState() => _TgaDeerPetState();
}

class _TgaDeerPetState extends State<TgaDeerPet> with TickerProviderStateMixin {
  late final AnimationController _idle;
  late final AnimationController _bounce;
  String _tip = '';
  bool _bubbleVisible = false;
  int _bubbleSeq = 0;
  Timer? _bubbleTimer;
  bool _dragging = false;
  Offset _drag = Offset.zero;
  double _dragX = 0;
  double _dragY = 0;

  @override
  void initState() {
    super.initState();
    _idle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );
    _bounce = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (DshMotion.reduced(context)) {
      if (_idle.isAnimating) _idle.stop();
    } else if (!_idle.isAnimating) {
      _idle.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _bubbleTimer?.cancel();
    _idle.dispose();
    _bounce.dispose();
    super.dispose();
  }

  void _poke(PetStore store) {
    final String tip = store.poke();
    HapticFeedback.selectionClick();
    _bounce.forward(from: 0);
    final int seq = ++_bubbleSeq;
    setState(() {
      _tip = tip;
      _bubbleVisible = true;
    });
    // 气泡 6 秒后自动收起；再次点击会重新计时。
    _bubbleTimer?.cancel();
    _bubbleTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && _bubbleSeq == seq) {
        setState(() => _bubbleVisible = false);
      }
    });
  }

  void _toggleSleep(PetStore store) {
    final bool next = !store.sleeping;
    store.setSleeping(next);
    HapticFeedback.lightImpact();
    setState(() {
      _bubbleVisible = false;
    });
    if (!next) _bounce.forward(from: 0);
  }

  Future<void> _openMenu(PetStore store) async {
    HapticFeedback.mediumImpact();
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                leading: Icon(
                  store.sleeping
                      ? Icons.wb_sunny_outlined
                      : Icons.nightlight_round,
                ),
                title: Text(store.sleeping ? '叫醒鹿灵' : '让鹿灵睡一会'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _toggleSleep(store);
                },
              ),
              ListTile(
                leading: const Icon(Icons.my_location_rounded),
                title: const Text('回到默认位置'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await store.resetPosition();
                  if (mounted) setState(() {});
                },
              ),
              ListTile(
                leading: const Icon(Icons.visibility_off_outlined),
                title: const Text('暂时隐藏桌宠'),
                subtitle: const Text('可在 设置 → 鹿灵桌宠 重新打开'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  store.setEnabled(false);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final PetStore store;
    try {
      store = context.watch<PetStore>();
    } on ProviderNotFoundException {
      // 独立预览 / 旧路由没有注入桌宠状态：不渲染，也不抛错打断页面。
      return const SizedBox.shrink();
    }
    if (!store.enabled) return const SizedBox.shrink();

    final MediaQueryData media = MediaQuery.of(context);
    final double safeBottom = media.padding.bottom;
    final double safeTop = media.padding.top;
    final double size = widget.size;
    final double width = media.size.width;
    final double height = media.size.height;

    // 拖动中用局部偏移（不写盘），松手后换算成 0–1 相对坐标。
    final double baseX = store.x;
    final double baseY = store.y;
    final double left = ((_dragging ? _dragX : baseX) * (width - size))
        .clamp(4.0, math.max(4.0, width - size - 4))
        .toDouble();
    final double top = ((_dragging ? _dragY : baseY) * (height - size))
        .clamp(
          safeTop + 8,
          math.max(safeTop + 8, height - size - safeBottom - 8),
        )
        .toDouble();

    final bool reduce = DshMotion.reduced(context);
    final double bob = reduce
        ? 0
        : math.sin(_idle.value * math.pi) * (store.sleeping ? 1.0 : 3.0);
    final double tilt = reduce
        ? 0
        : math.sin(_idle.value * math.pi * 0.5) * 0.035;
    final double bounce = Curves.elasticOut.transform(_bounce.value);
    final double scale = store.sleeping
        ? 0.94
        : 1 + (_bounce.isAnimating ? (1 - _bounce.value) * 0.08 : 0);

    final Widget pet = AnimatedBuilder(
      animation: _bounce,
      builder: (BuildContext context, Widget? child) {
        return Transform.translate(
          offset: Offset(0, bob - bounce * 8),
          child: Transform.rotate(angle: tilt, child: child),
        );
      },
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[
            // 液态玻璃光晕：真实 BackdropFilter 玻璃，让鹿标像浮在桌面上的实体。
            Positioned.fill(
              child: Transform.scale(
                scale: 1.12,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const RadialGradient(
                      colors: <Color>[
                        Color(0x664D6BFE),
                        Color(0x114D6BFE),
                        Colors.transparent,
                      ],
                      stops: <double>[0.0, 0.55, 1.0],
                    ),
                  ),
                ),
              ),
            ),
            Transform.scale(
              scale: scale,
              child: Image.asset(
                // TGA 自有 3D 吉祥物（GLB 渲染头像），对齐品牌。
                'assets/brand/tga_mascot_avatar.webp',
                width: size,
                height: size,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                // 资源缺失时回退到矢量鹿角图标，绝不显示红叉。
                errorBuilder: (_, __, ___) => Icon(
                  Icons.pets_rounded,
                  size: size * 0.7,
                  color: const Color(0xFF4D6BFE),
                ),
              ),
            ),
            if (store.sleeping)
              Positioned(
                right: -2,
                top: -6,
                child: ExcludeSemantics(
                  child: _Zzz(animate: !reduce, color: const Color(0xFF8A97A8)),
                ),
              ),
          ],
        ),
      ),
    );

    return SizedBox.expand(
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned(
            left: left,
            top: top,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _poke(store),
              onDoubleTap: () => _toggleSleep(store),
              onLongPress: () => _openMenu(store),
              onPanStart: (_) {
                setState(() {
                  _dragging = true;
                  _drag = Offset(left, top);
                  _dragX = baseX;
                  _dragY = baseY;
                });
              },
              onPanUpdate: (DragUpdateDetails d) {
                setState(() {
                  _drag += d.delta;
                  _dragX = (_drag.dx / math.max(1, width - size))
                      .clamp(0.0, 1.0)
                      .toDouble();
                  _dragY = (_drag.dy / math.max(1, height - size))
                      .clamp(0.0, 1.0)
                      .toDouble();
                });
              },
              onPanEnd: (_) {
                setState(() => _dragging = false);
                store.setPosition(_dragX, _dragY);
              },
              child: Semantics(
                button: true,
                label: store.sleeping ? '鹿灵桌宠（睡眠中）' : '鹿灵桌宠',
                hint: '单击互动，双击睡觉，长按打开菜单，可拖动',
                child: SizedBox(width: size, height: size, child: pet),
              ),
            ),
          ),
          if (_bubbleVisible && _tip.isNotEmpty)
            _positionedBubble(
              petLeft: left,
              petTop: top,
              petSize: size,
              screenWidth: width,
              screenHeight: height,
              safeTop: safeTop,
            ),
        ],
      ),
    );
  }

  Widget _positionedBubble({
    required double petLeft,
    required double petTop,
    required double petSize,
    required double screenWidth,
    required double screenHeight,
    required double safeTop,
  }) {
    const double bubbleWidth = 228;
    const double margin = 12;
    final double idealLeft = petLeft + petSize / 2 - bubbleWidth / 2;
    final double left = idealLeft
        .clamp(margin, screenWidth - bubbleWidth - margin)
        .toDouble();
    final bool below = petTop < 120 + safeTop;
    final double top = below ? petTop + petSize + 8 : petTop - 92;
    return Positioned(
      left: left,
      top: top.clamp(safeTop + 4, screenHeight - 130).toDouble(),
      child: TweenAnimationBuilder<double>(
        key: ValueKey<String>(_tip),
        tween: Tween<double>(begin: 0, end: 1),
        duration: DshMotion.fast,
        curve: DshMotion.standard,
        builder: (BuildContext ctx, double t, Widget? child) {
          return Opacity(
            opacity: t,
            child: Transform.scale(
              scale: 0.92 + 0.08 * t,
              alignment: below ? Alignment.topCenter : Alignment.bottomCenter,
              child: child,
            ),
          );
        },
        child: GestureDetector(
          onTap: () => setState(() => _bubbleVisible = false),
          child: SizedBox(
            width: bubbleWidth,
            // 轻量玻璃气泡：复用统一外观层，省去独立光学引擎。
            child: Container(
              decoration: TgaGlass.surface(
                context: context,
                radius: 16,
                opacity: 0.82,
              ),
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
              child: Text(
                _tip,
                style: const TextStyle(
                  fontSize: 12.5,
                  height: 1.42,
                  color: Color(0xFF243044),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 睡眠时飘起的两只 z：轻量、一次性循环，且随「减少动态效果」静止。
class _Zzz extends StatefulWidget {
  const _Zzz({required this.animate, required this.color});
  final bool animate;
  final Color color;

  @override
  State<_Zzz> createState() => _ZzzState();
}

class _ZzzState extends State<_Zzz> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.animate) {
      if (!_c.isAnimating) _c.repeat();
    } else {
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
    return AnimatedBuilder(
      animation: _c,
      builder: (BuildContext context, Widget? child) {
        final double t = _c.value;
        return Opacity(
          opacity: 0.35 + 0.5 * math.sin(t * math.pi),
          child: Transform.translate(
            offset: Offset(2 + 3 * t, -4 * t),
            child: Text(
              'z',
              style: TextStyle(
                fontSize: 10 + 3 * t,
                fontWeight: FontWeight.w700,
                color: widget.color,
              ),
            ),
          ),
        );
      },
    );
  }
}
