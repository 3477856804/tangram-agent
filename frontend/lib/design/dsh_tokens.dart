import 'package:flutter/material.dart';

class DshPalette {
  const DshPalette({
    required this.isDark,
    required this.labelPrimary,
    required this.labelSecondary,
    required this.labelTertiary,
    required this.labelCaption,
    required this.labelDimmed,
    required this.labelOnPrimary,
    required this.bgBase,
    required this.bgLayer1,
    required this.bgLayer2,
    required this.bgLayer3,
    required this.bgModule,
    required this.sidebar,
    required this.sidebarActive,
    required this.bubble,
    required this.inputMajor,
    required this.selector,
    required this.codeBlock,
    required this.menuFill,
    required this.borderL1,
    required this.borderL2,
    required this.borderL3,
    required this.borderL4,
    required this.brandPrimary,
    required this.brandDimmed,
    required this.business,
    required this.businessTertiary,
    required this.link,
    required this.hover,
    required this.pressed,
    required this.hoverSolid,
    required this.hoverDanger,
    required this.success,
    required this.successTertiary,
    required this.warn,
    required this.warnLabel,
    required this.warnTertiary,
    required this.error,
    required this.idle,
    required this.scrim,
    required this.kindSystem,
    required this.kindTools,
    required this.kindMessages,
  });

  final bool isDark;

  final Color labelPrimary;
  final Color labelSecondary;
  final Color labelTertiary;
  final Color labelCaption;
  final Color labelDimmed;
  final Color labelOnPrimary;

  final Color bgBase;
  final Color bgLayer1;
  final Color bgLayer2;
  final Color bgLayer3;
  final Color bgModule;
  final Color sidebar;
  final Color sidebarActive;
  final Color bubble;
  final Color inputMajor;
  final Color selector;
  final Color codeBlock;
  final Color menuFill;

  final Color borderL1;
  final Color borderL2;
  final Color borderL3;
  final Color borderL4;

  final Color brandPrimary;
  final Color brandDimmed;
  final Color business;
  final Color businessTertiary;
  final Color link;
  final Color hover;
  final Color pressed;
  final Color hoverSolid;
  final Color hoverDanger;

  final Color success;
  final Color successTertiary;
  final Color warn;
  final Color warnLabel;
  final Color warnTertiary;
  final Color error;
  final Color idle;
  final Color scrim;

  final Color kindSystem;
  final Color kindTools;
  final Color kindMessages;

  Color get chatText =>
      isDark ? const Color(0xFFFFFFFF) : const Color(0xFF111111);

  Color get switchTrackOff =>
      isDark ? const Color(0xFF414A5E) : const Color(0xFF8A93A6);

  static const DshPalette light = DshPalette(
    isDark: false,
    labelPrimary: Color(0xFF111112),
    labelSecondary: Color(0xFF4B5563),
    labelTertiary: Color(0xFF6B7280),
    labelCaption: Color(0xFF6B7280),
    labelDimmed: Color(0xFF8E8E93),
    labelOnPrimary: Color(0xFFFFFFFF),
    // 高透玻璃主题：全部改为低 alpha 冷白（与 TgaGlass.clearWhite 同色温），
    // 让底层 TgaBackgroundLayer 原样透出，只轻微提亮，杜绝奶白/发黄蒙层。
    bgBase: Color(0x14F4F8FF),
    bgLayer1: Color(0x10F4F8FF),
    bgLayer2: Color(0x0AF4F8FF),
    bgLayer3: Color(0x1CF4F8FF),
    bgModule: Color(0x14F4F8FF),
    sidebar: Color(0x12F4F8FF),
    sidebarActive: Color(0x26F4F8FF),

    bubble: Color(0x14F4F8FF),
    inputMajor: Color(0x0DF4F8FF),
    selector: Color(0x14F4F8FF),
    codeBlock: Color(0x14F4F8FF),
    menuFill: Color(0x12F4F8FF),
    borderL1: Color(0xFFF5F5F5),
    borderL2: Color(0xFFE5E5EA),
    borderL3: Color(0xFFD1D1D6),
    borderL4: Color(0xFFC7C7CC),
    brandPrimary: Color(0xFF0064D4),
    brandDimmed: Color(0xFFE6F2FF),
    business: Color(0xFF0064D4),
    businessTertiary: Color(0xFFE6F2FF),
    link: Color(0xFF0064D4),
    hover: Color(0x0A000000),
    pressed: Color(0x14000000),
    hoverSolid: Color(0xFFF2F2F7),
    hoverDanger: Color(0x14FF3B30),
    success: Color(0xFF25B159),
    successTertiary: Color(0xFFE8F8ED),
    warn: Color(0xFFDBB257),
    warnLabel: Color(0xFFB45309),
    warnTertiary: Color(0xFFFFF4E5),
    error: Color(0xFFFF3040),
    idle: Color(0xFFC7C7CC),
    scrim: Color(0x66000000),
    kindSystem: Color(0xFF8E8E93),
    kindTools: Color(0xFFAF52DE),
    kindMessages: Color(0xFF0064D4),
  );

