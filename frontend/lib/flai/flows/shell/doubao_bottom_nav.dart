import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../design/dsh_motion.dart';
import '../../../design/dsh_tokens.dart';
import '../../../design/muse_ia.dart';
import '../../../design/tga_glass.dart';

class TgaDoubaoNav extends StatefulWidget {
  const TgaDoubaoNav({
    super.key,
    required this.selectedKey,
    required this.onSelect,
  });

  final String selectedKey;

  final ValueChanged<String> onSelect;

  static List<({String key, String label, IconData icon})> get tabs => kMuseTabs
      .map((MuseTab t) => (key: t.key, label: t.label, icon: t.outlineIcon))
      .toList(growable: false);

  @override
  State<TgaDoubaoNav> createState() => _TgaDoubaoNavState();
}

class _TgaDoubaoNavState extends State<TgaDoubaoNav>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  /// 滑块起点/终点（浮点 index）。当前位置由 _ctrl.value 派生，不再用字段
  /// + setState 每帧重建整棵树——那是「一点就卡」的根因。
  double _from = 0;
  double _to = 0;

  int _indexOf(String key) {
    final int i = kMuseTabs.indexWhere((MuseTab t) => t.key == key);
    return i < 0 ? 0 : i;
  }

  /// 当前滑块连续位置：easeOutBack 轻微回弹，灵动跟手且幅度可控。
  double get _pos {
    final double eased = Curves.easeOutBack.transform(_ctrl.value);
    return _from + (_to - _from) * eased;
  }

  @override
  void initState() {
    super.initState();
    final double initial = _indexOf(widget.selectedKey).toDouble();
    _from = initial;
    _to = initial;
    // 静止在终点（value=1），_pos 即 _to。不挂 addListener/setState。
    _ctrl = AnimationController(vsync: this, duration: DshMotion.fast, value: 1);
  }

  @override
  void didUpdateWidget(covariant TgaDoubaoNav oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedKey != widget.selectedKey) {
      _from = _pos;
      _to = _indexOf(widget.selectedKey).toDouble();
      if (DshMotion.reduced(context)) {
        _ctrl.value = 1;
      } else {
        _ctrl.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final bool isDark = c.isDark;
    final double bottomInset = MediaQuery.paddingOf(context).bottom;
    return Padding(
      // 左右间距与输入框一致（均为 8），让底部导航与上方输入栏等宽。
      padding: EdgeInsets.fromLTRB(
        DshSpace.x8,
        0,
        DshSpace.x8,
        bottomInset > 0 ? bottomInset * 0.3 : DshSpace.x6,
      ),
      // 玻璃外壳作为 child 只构建一次：动画每帧只重建下方的滑块与图标变换，
      // 不再逐帧重建 BackdropFilter（σ18 模糊 + 饱和滤镜），这是流畅的关键。
      child: TgaLiquidGlass(
        radius: 28,
        blurSigma: 18,
        saturation: 1.5,
        opacity: isDark
            ? TgaGlass.panelOpacityDark
            : TgaGlass.panelOpacityLight,
        borderColor: isDark ? null : c.borderL2,
        padding: const EdgeInsets.symmetric(horizontal: DshSpace.x8),
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (BuildContext context, Widget? _) {
            return LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final int count = kMuseTabs.length;
                // 滑块比单格左右各多 bleed；Row 同步内缩 bleed，保证滑块在首尾时
                // 图标恰好居中（图二/图三的边缘错位问题）。
                // 图一标准：5 格后单格更宽，滑块左右 bleed 放大到 10，让选中
                // 胶囊更饱满地托住图标，视觉重量与图一一致。
                const double bleed = 10;
                final double innerW = constraints.maxWidth - bleed * 2;
                final double slot = innerW / count;
                final double indicatorW = slot + bleed * 2;
                // left=i*slot 时滑块中心 = bleed+(i+0.5)*slot，与内缩后的图标中心
                // 完全重合；首尾滑块恰贴玻璃边缘。clamp 仅防回弹超调。
                final double left = (_pos * slot).clamp(
                  0.0,
                  constraints.maxWidth - indicatorW,
                );

                // 图一：滑块更高更饱满——容器 60、上下留 6、圆角 20。
                return SizedBox(
                  height: 60,
                  child: Stack(
                    children: <Widget>[
                      Positioned(
                        left: left,
                        top: 6,
                        bottom: 6,
                        width: indicatorW,
                        child: DecoratedBox(
                          decoration: TgaGlass.panel(context, radius: 20),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: bleed),
                        child: Row(
                          children: <Widget>[
                            for (int i = 0; i < count; i++)
                              Expanded(
                                // 每个图标独立绘制边界：滑块每帧位移时只重绘这
                                // 一格 Transform，不牵连相邻图标与玻璃外壳。
                                child: RepaintBoundary(
                                  child: _NavIcon(
                                    tab: kMuseTabs[i],
                                    selected:
                                        widget.selectedKey == kMuseTabs[i].key,
                                    distance: i - _pos,
                                    onTap: () =>
                                        widget.onSelect(kMuseTabs[i].key),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _NavIcon extends StatefulWidget {
  const _NavIcon({
    required this.tab,
    required this.selected,
    required this.distance,
    required this.onTap,
  });

  final MuseTab tab;
  final bool selected;

  /// 该图标相对滑块的位置（负数=在滑块左侧）。用于缩放与横向拉扯。
  final double distance;
  final VoidCallback onTap;

  @override
  State<_NavIcon> createState() => _NavIconState();
}

class _NavIconState extends State<_NavIcon> {
  bool _focused = false;

  void _activate() {
    HapticFeedback.selectionClick();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final MuseTab tab = widget.tab;
    final bool selected = widget.selected;
    final double distance = widget.distance;
    final DshPalette c = DshPalette.of(context);
    final double d = distance.abs();

    // 图一：图标已放大到 24，选中态放大 ~1.25 倍形成灵动对比，相邻快速衰减。
    final double scale = 1 + 0.25 * math.exp(-d * d / 0.5);
    // 横向拉扯：滑块附近的图标被带向滑块方向，经过时灵动跟手。
    final double dx = distance.clamp(-1.0, 1.0) * 7.0 * math.exp(-d * d / 1.2);

    final IconData icon = selected ? tab.filledIcon : tab.outlineIcon;
    final Color color = selected
        ? c.labelPrimary
        : c.labelPrimary.withValues(alpha: DshMuse.navUnselectedAlpha);

    // 无灰色按压背景、无点击缩放——只由玻璃滑块表现选中态，避免"两个滑块"。
    return Semantics(
      key: ValueKey<String>('bottom-nav-${tab.key}'),
      button: true,
      selected: selected,
      label: tab.label,
      child: FocusableActionDetector(
        onShowFocusHighlight: (bool visible) {
          if (_focused != visible) setState(() => _focused = visible);
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _activate,
          child: Center(
            child: AnimatedContainer(
              key: ValueKey<String>('bottom-nav-focus-${tab.key}'),
              width: 48,
              height: 44,
              duration: const Duration(milliseconds: 140),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                color: _focused
                    ? c.brandPrimary.withValues(alpha: 0.08)
                    : Colors.transparent,
                border: Border.all(
                  color: _focused
                      ? c.brandPrimary.withValues(alpha: 0.55)
                      : Colors.transparent,
                ),
              ),
              child: Transform.translate(
                offset: Offset(dx, 0),
                child: Transform.scale(
                  scale: scale,
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 160),
                    switchInCurve: Curves.easeOutCubic,
                    transitionBuilder: (Widget child, Animation<double> a) =>
                        ScaleTransition(scale: a, child: child),
                    child: Icon(
                      icon,
                      key: ValueKey<bool>(selected),
                      size: DshMuse.navGlyph,
                      color: color,
                    ),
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
