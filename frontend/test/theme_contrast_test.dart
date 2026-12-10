/// 深浅主题文字对比度回归测试。
/// 锁定「次要文字在深浅主题下均可读」，防止再次出现深色模式文字发暗不可见。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tangram/design/dsh_tokens.dart';
import 'package:tangram/design/tga_design.dart';
import 'package:tangram/flai/core/theme/tangram_palette.dart';

double _luminance(Color c) {
  // Flutter 3.27+ 的 Color.r/g/b 已是 0..1 的 double；兼容旧版 0..255。
  double norm(num v) => v > 1 ? v / 255 : v.toDouble();
  double f(num v) {
    final double s = norm(v);
    if (s <= 0.03928) return s / 12.92;
    final double t = (s + 0.055) / 1.055;
    return t * t * t;
  }

  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

double contrast(Color fg, Color bg) {
  final double a = _luminance(fg);
  final double b = _luminance(bg);
  final double hi = a > b ? a : b;
  final double lo = a > b ? b : a;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('浅色主题文字对比度（WCAG AA ≥ 4.5:1）', () {
    test('正文 textPrimary on surface', () {
      expect(
        contrast(TangramColors.textPrimary, TangramColors.surface),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('次要 textMuted on surface（曾为 2.97:1）', () {
      expect(
        contrast(TangramColors.textMuted, TangramColors.surface),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('深色主题文字对比度（WCAG AA ≥ 4.5:1）', () {
    test('正文 textPrimary on background', () {
      expect(
        contrast(TangramColorsDark.textPrimary, TangramColorsDark.background),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('次要 textMuted on background（曾为 5.02:1，容器上仅 3.66:1）', () {
      expect(
        contrast(TangramColorsDark.textMuted, TangramColorsDark.background),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(TangramColorsDark.textMuted, TangramColorsDark.surfaceHigh),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('思考正文 textPrimary on 思考块容器 surfaceHigh', () {
      expect(
        contrast(TangramColorsDark.textPrimary, TangramColorsDark.surfaceHigh),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('Tga 设计系统：搜索状态条详情文字对比度（WCAG AA ≥ 4.5:1）', () {
    test('深色 textSub on card（曾用 textDim 仅 2.71:1）', () {
      expect(
        contrast(TgaTokens.dark.textSub, TgaTokens.dark.card),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('浅色 textSub on card', () {
      expect(
        contrast(TgaTokens.light.textSub, TgaTokens.light.card),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  // Muse 基准改为「浅色近黑 #111111 / 深色纯白」+ 灰阶层级，
  // 主文字必须保持高对比；次要层级对比度仍按 WCAG AA 校验。
  group('深浅模式文字颜色：深色亮字、浅色深字', () {
    test('Flai 调色板文本令牌', () {
      expect(TangramColors.textPrimary, const Color(0xFF111112));
      expect(
        contrast(TangramColors.textSecondary, TangramColors.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(TangramColors.textMuted, TangramColors.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(TangramColors.textCaption, TangramColors.surface),
        greaterThanOrEqualTo(4.5),
      );
      expect(TangramColorsDark.textPrimary, const Color(0xFFFFFFFF));
      expect(
        contrast(TangramColorsDark.textSecondary, TangramColorsDark.background),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(TangramColorsDark.textMuted, TangramColorsDark.background),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(TangramColorsDark.textCaption, TangramColorsDark.background),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('Tga 设计系统文本令牌', () {
      expect(TgaTokens.light.text, const Color(0xFF111111));
      expect(
        contrast(TgaTokens.light.textSub, TgaTokens.light.card),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(TgaTokens.light.textDim, TgaTokens.light.card),
        greaterThanOrEqualTo(4.5),
      );
      expect(TgaTokens.dark.text, const Color(0xFFFFFFFF));
      expect(
        contrast(TgaTokens.dark.textSub, TgaTokens.dark.card),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(TgaTokens.dark.textDim, TgaTokens.dark.card),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('Dsh 调色板文本令牌', () {
      expect(DshPalette.light.labelPrimary, const Color(0xFF111112));
      expect(DshPalette.dark.labelPrimary, const Color(0xFFFFFFFF));
      for (final Color c in <Color>[
        DshPalette.light.labelSecondary,
        DshPalette.light.labelTertiary,
        DshPalette.light.labelCaption,
      ]) {
        expect(contrast(c, DshPalette.light.bgBase), greaterThanOrEqualTo(4.5));
      }
      // labelDimmed 只用于装饰性辅助信息（占位/禁用），按 3:1 校验。
      expect(
        contrast(DshPalette.light.labelDimmed, DshPalette.light.bgBase),
        greaterThanOrEqualTo(3.0),
      );
      for (final Color c in <Color>[
        DshPalette.dark.labelSecondary,
        DshPalette.dark.labelTertiary,
        DshPalette.dark.labelCaption,
      ]) {
        expect(contrast(c, DshPalette.dark.bgBase), greaterThanOrEqualTo(4.5));
      }
      expect(
        contrast(DshPalette.dark.labelDimmed, DshPalette.dark.bgBase),
        greaterThanOrEqualTo(3.0),
      );
    });
  });

  group('对话输入/输出区前景：深色亮字、浅色深字', () {
    test('浅色 chatText 为近黑且对比度达标', () {
      expect(DshPalette.light.chatText, const Color(0xFF111111));
      expect(
        contrast(DshPalette.light.chatText, DshPalette.light.bgModule),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(DshPalette.light.chatText, DshPalette.light.inputMajor),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('深色 chatText 为纯白且对比度达标', () {
      expect(DshPalette.dark.chatText, const Color(0xFFFFFFFF));
      expect(
        contrast(DshPalette.dark.chatText, DshPalette.dark.bgModule),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(DshPalette.dark.chatText, DshPalette.dark.bubble),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  group('开关滑块：白色圆圈在两种主题、两种状态下都可见', () {
    // 回归：设置抽屉开关曾用 inactiveTrackColor = labelDimmed（深色为纯白），
    // 配白色滑块变成「白轨白球」，关闭态圆圈完全看不见。改用中性灰轨道后，
    // 白球与轨道须有足够对比度（控件非文字，按 WCAG 图形 3:1 口径）。
    const Color thumb = Colors.white;
    test('浅色：关闭态白球 on switchTrackOff 达标', () {
      expect(
        contrast(thumb, DshPalette.light.switchTrackOff),
        greaterThanOrEqualTo(3.0),
      );
    });
    test('深色：关闭态白球 on switchTrackOff 达标（曾为白轨白球）', () {
      expect(
        contrast(thumb, DshPalette.dark.switchTrackOff),
        greaterThanOrEqualTo(3.0),
      );
    });
    test('两种主题：开启态白球 on 品牌蓝轨道达标', () {
      expect(
        contrast(thumb, DshPalette.light.business),
        greaterThanOrEqualTo(3.0),
      );
      expect(
        contrast(thumb, DshPalette.dark.business),
        greaterThanOrEqualTo(3.0),
      );
    });
    test('switchTrackOff 不再是纯白/纯黑文字色', () {
      expect(DshPalette.light.switchTrackOff, isNot(const Color(0xFF000000)));
      expect(DshPalette.dark.switchTrackOff, isNot(const Color(0xFFFFFFFF)));
    });
  });
}
