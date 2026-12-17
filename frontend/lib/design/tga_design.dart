import 'dart:math' as math;
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:tangram/design/tga_glass_controls.dart';

import 'dsh_motion.dart';
import 'dsh_tokens.dart';
import 'tga_glass.dart';

class TgaTokens {
  const TgaTokens({
    required this.bg,
    required this.bgSoft,
    required this.card,
    required this.cardAlt,
    required this.primary,
    required this.primaryDeep,
    required this.groupTitle,
    required this.onPrimary,
    required this.text,
    required this.textSub,
    required this.textDim,
    required this.divider,
    required this.border,
    required this.iconBlueBg,
    required this.iconBlue,
    required this.iconPurpleBg,
    required this.iconPurple,
    required this.iconCyanBg,
    required this.iconCyan,
    required this.iconGoldBg,
    required this.iconGold,
    required this.iconPinkBg,
    required this.iconPink,
    required this.iconGreenBg,
    required this.iconGreen,
    required this.iconRedBg,
    required this.iconRed,
    required this.green,
    required this.orange,
    required this.red,
    required this.cyan,
    required this.purple,
    required this.gold,
    required this.pink,
    required this.sphereNodes,
    required this.shadowBase,
    required this.shadowAlpha,
  });

  static const TgaTokens light = TgaTokens(
    // 玻璃化：顶层背景与卡片改为半透明，透出 TgaBackgroundLayer 光晕
    bg: Color(0xA6F4F8FF),
    bgSoft: Color(0x8AEEF2F8),
    card: Color(0x8CF4F8FF),
    cardAlt: Color(0x99EEF2F8),
    primary: Color(0xFF0064E0),
    primaryDeep: Color(0xFF0040DC),
    groupTitle: Color(0xFF111111),
    onPrimary: Color(0xFFFFFFFF),
    text: Color(0xFF111111),
    textSub: Color(0xFF4B5563),
    textDim: Color(0xFF6B7280),
    divider: Color(0xFFF2F2F7),
    border: Color(0xFFE5E5EA),
    iconBlueBg: Color(0xFFE6F2FF),
    iconBlue: Color(0xFF0064E0),
    iconPurpleBg: Color(0xFFF5E9FF),
    iconPurple: Color(0xFFAF52DE),
    iconCyanBg: Color(0xFFE3F7FA),
    iconCyan: Color(0xFF0A99B5),
    iconGoldBg: Color(0xFFFFF3DE),
    iconGold: Color(0xFFFF9F0A),
    iconPinkBg: Color(0xFFFFEAF3),
    iconPink: Color(0xFFFF2D55),
    iconGreenBg: Color(0xFFE8F8ED),
    iconGreen: Color(0xFF34C759),
    iconRedBg: Color(0xFFFFECEB),
    iconRed: Color(0xFFFF3B30),
    green: Color(0xFF34C759),
    orange: Color(0xFFFF9F0A),
    red: Color(0xFFFF3B30),
    cyan: Color(0xFF0A99B5),
    purple: Color(0xFFAF52DE),
    gold: Color(0xFFFF9F0A),
    pink: Color(0xFFFF2D55),
    sphereNodes: <Color>[
      Color(0xFF0064E0),
      Color(0xFFAF52DE),
      Color(0xFF0A99B5),
      Color(0xFFFF2D55),
      Color(0xFFFF9F0A),
    ],
    shadowBase: Color(0xFF000000),
    shadowAlpha: 0.08,
  );

  static const TgaTokens dark = TgaTokens(
    // 玻璃化：深色令牌同样半透明，透出光晕背景层；保持高不透明度确保白字可读
    bg: Color(0xB3070A0F),
    bgSoft: Color(0x99111823),
    card: Color(0x8C151C26),
    cardAlt: Color(0x991D2632),
    primary: Color(0xFF0082FB),
    primaryDeep: Color(0xFF6E9BFF),
    groupTitle: Color(0xFFFFFFFF),
    onPrimary: Color(0xFFFFFFFF),
    text: Color(0xFFFFFFFF),
    textSub: Color(0xFFA1A1AA),
    textDim: Color(0xFF8E8E93),
    divider: Color(0xFF2C2C2E),
    border: Color(0xFF38383A),
    iconBlueBg: Color(0xFF0B2A52),
    iconBlue: Color(0xFF6E9BFF),
    iconPurpleBg: Color(0xFF2C1D3D),
    iconPurple: Color(0xFFBF5AF2),
    iconCyanBg: Color(0xFF0E2F36),
    iconCyan: Color(0xFF5EE0E8),
    iconGoldBg: Color(0xFF3A2A10),
    iconGold: Color(0xFFFFB84D),
    iconPinkBg: Color(0xFF3A1F2B),
    iconPink: Color(0xFFFF7A9E),
    iconGreenBg: Color(0xFF12351F),
    iconGreen: Color(0xFF30D158),
    iconRedBg: Color(0xFF3B1518),
    iconRed: Color(0xFFFF6961),
    green: Color(0xFF30D158),
    orange: Color(0xFFFF9F0A),
    red: Color(0xFFFF453A),
    cyan: Color(0xFF5EE0E8),
    purple: Color(0xFFBF5AF2),
    gold: Color(0xFFFFB84D),
    pink: Color(0xFFFF7A9E),
    sphereNodes: <Color>[
      Color(0xFF6E9BFF),
      Color(0xFFBF5AF2),
      Color(0xFF5EE0E8),
      Color(0xFFFF7A9E),
      Color(0xFFFFB84D),
    ],
    shadowBase: Color(0xFF000000),
    shadowAlpha: 0.5,
  );

