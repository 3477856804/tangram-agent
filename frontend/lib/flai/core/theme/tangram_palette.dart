import 'package:flutter/material.dart';

import '../../../design/dsh_tokens.dart';
import 'flai_colors.dart';
import 'flai_radius.dart';
import 'flai_spacing.dart';
import 'flai_theme.dart';

/// TGA的调色板。
///
/// 规范与 dsh（DeepSeek Harness）一致：**单色品牌**（近黑 / 近白）承载结构，
/// 蓝色只做强调（链接、选中、发送），状态色只表达状态。
/// 这里保留旧字段名（jade / violet / gold …），是为了让业务面板不必逐处改名，
/// 但它们现在都落在 dsh 的中性色阶上。
class TangramColors {
  TangramColors._();

  // 表面：DE 实测 Muse 浅色画布 #FFFCFCFC + 次级表面 #FFF1F4F7（§10.6）。
  static const Color background = Color(0xFFFCFCFC);
  static const Color backgroundAlt = Color(0xFFF1F4F7);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceHigh = Color(0xFFF2F2F7);
  static const Color surfaceRaised = Color(0xFFE5E5EA);

  // 文本：主文本 DE 实测 #FF111112（Muse 信息层级）。
  static const Color textPrimary = Color(0xFF111112);
  static const Color textSecondary = Color(0xFF4B5563);
  static const Color textMuted = Color(0xFF6B7280);
  static const Color textCaption = Color(0xFF6B7280);

  // 描边：iOS 系统灰阶。
  static const Color borderL1 = Color(0xFFF2F2F7);
  static const Color borderL2 = Color(0xFFE5E5EA);
  static const Color borderL3 = Color(0xFFD1D1D6);
  static const Color borderL4 = Color(0xFFC7C7CC);

  // 品牌 / 点缀：DE 实测语义强调蓝 #FF0064D4，只上主按钮、链接与选中态。
  static const Color brand = Color(0xFF0064D4);
  static const Color brandDimmed = Color(0xFFE6F2FF);
  static const Color onBrand = Color(0xFFFFFFFF);

  static const Color accent = Color(0xFF0064D4);
  static const Color accentSoft = Color(0xFFE6F2FF);

  // 旧字段：语义对齐
  static const Color ruiMu = Color(0xFF17181C);
  static const Color ruiMuLight = Color(0xFF5F6673);
  static const Color tanMu = Color(0xFFA0A5B2);
  static const Color jade = Color(0xFF0064D4);
  static const Color jadeDeep = Color(0xFF0040DC);
  static const Color gold = Color(0xFFB45309);
  static const Color goldLight = Color(0xFFFF9F0A);
  static const Color violet = Color(0xFFAF52DE);
  static const Color magenta = Color(0xFFFF3B30);

  // 状态（DE 实测语义色 §10.6：success #FF25B159 / warning #FFDBB257 / error #FFFF3040）
  static const Color success = Color(0xFF25B159);
  static const Color successSoft = Color(0xFFE8F8ED);
  static const Color warning = Color(0xFFDBB257);
  static const Color warningSoft = Color(0xFFFFF4E5);
  static const Color danger = Color(0xFFFF3040);
  static const Color dangerSoft = Color(0xFFFFECEB);
  static const Color idle = Color(0xFFC7C7CC);

  // 用户气泡（Muse 实测中性灰 #EEEFF0，§10.6）
  static const Color bubble = Color(0xFFEEEFF0);
}

/// 深色模式色板（极夜黑 / 深海盐蓝 / 柔光星蓝），与 DshPalette.dark 同源。
class TangramColorsDark {
  TangramColorsDark._();