  static const DshPalette dark = DshPalette(
    isDark: true,
    labelPrimary: Color(0xFFFFFFFF),
    labelSecondary: Color(0xFFA1A1AA),
    labelTertiary: Color(0xFF8E8E93),
    labelCaption: Color(0xFF8E8E93),
    labelDimmed: Color(0xFFA1A1AA),
    labelOnPrimary: Color(0xFFFFFFFF),
    bgBase: Color(0xFF070A0F),
    bgLayer1: Color(0xFF151C26),
    bgLayer2: Color(0xFF19212C),
    bgLayer3: Color(0xFF242E3B),
    bgModule: Color(0xFF18202B),
    sidebar: Color(0xFF0B1017),
    sidebarActive: Color(0xFF222D3A),
    bubble: Color(0xFF2D2E30),
    inputMajor: Color(0xFF1C1C1E),
    selector: Color(0xFF2C2C2E),
    codeBlock: Color(0xFF1C1C1E),
    menuFill: Color(0xFF2C2C2E),
    borderL1: Color(0xFF2C2C2E),
    borderL2: Color(0xFF38383A),
    borderL3: Color(0xFF48484A),
    borderL4: Color(0xFF545458),
    brandPrimary: Color(0xFF007FFD),
    brandDimmed: Color(0xFF0B2A52),
    business: Color(0xFF007FFD),
    businessTertiary: Color(0xFF0B2A52),
    link: Color(0xFF007FFD),
    hover: Color(0x14FFFFFF),
    pressed: Color(0x24FFFFFF),
    hoverSolid: Color(0xFF2C2C2E),
    hoverDanger: Color(0x26FF453A),
    success: Color(0xFF00EA57),
    successTertiary: Color(0xFF12351F),
    warn: Color(0xFFF0D18A),
    warnLabel: Color(0xFFFFB84D),
    warnTertiary: Color(0xFF3A2A10),
    error: Color(0xFFE7354A),
    idle: Color(0xFF48484A),
    scrim: Color(0x99000000),
    kindSystem: Color(0xFF8E8E93),
    kindTools: Color(0xFFBF5AF2),
    kindMessages: Color(0xFF6E9BFF),
  );

  static DshPalette of(BuildContext context) {
    final Brightness b = Theme.of(context).brightness;
    return b == Brightness.dark ? dark : light;
  }
}

class DshBrand {
  const DshBrand._();

  static const Color blueLight = Color(0xFF0082FB);
  static const Color blueMid = Color(0xFF0064E0);
  static const Color blueDeep = Color(0xFF0040DC);

  static const LinearGradient gradient = LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    stops: <double>[0.2548, 0.6971, 1.0],
    colors: <Color>[blueLight, blueMid, blueDeep],
  );
}

class DshType {
  const DshType._();

  static const TextStyle largeTitle1 = TextStyle(
    fontSize: 48,
    height: 52 / 48,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.72,
  );

  static const TextStyle largeTitle2 = TextStyle(
    fontSize: 40,
    height: 46 / 40,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.60,
  );

  static const TextStyle largeTitle3 = TextStyle(
    fontSize: 34,
    height: 40 / 34,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.51,
  );

  static const TextStyle title1 = TextStyle(
    fontSize: 30,
    height: 28 / 30,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.45,
  );
  static const TextStyle title2 = TextStyle(
    fontSize: 24,
    height: 29 / 24,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.36,
  );
  static const TextStyle title3 = TextStyle(
    fontSize: 20,
    height: 25 / 20,
    fontWeight: FontWeight.w500,
  );

  static const TextStyle body17 = TextStyle(
    fontSize: 17,
    height: 22 / 17,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.26,
  );

  static const TextStyle subheadline15 = TextStyle(
    fontSize: 15,
    height: 21 / 15,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.15,
  );

  static const TextStyle footnote13 = TextStyle(
    fontSize: 13,
    height: 18 / 13,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.13,
  );