  final Color bg;
  final Color bgSoft;
  final Color card;
  final Color cardAlt;

  final Color primary;
  final Color primaryDeep;
  final Color groupTitle;

  final Color onPrimary;
  final Color text;
  final Color textSub;
  final Color textDim;
  final Color divider;

  final Color border;

  final Color iconBlueBg;
  final Color iconBlue;
  final Color iconPurpleBg;
  final Color iconPurple;
  final Color iconCyanBg;
  final Color iconCyan;
  final Color iconGoldBg;
  final Color iconGold;
  final Color iconPinkBg;
  final Color iconPink;
  final Color iconGreenBg;
  final Color iconGreen;
  final Color iconRedBg;
  final Color iconRed;

  final Color green;
  final Color orange;
  final Color red;
  final Color cyan;
  final Color purple;
  final Color gold;
  final Color pink;

  final List<Color> sphereNodes;

  final Color shadowBase;
  final double shadowAlpha;
}

class Tga {

  static TgaTokens _active = TgaTokens.light;

  static TgaTokens get tokens => _active;

  static void syncFrom(BuildContext context) {
    _active = Theme.of(context).brightness == Brightness.dark
        ? TgaTokens.dark
        : TgaTokens.light;
  }

  static Color get bg => _active.bg;
  static Color get bgSoft => _active.bgSoft;
  static Color get card => _active.card;
  static Color get cardAlt => _active.cardAlt;

  static Color get primary => _active.primary;
  static Color get primaryDeep => _active.primaryDeep;
  static Color get groupTitle => _active.groupTitle;
  static Color get onPrimary => _active.onPrimary;
  static Color get text => _active.text;
  static Color get textSub => _active.textSub;
  static Color get textDim => _active.textDim;
  static Color get divider => _active.divider;
  static Color get border => _active.border;

  static Color get iconBlueBg => _active.iconBlueBg;
  static Color get iconBlue => _active.iconBlue;
  static Color get iconPurpleBg => _active.iconPurpleBg;
  static Color get iconPurple => _active.iconPurple;
  static Color get iconCyanBg => _active.iconCyanBg;
  static Color get iconCyan => _active.iconCyan;
  static Color get iconGoldBg => _active.iconGoldBg;
  static Color get iconGold => _active.iconGold;
  static Color get iconPinkBg => _active.iconPinkBg;
  static Color get iconPink => _active.iconPink;
  static Color get iconGreenBg => _active.iconGreenBg;
  static Color get iconGreen => _active.iconGreen;
  static Color get iconRedBg => _active.iconRedBg;
  static Color get iconRed => _active.iconRed;

  static Color get green => _active.green;
  static Color get orange => _active.orange;
  static Color get red => _active.red;
  static Color get cyan => _active.cyan;
  static Color get purple => _active.purple;
  static Color get gold => _active.gold;
  static Color get pink => _active.pink;

  static List<Color> get sphereNodes => _active.sphereNodes;

  static const double rCard = 20;
  static const double rChip = 999;
  static const double pagePad = 18;