  // Muse 深色：DE 实测画布 #FF050505 / 表面 #FF1C2B33（§10.6）。
  static const Color background = Color(0xFF050505);
  static const Color backgroundAlt = Color(0xFF1C2B33);
  static const Color surface = Color(0xFF1C2B33);
  static const Color surfaceHigh = Color(0xFF2D2E30);
  static const Color surfaceRaised = Color(0xFF3A3A3C);

  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFA1A1AA);
  static const Color textMuted = Color(0xFFA1A1AA);
  static const Color textCaption = Color(0xFFA1A1AA);

  static const Color borderL1 = Color(0xFF2C2C2E);
  static const Color borderL2 = Color(0xFF38383A);
  static const Color borderL3 = Color(0xFF48484A);
  static const Color borderL4 = Color(0xFF545458);

  static const Color brand = Color(0xFF007FFD);
  static const Color brandDimmed = Color(0xFF0B2A52);
  static const Color onBrand = Color(0xFFFFFFFF);

  static const Color accent = Color(0xFF007FFD);
  static const Color accentSoft = Color(0xFF0B2A52);

  static const Color ruiMu = Color(0xFFEDEFF5);
  static const Color ruiMuLight = Color(0xFFA1A1AA);
  static const Color tanMu = Color(0xFF8E8E93);
  static const Color jade = Color(0xFF6E9BFF);
  static const Color jadeDeep = Color(0xFF9CBDFF);
  static const Color gold = Color(0xFFFF9F0A);
  static const Color goldLight = Color(0xFFFFB84D);
  static const Color violet = Color(0xFFBF5AF2);
  static const Color magenta = Color(0xFFFF453A);

  // 状态（DE 实测深色 §10.6：success #FF00EA57 / warning #FFF0D18A / error #FFE7354A）
  static const Color success = Color(0xFF00EA57);
  static const Color successSoft = Color(0xFF12351F);
  static const Color warning = Color(0xFFF0D18A);
  static const Color warningSoft = Color(0xFF3A2A10);
  static const Color danger = Color(0xFFE7354A);
  static const Color dangerSoft = Color(0xFF3B1518);
  static const Color idle = Color(0xFF48484A);

  static const Color bubble = Color(0xFF2D2E30);
}

/// dsh 不用渐变做层级；这里保留类型，全部收敛成平色/单色。
class TangramGradients {
  TangramGradients._();

  static const LinearGradient backdrop = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
  );

  static const LinearGradient card = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
  );

  static const LinearGradient panel = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
  );

  static const LinearGradient brandMark = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFF0F1115), Color(0xFF353638)],
  );

  static const LinearGradient neural = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFF0F1115), Color(0xFF4176E6)],
  );

  static const LinearGradient accent = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: <Color>[Color(0xFF4176E6), Color(0xFF4176E6)],
  );

  static const LinearGradient rail = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFFF9FAFB), Color(0xFFF9FAFB)],
  );
}

class TangramSpacing {
  TangramSpacing._();

  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;

  static const EdgeInsets page = EdgeInsets.symmetric(
    horizontal: lg,
    vertical: xl,
  );
}

class TangramRadii {
  TangramRadii._();

  static const double xs = DshR.xs;
  static const double sm = DshR.sm;
  static const double tile = DshR.tile;
  static const double md = DshR.md;
  static const double lg = DshR.lg;
  static const double xl = DshR.xl;
  static const double panel = DshR.panel;
  static const double pill = 999;
}

class TangramTheme {
  TangramTheme._();

  /// dsh 配色映射到 FlaiColors（浅色）。
  static const FlaiColors flaiColors = FlaiColors(
    background: TangramColors.background,
    foreground: TangramColors.textPrimary,
    card: TangramColors.surface,
    cardForeground: TangramColors.textPrimary,
    popover: TangramColors.surface,
    popoverForeground: TangramColors.textPrimary,
    primary: TangramColors.brand,
    primaryForeground: TangramColors.onBrand,
    secondary: TangramColors.surfaceHigh,
    secondaryForeground: TangramColors.textPrimary,
    muted: TangramColors.surfaceHigh,
    mutedForeground: TangramColors.textMuted,
    accent: TangramColors.accentSoft,
    accentForeground: TangramColors.accent,
    destructive: TangramColors.danger,
    destructiveForeground: Colors.white,
    border: TangramColors.borderL3,
    input: TangramColors.borderL2,
    ring: TangramColors.accent,
    userBubble: TangramColors.bubble,
    userBubbleForeground: TangramColors.textPrimary,
    assistantBubble: Colors.transparent,
    assistantBubbleForeground: TangramColors.textPrimary,
  );

