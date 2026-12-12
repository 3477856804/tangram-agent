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
  const TgaDeerPet({super.key, this.size = 82, this.navigatorKey});

  final double size;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<TgaDeerPet> createState() => _TgaDeerPetState();
}

class _TgaDeerPetState extends State<TgaDeerPet>
    with TickerProviderStateMixin {
  bool _menuOpen = false;
  late final AnimationController _bounce;
  // 待机呼吸：循环正弦微动，参考开源桌宠的 idle breathing（常驻、非逐帧重绘）。
  late final AnimationController _idle;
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
    _bounce = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
    );
    _idle = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );
    if (!DshMotion.reduced(context)) _idle.repeat();
  }

  @override
  void dispose() {
    _bubbleTimer?.cancel();
    _bounce.dispose();
    _idle.dispose();
    super.dispose();
  }

  void _poke(PetStore store) {
    final String tip = store.poke();
    HapticFeedback.selectionClick();
    if (!DshMotion.reduced(context)) _bounce.forward(from: 0);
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
    if (!next && !DshMotion.reduced(context)) _bounce.forward(from: 0);
  }

  Future<void> _openMenu(PetStore store) async {
    final BuildContext? sheetContext = widget.navigatorKey == null
        ? context
        : widget.navigatorKey!.currentState?.overlay?.context;
    if (_menuOpen || sheetContext == null) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _menuOpen = true;
      _bubbleVisible = false;
    });
    try {
      await showModalBottomSheet<void>(
        context: sheetContext,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (BuildContext ctx) {
          return SafeArea(
            child: ListView(
              shrinkWrap: true,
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
                  leading: const Icon(Icons.vertical_align_center_rounded),
                  title: const Text('停靠到最近的屏幕边缘'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    store.setPosition(store.x < 0.5 ? 0 : 1, store.y);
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
    } finally {
      if (mounted) setState(() => _menuOpen = false);
    }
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
    if (!store.enabled || _menuOpen) return const SizedBox.shrink();

    final MediaQueryData media = MediaQuery.of(context);
    final double safeBottom = math.max(
      media.padding.bottom,
      media.viewInsets.bottom,
    );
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
    final Widget pet = AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[_bounce, _idle]),
      builder: (BuildContext context, Widget? child) {
        final double hop = reduce ? 0 : math.sin(math.pi * _bounce.value);
        // 待机呼吸：±2.5% 缩放 + 2px 上下浮动，睡眠时幅度收敛但不完全静止。
        final double breath = reduce ? 0 : math.sin(_idle.value * math.pi * 2);
        final double amp = store.sleeping ? 0.4 : 1.0;
        return Transform.translate(
          offset: Offset(0, -9 * hop - 2 * breath * amp),
          child: Transform.rotate(
            angle: 0.07 * hop + 0.012 * breath * amp,
            child: Transform.scale(
              scale: (store.sleeping ? 0.94 : 1) +
                  0.06 * hop +
                  0.025 * breath * amp,
              child: child,
            ),
          ),
        );
      },
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: <Widget>[
            // 鹿标随点击轻跃，静态光晕与图像复用同一子树。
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
            Image.asset(
              'assets/brand/tga_mascot_fullbody.webp',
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
            if (store.sleeping)
              Positioned(
                right: -2,
                top: -6,
                child: const ExcludeSemantics(
                  child: Icon(
                    Icons.bedtime_rounded,
                    size: 16,
                    color: Color(0xFF7184B6),
                  ),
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
              onPanCancel: () => setState(() => _dragging = false),
              onPanEnd: (_) {
                setState(() => _dragging = false);
                store.setPosition(_dragX, _dragY);
              },
              child: Semantics(
                container: true,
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
              screenHeight: math.max(0, height - safeBottom),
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
    final double margin = math.min(12, screenWidth / 4);
    final double bubbleWidth = math.min(228, screenWidth - 2 * margin);
    final double idealLeft = petLeft + petSize / 2 - bubbleWidth / 2;
    final double left = idealLeft
        .clamp(margin, math.max(margin, screenWidth - bubbleWidth - margin))
        .toDouble();
    final double topLimit = safeTop + 4;
    final double above = petTop - 8 - topLimit;
    final double belowStart = petTop + petSize + 8;
    final double belowSpace = screenHeight - belowStart - 4;
    final bool below = above < 92 && belowSpace > above;
    final double available = below ? belowSpace : above;
    if (available < 32 || bubbleWidth < 40) return const SizedBox.shrink();
    final ColorScheme colors = Theme.of(context).colorScheme;
    return Positioned(
      left: left,
      top: below ? belowStart : null,
      bottom: below ? null : MediaQuery.sizeOf(context).height - petTop + 8,
      child: TweenAnimationBuilder<double>(
        key: ValueKey<String>(_tip),
        tween: Tween<double>(begin: 0, end: 1),
        duration: DshMotion.reduced(context) ? Duration.zero : DshMotion.fast,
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
          child: ConstrainedBox(
            constraints: BoxConstraints.tightFor(width: bubbleWidth)
                .copyWith(maxHeight: available),
            child: Container(
              decoration: TgaGlass.surface(
                context: context,
                radius: 18,
                tint: colors.surface.withValues(alpha: 0.86),
              ),
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
              child: SingleChildScrollView(
                child: Text(
                  _tip,
                  style: Theme.of(context).textTheme.bodySmall!.copyWith(
                    fontSize: 12.5,
                    height: 1.42,
                    color: colors.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