  static const TextStyle caption12 = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.12,
  );

  static const TextStyle caption2 = TextStyle(
    fontSize: 11,
    height: 13 / 11,
    fontWeight: FontWeight.w400,
    letterSpacing: 0.11,
  );

  static const TextStyle citation8 = TextStyle(
    fontSize: 8,
    height: 10 / 8,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.08,
  );
  static const TextStyle link1 = TextStyle(
    fontSize: 13,
    height: 18 / 13,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.13,
  );
  static const TextStyle link2 = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.12,
  );

  static const TextStyle display34 = largeTitle1;
  static const TextStyle title28 = largeTitle3;
  static const TextStyle body15 = subheadline15;
  static const TextStyle xl24 = title2;
  static const TextStyle l20 = title3;
  static const TextStyle base16 = body17;
  static const TextStyle base16m = TextStyle(
    fontSize: 16,
    height: 24 / 16,
    fontWeight: FontWeight.w500,
  );
  static const TextStyle s14 = TextStyle(fontSize: 14, height: 22 / 14);
  static const TextStyle s14m = TextStyle(
    fontSize: 14,
    height: 22 / 14,
    fontWeight: FontWeight.w500,
  );
  static const TextStyle xs13 = footnote13;
  static const TextStyle xs13m = TextStyle(
    fontSize: 13,
    height: 18 / 13,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.13,
  );
  static const TextStyle xxs12 = caption12;
  static const TextStyle xxs12m = TextStyle(
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.12,
  );
  static const TextStyle xxxs11 = caption2;
  static const TextStyle xxxs11m = TextStyle(
    fontSize: 11,
    height: 13 / 11,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.11,
  );

  static const TextStyle body = body17;

  static const TextStyle row13 = footnote13;

  static const TextStyle mono22 = TextStyle(
    fontSize: 22,
    fontFamily: 'monospace',
  );
  static const TextStyle mono16m = TextStyle(
    fontSize: 16,
    fontWeight: FontWeight.w500,
    fontFamily: 'monospace',
  );
  static const TextStyle mono11 = TextStyle(
    fontSize: 11,
    height: 16 / 11,
    fontFamily: 'monospace',
  );
  static const TextStyle mono12 = TextStyle(
    fontSize: 12,
    height: 19 / 12,
    fontFamily: 'monospace',
  );
}

class DshR {
  const DshR._();

  static const double xs = 4;
  static const double sm = 8;
  static const double tile = 10;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double panel = 28;

  static const double auraSmall = 10;
  static const double auraLarge = 20;
  static const double auraElevated = 28;
  static const double auraCard = 22;
  static const double auraChip = 20;
  static const double auraPill = 500;
  static const double auraModal = 16;
  static const double auraBottomSheet = 16;
  static const double auraTooltip = 20;
  static const double auraToast = 20;
  static const double auraMedia = 16;
  static const double auraQuickAction = 16;
  static const double auraConversationStarter = 16;

  static const BorderRadius brXs = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius brSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius brMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius brLg = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius brXl = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius brPanel = BorderRadius.all(Radius.circular(panel));
  static const BorderRadius brFull = BorderRadius.all(Radius.circular(999));

  static const BorderRadius brAuraCard = BorderRadius.all(
    Radius.circular(auraCard),
  );
  static const BorderRadius brAuraChip = BorderRadius.all(
    Radius.circular(auraChip),
  );
  static const BorderRadius brAuraToast = BorderRadius.all(
    Radius.circular(auraToast),
  );
}

class DshSpace {
  const DshSpace._();

  static const double x2 = 2;
  static const double x4 = 4;
  static const double x6 = 6;
  static const double x8 = 8;
  static const double x10 = 10;
  static const double x12 = 12;
  static const double x14 = 14;
  static const double x16 = 16;
  static const double x20 = 20;
  static const double x24 = 24;
  static const double x32 = 32;
}

const double dshHairline = 0.5;

class DshComposerSpec {
  const DshComposerSpec._();

  static const double radius = 26;

  static const double borderWidth = dshHairline;

  static const double translateY = 0;

  static const double editorMinHeight = 28;

  static const double shadowBlur = 18;
  static const double shadowLift = 4;
  static const double shadowAlpha = 0.06;
}

BoxDecoration dshFlat(
  DshPalette c, {
  double radius = DshR.xl,
  Color? fill,
  Color? stroke,
}) {
  return BoxDecoration(
    color: fill ?? c.bgLayer2,
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: stroke ?? c.borderL4, width: dshHairline),
  );
}

List<BoxShadow> dshSoftShadow({
  double blur = 8,
  double lift = 3,
  double alpha = 0.03,
  Color? tint,
}) {
  return <BoxShadow>[
    BoxShadow(
      color: (tint ?? const Color(0xFF2C3E6B)).withValues(alpha: alpha),
      blurRadius: blur,
      offset: Offset(0, lift),
    ),
  ];
}