  /// 深色 FlaiColors（极夜黑 / 深海盐蓝 / 柔光星蓝）。
  static const FlaiColors flaiColorsDark = FlaiColors(
    background: TangramColorsDark.background,
    foreground: TangramColorsDark.textPrimary,
    card: TangramColorsDark.surface,
    cardForeground: TangramColorsDark.textPrimary,
    popover: TangramColorsDark.surface,
    popoverForeground: TangramColorsDark.textPrimary,
    primary: TangramColorsDark.brand,
    primaryForeground: TangramColorsDark.onBrand,
    secondary: TangramColorsDark.surfaceHigh,
    secondaryForeground: TangramColorsDark.textPrimary,
    muted: TangramColorsDark.surfaceHigh,
    mutedForeground: TangramColorsDark.textMuted,
    accent: TangramColorsDark.accentSoft,
    accentForeground: TangramColorsDark.accent,
    destructive: TangramColorsDark.danger,
    destructiveForeground: Colors.white,
    border: TangramColorsDark.borderL3,
    input: TangramColorsDark.borderL2,
    ring: TangramColorsDark.accent,
    userBubble: TangramColorsDark.bubble,
    userBubbleForeground: TangramColorsDark.textPrimary,
    assistantBubble: Colors.transparent,
    assistantBubbleForeground: TangramColorsDark.textPrimary,
  );