  static TextStyle get h1 => TextStyle(
    fontSize: 24,
    fontWeight: FontWeight.w700,
    color: text,
    height: 1.25,
  );
  static TextStyle get h2 => TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    color: text,
    height: 1.4,
  );
  static TextStyle get body => TextStyle(
    fontSize: 14,
    fontWeight: FontWeight.w500,
    color: text,
    height: 1.45,
  );
  static TextStyle get sub => TextStyle(
    fontSize: 12,
    fontWeight: FontWeight.w400,
    color: textSub,
    height: 1.45,
  );
  static TextStyle get caption => TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w400,
    color: textDim,
    height: 1.4,
  );

  static BoxShadow get softShadow => BoxShadow(
    color: _active.shadowBase.withValues(alpha: _active.shadowAlpha),
    blurRadius: 24,
    offset: const Offset(0, 6),
  );

  static List<BoxShadow> get cardShadow => <BoxShadow>[
    BoxShadow(
      color: _active.shadowBase.withValues(alpha: _active.shadowAlpha * 0.85),
      blurRadius: 20,
      offset: const Offset(0, 6),
    ),
    BoxShadow(
      color: _active.shadowBase.withValues(alpha: _active.shadowAlpha * 0.38),
      blurRadius: 6,
      offset: const Offset(0, 1),
    ),
  ];
}

class TgaPage extends StatelessWidget {
  const TgaPage({
    super.key,
    required this.title,
    required this.child,
    this.actions,
    this.bottom,
  });

  final String title;
  final Widget child;
  final List<Widget>? actions;
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    final DshPalette c = DshPalette.of(context);
    return Scaffold(
      // 高透玻璃主题：c.bgBase 现为 8% 冷白半透明，让 App 根部的
      // TgaBackgroundLayer 原样透出、只轻微提亮；保留极淡底避免路由切换
      // 时透出上一页。顶栏和卡片继续用同一套玻璃材质。
      backgroundColor: c.bgBase,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleSpacing: 20,
        flexibleSpace: const TgaGlassBarBackground(),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 26,
            height: 32 / 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
            color: Tga.text,
          ),
        ),
        actions: actions,
      ),
      bottomNavigationBar: bottom,

      body: SafeArea(
        child: DshFadeSlideIn(
          duration: DshMotion.normal,
          offsetY: 8,
          child: child,
        ),
      ),
    );
  }
}

class TgaGroupTitle extends StatelessWidget {
  const TgaGroupTitle(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
      child: Row(
        children: <Widget>[
          Text(
            text,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
              color: Tga.textDim,
            ),
          ),
          const Spacer(),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class TgaCard extends StatelessWidget {
  const TgaCard({super.key, required this.child, this.padding, this.onTap});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final BorderRadius radius = BorderRadius.circular(Tga.rCard);

    final bool alreadyGlass =
        context.findAncestorWidgetOfExactType<TgaLiquidGlass>() != null;
    final DshPalette c = DshPalette.of(context);
    final EdgeInsetsGeometry effectivePadding =
        padding ?? const EdgeInsets.all(16);
    final Widget content = SizedBox(
      width: double.infinity,
      child: child,
    );
    // 列表中的卡片也必须真实透出背景；只有已经位于玻璃容器内的嵌套卡片
    // 才不再重复 BackdropFilter，避免同一区域多层采样。
    final Widget inner = alreadyGlass
        ? Container(
            width: double.infinity,
            padding: effectivePadding,
            decoration: TgaGlass.surface(
              context: context,
              radius: Tga.rCard,
              opacity: isDark ? 0.035 : 0.10,
              borderColor: isDark ? null : c.borderL2,
            ),
            child: content,
          )
        : TgaLiquidGlass(
            radius: Tga.rCard,
            padding: effectivePadding,
            opacity: isDark
                ? TgaGlass.panelOpacityDark
                : TgaGlass.panelOpacityLight,
            borderColor: isDark ? null : c.borderL2,
            child: content,
          );
    if (onTap == null) return inner;
    return DshPressable(
      onTap: onTap,
      borderRadius: radius,
      haptic: true,
      splashColor: Tga.primary.withValues(alpha: 0.08),
      child: inner,
    );
  }
}

class TgaIconTile extends StatelessWidget {
  const TgaIconTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.iconBg,
    this.iconColor,
    this.trailing,
    this.onTap,
    this.showArrow = true,
    this.titleColor,
    this.subtitleStyle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final Color? iconBg;
  final Color? iconColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool showArrow;
  final Color? titleColor;
  final TextStyle? subtitleStyle;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    final Color bg = iconBg ?? Tga.iconBlueBg;
    final Color fg = iconColor ?? Tga.iconBlue;
    return DshPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      haptic: true,
      splashColor: fg.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: bg,
                shape: BoxShape.circle,
                border: Border.all(
                  color: fg.withValues(alpha: 0.14),
                  width: 0.6,
                ),
              ),
              child: Icon(icon, size: 16, color: fg),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    style: Tga.body.copyWith(fontSize: 13, color: titleColor),
                  ),
                  if (subtitle != null) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      style: subtitleStyle ?? Tga.sub.copyWith(fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null)
              trailing!
            else if (showArrow)
              Icon(Icons.chevron_right_rounded, size: 18, color: Tga.textDim),
          ],
        ),
      ),
    );
  }
}