List<BoxShadow> dshLayeredShadow(
  DshPalette c, {
  double blur = 18,
  double lift = 4,
  double alpha = 0.06,
}) {
  final Color base = c.isDark
      ? const Color(0xFF000000)
      : const Color(0xFF2C3E6B);
  final double strength = c.isDark ? alpha * 3.0 : alpha;
  return <BoxShadow>[
    BoxShadow(
      color: base.withValues(alpha: strength),
      blurRadius: blur,
      offset: Offset(0, lift),
    ),
    BoxShadow(
      color: base.withValues(alpha: strength * 0.42),
      blurRadius: blur * 0.42,
      offset: Offset(0, lift * 0.35),
    ),
  ];
}

class DshMuse {
  const DshMuse._();

  static const double btnSmallMin = 36;
  static const double btnSmallIcon = 16;
  static const double btnMediumMin = 40;
  static const double btnMediumIcon = 24;
  static const double btnLargeMin = 48;
  static const double btnLargeIcon = 24;

  static const double switchWidth = 64;
  static const double switchHeight = 28;
  static const double switchThumb = 24;
  static const double switchTrack = 39;

  // 图一标准：5 格底栏图标放大到 24（原 7 格时缩到 17 塞下）。
  static const double navGlyph = 24;
  static const double navSlotWidth = 64;
  static const double navRailWidth = 56;
  static const double navSlotHeight = 52;
  static const double navBadge = 10;
  static const double navUnselectedAlpha = 0.7;

  static const double iconXxTiny = 8;
  static const double iconXTiny = 12;
  static const double iconTiny = 16;
  static const double iconXSmall = 20;
  static const double iconSmall = 24;
  static const double iconSmallMedium = 28;
  static const double iconMedium = 32;
  static const double iconLarge = 48;
  static const double iconXLarge = 64;
  static const double iconIllustrationSmall = 44;
  static const double iconIllustration = 56;
  static const double iconEpic = 72;
  static const double iconHuge = 796;

  static const double cardPaddingMedium = 16;
  static const double cardPaddingLarge = 20;
  static const double toastMinHeight = 56;
  static const double toastPaddingH = 12;
  static const double toastPaddingV = 8;
}

/// 统一设计系统刻度（Design System Scale）。
///
/// 约束：
/// - 尺寸收敛到 16 / 24 / 32 / 40 四档，同类图标与头像共用同一容器尺寸；
/// - 间距为 4 或 8 的倍数，同级元素等距（组间松、组内紧）；
/// - 同心圆角：内圆角 = max(0, 外圆角 - 内边距)（等价于 外圆角 = 内圆角 + 内边距）；
/// - 文字无衬线（系统默认），数字启用等宽 tabular figures；
/// - 单一主色突出层级，其余为中性灰阶；层级靠结构与留白表达，不依赖渐变/玻璃/3D。
class DshDs {
  const DshDs._();

  // 尺寸档位
  static const double s16 = 16;
  static const double s24 = 24;
  static const double s32 = 32;
  static const double s40 = 40;

  // 图标容器比同级正文小一档：图标略小于文字
  static const double iconBox = s24;
  static const double iconGlyph = s16;
  static const double avatarBox = s32;
  static const double avatarGlyph = s24;

  // 间距档位（4 的倍数，主流 4/8）
  static const double gap4 = 4;
  static const double gap8 = 8;
  static const double gap12 = 12;
  static const double gap16 = 16;
  static const double gap24 = 24;
  static const double gap32 = 32;
  static const double gap40 = 40;

  // 组间（松）与组内（紧）：组间距约为行间距的 4 倍
  static const double groupGap = gap24;
  static const double rowGap = gap4;

  // 最小点击区域：≥ 44pt（同时满足 Android 48dp 建议）
  static const double minTap = s40;

  /// 同心圆角：内圆角 = max(0, 外圆角 - 内边距)。
  static double insetRadius(double outer, double padding) =>
      (outer - padding) > 0 ? outer - padding : 0.0;

  /// 把偏离规范的数值吸附到最近的间距档位。
  static double snap(double value) {
    const List<double> steps = <double>[4, 8, 12, 16, 24, 32, 40];
    double best = steps.first;
    for (final double s in steps) {
      if ((value - s).abs() < (value - best).abs()) best = s;
    }
    return best;
  }
}

/// 等宽数字：仅对数字启用 tabular figures，文字保持系统无衬线。
List<FontFeature> dshTabularFigures() => <FontFeature>[
      FontFeature.tabularFigures(),
    ];
