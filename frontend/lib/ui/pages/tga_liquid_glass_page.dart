/// 液态玻璃展厅：把统一玻璃引擎的 8 个组件集中呈现，交互对齐需求图片提示词。
///
/// 底部居中浮动玻璃停靠栏（[LgGlassDock]）切换演示；每个演示页都是真实可交互
/// 的组件，风格与全应用一致（同一套 [LgSurface] 五层光学）。
library;

import 'package:flutter/material.dart';

import '../../design/dsh_tokens.dart';
import '../../design/liquid_glass.dart';
import '../../design/liquid_glass_controls.dart';
import '../../design/liquid_glass_widgets.dart';
import '../../design/tga_design.dart';

class TgaLiquidGlassPage extends StatefulWidget {
  const TgaLiquidGlassPage({super.key});

  @override
  State<TgaLiquidGlassPage> createState() => _TgaLiquidGlassPageState();
}

class _TgaLiquidGlassPageState extends State<TgaLiquidGlassPage> {
  int _tab = 0;
  bool _switchOn = true;
  double _slider = 0.62;
  int _rating = 4;

  static const List<LgDockItem> _dock = <LgDockItem>[
    LgDockItem(icon: Icons.graphic_eq_rounded, label: 'Siri 波形'),
    LgDockItem(icon: Icons.search_rounded, label: '放大镜'),
    LgDockItem(icon: Icons.auto_awesome_rounded, label: '弹窗'),
    LgDockItem(icon: Icons.toggle_on_rounded, label: '开关'),
    LgDockItem(icon: Icons.linear_scale_rounded, label: '滑块'),
    LgDockItem(icon: Icons.touch_app_rounded, label: '按钮组'),
    LgDockItem(icon: Icons.dashboard_rounded, label: '标签栏'),
    LgDockItem(icon: Icons.star_rounded, label: '评分卡'),
  ];

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return TgaPage(
      title: '液态玻璃',
      bottom: _dockBar(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: <Widget>[
          _header(c),
          const SizedBox(height: 12),
          _buildDemo(),
        ],
      ),
    );
  }

  Widget _dockBar() => Padding(
        padding: EdgeInsets.fromLTRB(
          12,
          0,
          12,
          MediaQuery.paddingOf(context).bottom + 4,
        ),
        child: LgGlassDock(
          items: _dock,
          selected: _tab,
          onSelected: (int i) => setState(() => _tab = i),
        ),
      );

  Widget _header(DshPalette c) => LgSurface(
        material: LgMaterial.surface.copyWith(radius: 18, opacity: 0.24),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '统一液态玻璃引擎',
              style: TextStyle(
                color: c.labelPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '所有组件共享同一套五层光学：连续曲率形状 · 高斯模糊 · 边缘折射 · Fresnel 高光 · 悬浮阴影。',
              style: TextStyle(color: c.labelSecondary, fontSize: 12.5, height: 1.5),
            ),
          ],
        ),
      );

  Widget _buildDemo() {
    switch (_tab) {
      case 0:
        return _siriDemo();
      case 1:
        return _magnifierDemo();
      case 2:
        return _dialogDemo();
      case 3:
        return _switchDemo();
      case 4:
        return _sliderDemo();
      case 5:
        return _buttonsDemo();
      case 6:
        return _dockDemo();
      case 7:
      default:
        return _ratingDemo();
    }
  }

  Widget _card({required Widget child}) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: LgHoverGlassCard(child: child),
      );

  Widget _siriDemo() => _card(
        child: const Column(
          children: <Widget>[
            LgSiriWave(height: 96),
            SizedBox(height: 6),
            LgSiriWave(height: 64, color: Color(0xFF7C5CFF), speed: 1.4),
          ],
        ),
      );

  Widget _magnifierDemo() => SizedBox(
        height: 320,
        child: LgMagnifier(
          size: 140,
          content: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: <Color>[
                  Tga.primary.withValues(alpha: 0.35),
                  Tga.purple.withValues(alpha: 0.30),
                  Tga.cyan.withValues(alpha: 0.28),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: Text(
                '拖动镜片 · 内容放大 1.5×\n且刻意上偏不遮挡',
                textAlign: TextAlign.center,
                style: TextStyle(color: Tga.text, fontSize: 15, height: 1.6),
              ),
            ),
          ),
        ),
      );

  Widget _dialogDemo() => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '连续曲率圆角 + 折射背景',
              style: TextStyle(color: Tga.text, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            Wrap(
              children: <Widget>[
                LgGlassButton(
                  label: '打开弹窗',
                  icon: Icons.open_in_new_rounded,
                  onTap: () => showLgDialog<void>(
                    context: context,
                    title: const Text('液态玻璃弹窗'),
                    child: Text(
                      '背景透过玻璃被模糊、折射，弹窗像浮在画面之上。四角是连续曲率圆角，弧线与直边平滑过渡、没有折点。',
                      style: TextStyle(color: Tga.textSub, height: 1.6),
                    ),
                    actions: <Widget>[
                      LgGlassButton(
                        label: '关闭',
                        style: LgButtonStyle.clear,
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _switchDemo() => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '按住滑块横向拉长 · 松手弹簧回弹轻晃',
              style: TextStyle(color: Tga.text, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                LgSwitch(
                  value: _switchOn,
                  onChanged: (bool v) => setState(() => _switchOn = v),
                ),
                const SizedBox(width: 12),
                Text(
                  _switchOn ? '已开启' : '已关闭',
                  style: TextStyle(color: Tga.textSub),
                ),
              ],
            ),
          ],
        ),
      );

  Widget _sliderDemo() => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '玻璃旋钮折射下方轨道 · 松手弹簧停稳',
              style: TextStyle(color: Tga.text, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 18),
            LgSlider(
              value: _slider,
              min: 0,
              max: 1,
              onChanged: (double v) => setState(() => _slider = v),
            ),
            const SizedBox(height: 8),
            Text(
              '数值 ${(_slider * 100).round()}%',
              style: TextStyle(color: Tga.textSub, fontSize: 12),
            ),
          ],
        ),
      );

  Widget _buttonsDemo() => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '按下时一团光跟着手指走（按哪亮哪）',
              style: TextStyle(color: Tga.text, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            const Wrap(
              spacing: 10,
              runSpacing: 10,
              children: <Widget>[
                LgGlassButton(label: '透明', style: LgButtonStyle.clear),
                LgGlassButton(label: '表面', style: LgButtonStyle.surface),
                LgGlassButton(
                  label: '彩色',
                  icon: Icons.auto_awesome_rounded,
                  style: LgButtonStyle.colored,
                ),
              ],
            ),
          ],
        ),
      );

  Widget _dockDemo() => _card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              '底部玻璃胶囊滑动 · 悬停放大 · 拖拽吸附',
              style: TextStyle(color: Tga.text, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 72,
              child: LgGlassDock(
                items: const <LgDockItem>[
                  LgDockItem(icon: Icons.home_rounded, label: '首页'),
                  LgDockItem(icon: Icons.explore_rounded, label: '发现'),
                  LgDockItem(icon: Icons.bookmark_rounded, label: '收藏'),
                  LgDockItem(icon: Icons.person_rounded, label: '我的'),
                ],
                selected: _demoDock,
                onSelected: (int i) => setState(() => _demoDock = i),
              ),
            ),
          ],
        ),
      );

  int _demoDock = 0;

  Widget _ratingDemo() => Column(
        children: <Widget>[
          LgRatingCard(
            title: '为这次体验打分',
            initial: _rating,
            onChanged: (int v) => setState(() => _rating = v),
          ),
          const SizedBox(height: 14),
          // 图3/图4：Border Beam 边缘流光 + 磨砂玻璃 + 径向光斑 + 3D 倾斜。
          LgHoverGlassCard(
            onTap: () => showLgDialog<void>(
              context: context,
              title: const Text('原位放大详情'),
              child: Text(
                '点击卡片原位放大为详情视图，关闭时原路收回（缩放过渡，非跳转）。',
                style: TextStyle(color: Tga.textSub, height: 1.6),
              ),
              actions: <Widget>[
                LgGlassButton(
                  label: '关闭',
                  style: LgButtonStyle.clear,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '边缘流光 · 光标光斑 · ≤4° 倾斜',
                  style: TextStyle(color: Tga.text, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 8),
                Text(
                  '悬停时卡片内部跟随光标显示柔和光斑，靠近光标的边框局部提亮；卡片随光标轻微 3D 倾斜，移出后平滑复原。点按可放大详情。',
                  style: TextStyle(color: Tga.textSub, fontSize: 12.5, height: 1.6),
                ),
              ],
            ),
          ),
        ],
      );
}