class TgaTileDivider extends StatelessWidget {
  const TgaTileDivider({super.key});
  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    return Divider(height: 1, thickness: 1, color: Tga.divider, indent: 64);
  }
}

class TgaSegmented<T> extends StatelessWidget {
  const TgaSegmented({
    super.key,
    required this.items,
    required this.value,
    required this.labelOf,
    required this.onChanged,
    this.compact = false,
  });

  final List<T> items;
  final T value;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  /// 紧凑档：用于设置项右侧行内布局，pill 高度收敛到 40 档位。
  final bool compact;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final T item in items) ...<Widget>[
            Padding(
              padding: EdgeInsets.only(right: compact ? DshDs.gap4 : DshDs.gap8),
              child: _SegPill<T>(
                label: labelOf(item),
                selected: item == value,
                onTap: () => onChanged(item),
                compact: compact,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SegPill<T> extends StatelessWidget {
  const _SegPill({
    required this.label,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    return DshPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Tga.rChip),
      haptic: true,
      splashColor: Tga.primary.withValues(alpha: 0.12),
      child: AnimatedContainer(
        duration: DshMotion.fast,
        curve: DshMotion.standard,
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: DshDs.gap12, vertical: DshDs.gap8)
            : const EdgeInsets.symmetric(horizontal: DshDs.gap16, vertical: DshDs.gap8),
        decoration: BoxDecoration(
          color: selected ? Tga.primary : Tga.card,
          borderRadius: BorderRadius.circular(Tga.rChip),
          border: Border.all(
            color: selected ? Tga.primary : Tga.border,
            width: 0.8,
          ),
          boxShadow: selected ? Tga.cardShadow : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected ? Tga.onPrimary : Tga.textSub,
          ),
        ),
      ),
    );
  }
}

class TgaTag extends StatelessWidget {
  const TgaTag(this.label, {super.key, this.color, this.filled = false});

  final String label;
  final Color? color;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    final Color c = color ?? Tga.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      decoration: BoxDecoration(
        color: filled ? c : c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(7),
        border: filled
            ? null
            : Border.all(color: c.withValues(alpha: 0.16), width: 0.6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
          color: filled ? Tga.onPrimary : c,
        ),
      ),
    );
  }
}

class TgaStatCard extends StatelessWidget {
  const TgaStatCard({
    super.key,
    required this.value,
    required this.label,
    required this.color,
    this.icon,
  });

  final String value;
  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    return Expanded(
      child: TgaCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: <Color>[
                      color.withValues(alpha: 0.16),
                      color.withValues(alpha: 0.07),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: color.withValues(alpha: 0.14),
                    width: 0.6,
                  ),
                ),
                child: Icon(icon, size: 19, color: color),
              ),
              const SizedBox(width: 12),
            ],
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: color,
                    height: 1.1,

                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(label, style: Tga.caption),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class TgaEmpty extends StatelessWidget {
  const TgaEmpty(this.text, {super.key, this.icon = Icons.inbox_outlined});
  final String text;
  final IconData icon;
  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 34, horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[

            Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                color: Tga.cardAlt,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Tga.divider.withValues(alpha: 0.7),
                  width: 0.6,
                ),
                boxShadow: Tga.cardShadow,
              ),
              child: Icon(icon, size: 28, color: Tga.textDim),
            ),
            const SizedBox(height: 14),
            Text(text, style: Tga.sub, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

class TgaButton extends StatelessWidget {
  const TgaButton({
    super.key,
    required this.label,
    required this.onTap,
    this.color,
    this.filled = true,
    this.compact = true,
    this.icon,
  });

  final String label;
  final VoidCallback onTap;
  final Color? color;
  final bool filled;
  final bool compact;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    final Color c = color ?? Tga.primary;
    final Color fg = filled ? Tga.onPrimary : c;
    final Widget content = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (icon != null) ...<Widget>[
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 4),
        ],
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
      ],
    );
    return DshPressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Tga.rChip),
      haptic: true,
      splashColor: fg.withValues(alpha: 0.18),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 14 : 18,
          vertical: compact ? 8 : 11,
        ),
        decoration: BoxDecoration(
          color: filled ? c : c.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(Tga.rChip),
          border: filled ? null : Border.all(color: c.withValues(alpha: 0.32)),
          boxShadow: filled
              ? <BoxShadow>[
                  BoxShadow(
                    color: c.withValues(alpha: 0.20),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: content,
      ),
    );
  }
}