  /// Material 3 主题（浅色）。
  static ThemeData light() {
    final ColorScheme scheme =
        ColorScheme.fromSeed(
          seedColor: TangramColors.accent,
          brightness: Brightness.light,
        ).copyWith(
          primary: TangramColors.brand,
          onPrimary: TangramColors.onBrand,
          primaryContainer: TangramColors.brandDimmed,
          onPrimaryContainer: TangramColors.textPrimary,
          secondary: TangramColors.accent,
          onSecondary: Colors.white,
          secondaryContainer: TangramColors.accentSoft,
          onSecondaryContainer: const Color(0xFF0E3074),
          tertiary: TangramColors.accent,
          surface: TangramColors.surface,
          onSurface: TangramColors.textPrimary,
          onSurfaceVariant: TangramColors.textSecondary,
          outline: TangramColors.borderL4,
          outlineVariant: TangramColors.borderL2,
          error: TangramColors.danger,
          surfaceTint: Colors.transparent,
        );
    final ThemeData base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: TangramColors.background,
      splashFactory: InkSparkle.splashFactory,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: TangramColors.textPrimary,
        displayColor: TangramColors.textPrimary,
      ),
      iconTheme: const IconThemeData(
        color: TangramColors.textSecondary,
        size: 20,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: TangramColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      // 全局提示层：浮动圆角 SnackBar / Tooltip，替代默认的直角贴底条。
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: const Color(0xFF26313C),
        contentTextStyle: const TextStyle(
          color: Color(0xFFF1F5F9),
          fontSize: 13,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF26313C),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      // 页面转场统一为「轻微缩放淡入」，避免各平台默认动画风格割裂。
      // 只覆盖 Android；其余平台沿用框架默认转场，避免依赖平台专属类。
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
        },
      ),
      dividerTheme: const DividerThemeData(
        color: TangramColors.borderL2,
        thickness: 0.5,
        space: 0.5,
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: TangramColors.backgroundAlt,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: TangramColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: TangramColors.accent,
        selectionColor: TangramColors.accent.withValues(alpha: 0.24),
        selectionHandleColor: TangramColors.accent,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: false,
        border: InputBorder.none,
        hintStyle: TextStyle(color: TangramColors.textCaption),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) {
          return s.contains(WidgetState.selected) ? Colors.white : Colors.white;
        }),
        trackColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) {
          return s.contains(WidgetState.selected)
              ? TangramColors.accent
              : const Color(0xFFE1E5EE);
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }

  /// Material 3 主题（深色）：极夜黑打底、深海盐蓝承载卡片、柔光星蓝只做点缀。
  static ThemeData dark() {
    final ColorScheme scheme =
        ColorScheme.fromSeed(
          seedColor: TangramColorsDark.accent,
          brightness: Brightness.dark,
        ).copyWith(
          primary: TangramColorsDark.brand,
          onPrimary: TangramColorsDark.onBrand,
          primaryContainer: TangramColorsDark.brandDimmed,
          onPrimaryContainer: TangramColorsDark.textPrimary,
          secondary: TangramColorsDark.accent,
          onSecondary: TangramColorsDark.onBrand,
          secondaryContainer: TangramColorsDark.accentSoft,
          onSecondaryContainer: TangramColorsDark.textPrimary,
          tertiary: TangramColorsDark.accent,
          surface: TangramColorsDark.surface,
          onSurface: TangramColorsDark.textPrimary,
          onSurfaceVariant: TangramColorsDark.textSecondary,
          outline: TangramColorsDark.borderL4,
          outlineVariant: TangramColorsDark.borderL2,
          error: TangramColorsDark.danger,
          surfaceTint: Colors.transparent,
        );
    final ThemeData base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: TangramColorsDark.background,
      splashFactory: InkSparkle.splashFactory,
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: TangramColorsDark.textPrimary,
        displayColor: TangramColorsDark.textPrimary,
      ),
      iconTheme: const IconThemeData(
        color: TangramColorsDark.textSecondary,
        size: 20,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: TangramColorsDark.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      // 深色模式下提示条反转为浅底深字，保持至少 4.5:1 的对比度。
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: const Color(0xFF2A3040),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: const Color(0xFF2A3040),
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: ZoomPageTransitionsBuilder(),
        },
      ),
      dividerTheme: const DividerThemeData(
        color: TangramColorsDark.borderL2,
        thickness: 0.5,
        space: 0.5,
      ),
      drawerTheme: const DrawerThemeData(
        backgroundColor: TangramColorsDark.backgroundAlt,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: TangramColorsDark.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: TangramColorsDark.accent,
        selectionColor: Color(0x3D7BB5E3),
        selectionHandleColor: TangramColorsDark.accent,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: false,
        border: InputBorder.none,
        hintStyle: TextStyle(color: TangramColorsDark.textCaption),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) {
          return s.contains(WidgetState.selected)
              ? TangramColorsDark.onBrand
              : TangramColorsDark.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((Set<WidgetState> s) {
          return s.contains(WidgetState.selected)
              ? TangramColorsDark.accent
              : TangramColorsDark.borderL2;
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }

  static FlaiThemeData flaiTheme() => FlaiThemeData(
    colors: flaiColors,
    radius: const FlaiRadius(
      sm: TangramRadii.xs,
      md: TangramRadii.sm,
      lg: TangramRadii.lg,
      xl: TangramRadii.xl,
      full: TangramRadii.pill,
    ),
    spacing: const FlaiSpacing(
      xs: TangramSpacing.xs,
      sm: TangramSpacing.sm,
      md: TangramSpacing.md,
      lg: TangramSpacing.lg,
      xl: TangramSpacing.xl,
      xxl: TangramSpacing.xxl,
    ),
  );

  /// 深色 FlaiThemeData：app.dart 在深色 / 跟随系统命中暗色时注入。
  static FlaiThemeData flaiThemeDark() => FlaiThemeData(
    colors: flaiColorsDark,
    radius: const FlaiRadius(
      sm: TangramRadii.xs,
      md: TangramRadii.sm,
      lg: TangramRadii.lg,
      xl: TangramRadii.xl,
      full: TangramRadii.pill,
    ),
    spacing: const FlaiSpacing(
      xs: TangramSpacing.xs,
      sm: TangramSpacing.sm,
      md: TangramSpacing.md,
      lg: TangramSpacing.lg,
      xl: TangramSpacing.xl,
      xxl: TangramSpacing.xxl,
    ),
  );
}