class TgaSearchField extends StatefulWidget {
  const TgaSearchField({
    super.key,
    required this.hint,
    this.onChanged,
    this.controller,
  });
  final String hint;
  final ValueChanged<String>? onChanged;
  final TextEditingController? controller;

  @override
  State<TgaSearchField> createState() => _TgaSearchFieldState();
}

class _TgaSearchFieldState extends State<TgaSearchField> {
  final FocusNode _focusNode = FocusNode();
  TextEditingController? _ownController;
  bool _focused = false;
  bool _hasText = false;

  TextEditingController get _controller =>
      widget.controller ?? (_ownController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
    _controller.addListener(_onTextChange);
    _hasText = _controller.text.isNotEmpty;
  }

  void _onFocusChange() {
    final bool value = _focusNode.hasFocus;
    if (_focused != value) setState(() => _focused = value);
  }

  void _onTextChange() {
    final bool value = _controller.text.isNotEmpty;
    if (_hasText != value) setState(() => _hasText = value);
  }

  @override
  void didUpdateWidget(TgaSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onTextChange);
      _controller.addListener(_onTextChange);
      _hasText = _controller.text.isNotEmpty;
    }
  }

  void _clear() {
    _controller.clear();
    widget.onChanged?.call('');
    _focusNode.requestFocus();
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _controller.removeListener(_onTextChange);
    _ownController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    final bool reduced = DshMotion.reduced(context);
    return AnimatedContainer(
      duration: reduced ? Duration.zero : DshMotion.fast,
      curve: DshMotion.standard,
      height: 44,
      decoration: BoxDecoration(
        color: Tga.bgSoft,
        borderRadius: BorderRadius.circular(Tga.rChip),
        border: Border.all(
          color: _focused
              ? Tga.primary.withValues(alpha: 0.65)
              : Tga.border.withValues(alpha: 0.5),
          width: _focused ? 1.2 : 0.8,
        ),
        boxShadow: Tga.cardShadow,
      ),
      child: Row(
        children: <Widget>[
          const SizedBox(width: 12),
          Icon(
            Icons.search_rounded,
            size: 18,
            color: _focused ? Tga.primary : Tga.textDim,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TgaTextField(
              controller: _controller,
              focusNode: _focusNode,
              onChanged: widget.onChanged,
              style: TextStyle(fontSize: 13.5, color: Tga.text),
              decoration: InputDecoration(
                hintText: widget.hint,
                hintStyle: TextStyle(fontSize: 13, color: Tga.textDim),
                border: InputBorder.none,
                isCollapsed: true,
              ),
            ),
          ),
          if (_hasText)
            DshPressable(
              onTap: _clear,
              borderRadius: BorderRadius.circular(999),
              semanticsLabel: '清除输入',
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(Icons.close_rounded, size: 15, color: Tga.textDim),
              ),
            )
          else
            const SizedBox(width: 6),
          const SizedBox(width: 6),
        ],
      ),
    );
  }
}

List<Offset> fibonacciSphere(int count, double radius) {
  final List<Offset> pts = <Offset>[];
  final double golden = math.pi * (3 - math.sqrt(5));
  for (int i = 0; i < count; i++) {
    final double y = 1 - (i / (count - 1)) * 2;
    final double r = math.sqrt(math.max(0, 1 - y * y));
    final double theta = golden * i;
    pts.add(Offset(math.cos(theta) * r, y));
  }
  return pts;
}

class TgaSwitch extends StatelessWidget {
  const TgaSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor,
    this.activeThumbColor,
    this.activeTrackColor,
    this.inactiveThumbColor,
    this.inactiveTrackColor,
    this.trackOutlineColor,
    this.materialTapTargetSize,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  final Color? activeColor;
  final Color? activeThumbColor;
  final Color? activeTrackColor;
  final Color? inactiveThumbColor;
  final Color? inactiveTrackColor;
  final WidgetStateProperty<Color?>? trackOutlineColor;
  final MaterialTapTargetSize? materialTapTargetSize;

  @override
  Widget build(BuildContext context) {
    Tga.syncFrom(context);
    final bool isDark = Theme.of(context).brightness == Brightness.dark;

    return Transform.scale(
      scale: 1.23,
      alignment: Alignment.center,
      child: Switch(
        value: value,
        onChanged: onChanged,

        activeThumbColor: Colors.white,
        inactiveThumbColor: Colors.white,

        activeTrackColor: Tga.primary,
        inactiveTrackColor: isDark ? const Color(0xFF414A5E) : const Color(0xFF8A93A6),

        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}
