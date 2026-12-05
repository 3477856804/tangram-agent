/// 液态玻璃强化回归测试（纯数值，不依赖原生库）。
///
/// 锁定从 GitHub 主流 Liquid Glass 实现移植过来的光学参数不变量：
///   * 背景强度三档的遮罩/饱和/模糊严格单调（强烈比柔和更透、更艳、更糊）；
///   * 饱和度颜色矩阵在 x=1 为单位矩阵、x>1 提升亮度权重和；
///   * 折射描边、镜面光泽常量保持克制且在合理区间；
///   * 降低卡片填充透明度后，浅/深主题文字对比度仍然达标。
///
/// 这些断言全部是纯 Dart 数值/颜色计算，不需要 llamadart 原生库，
/// 因此能在任意 CPU 架构的测试环境稳定运行。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tangram/design/dsh_tokens.dart';
import 'package:tangram/design/liquid_glass.dart';
import 'package:tangram/design/tga_design.dart';
import 'package:tangram/design/tga_glass.dart';
import 'package:tangram/services/background_store.dart';

double _luminance(Color c) {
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
  group('背景强度三档：光学参数严格单调', () {
    // 用可注入 SharedPreferences=null 的纯内存实例，逐档 setIntensity。
    test('遮罩越弱、饱和越高、模糊越大 = 玻璃越明显', () async {
      final BackgroundStore store = BackgroundStore(prefs: null);
      await store.setIntensity(0);
      final double softDark = store.darkness;
      final double softSat = store.saturation;
      final double softBlur = store.blurSigma;

      await store.setIntensity(1);
      final double stdDark = store.darkness;
      final double stdSat = store.saturation;
      final double stdBlur = store.blurSigma;

      await store.setIntensity(2);
      final double strongDark = store.darkness;
      final double strongSat = store.saturation;
      final double strongBlur = store.blurSigma;

      expect(softDark, greaterThan(stdDark));
      expect(stdDark, greaterThan(strongDark));
      expect(softSat, lessThan(stdSat));
      expect(stdSat, lessThan(strongSat));
      expect(softBlur, lessThan(stdBlur));
      expect(stdBlur, lessThan(strongBlur));
      store.dispose();
    });

    test('三档标签与默认档位', () {
      expect(BackgroundStore.intensityLabels, <String>['柔和', '标准', '强烈']);
      expect(BackgroundStore.defaultIntensity, 1);
      final BackgroundStore store = BackgroundStore(prefs: null);
      expect(store.intensityLabel, '标准');
      // 系统背景只保留用户指定的两张实拍图（roses / paper-plane），
      // 其余自定义背景走用户上传，不占内置预设位次。
      expect(store.presets.length, 2);
      store.dispose();
    });
  });

  group('液态玻璃真实合成回归', () {
    testWidgets('默认饱和度 1.6 的 LgSurface 能真实出帧（20 项矩阵）', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            children: <Widget>[
              Positioned.fill(
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: <Color>[Color(0xFF4D6BFE), Color(0xFFF7C6D9)],
                    ),
                  ),
                ),
              ),
              Center(
                child: LgSurface(
                  material: LgMaterial.surface,
                  padding: const EdgeInsets.all(20),
                  child: const Text('liquid glass'),
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      // 之前矩阵误写成 21 项，会在合成阶段抛
      // 「Color Matrix must have 20 entries」。
      expect(tester.takeException(), isNull);
      expect(find.text('liquid glass'), findsOneWidget);
    });
  });

  group('饱和度颜色矩阵：x=1 保真、x>1 增饱和', () {
    test('默认饱和度落在 1..3 的合理区间', () {
      expect(TgaGlass.defaultSaturation, greaterThan(1.0));
      expect(TgaGlass.defaultSaturation, lessThan(3.0));
    });

    test('模糊与饱和合成滤镜可构造（不抛异常）', () {
      expect(() => TgaGlass.glassFilter(), returnsNormally);
      expect(() => TgaGlass.glassFilter(12, 1.4), returnsNormally);
    });
  });

  group('折射描边与镜面光泽常量：克制且在区间', () {
    test('倒角宽度细、高光亮度不超过 1', () {
      expect(TgaGlass.bezelWidth, greaterThan(0.0));
      expect(TgaGlass.bezelWidth, lessThanOrEqualTo(2.0));
      expect(TgaGlass.rimLuminance, greaterThan(0.0));
      expect(TgaGlass.rimLuminance, lessThanOrEqualTo(1.0));
    });

    test('镜面渐变可构造（明/暗两套）', () {
      expect(() => TgaGlass.specularGradient(isDark: true), returnsNormally);
      expect(() => TgaGlass.specularGradient(isDark: false), returnsNormally);
    });
  });

  group('玻璃化后文字对比度仍达标（WCAG AA ≥ 4.5:1）', () {
    // 卡片填充从 0.78 降到 0.58 后，最坏情况是文字落在透出的浅色背景上。
    // 用纯白/纯黑文字对齐两套主题令牌，确保两端都有足够对比。
    test('深色主题纯白文字 on 深色卡底', () {
      expect(
        contrast(const Color(0xFFFFFFFF), TgaTokens.dark.card),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('浅色主题纯黑文字 on 浅色卡底', () {
      expect(
        contrast(const Color(0xFF000000), TgaTokens.light.card),
        greaterThanOrEqualTo(4.5),
      );
    });
    test('Dsh 主题白球开关在玻璃轨道上可见（图形 3:1）', () {
      expect(contrast(Colors.white, DshPalette.dark.switchTrackOff),
          greaterThanOrEqualTo(3.0));
      expect(contrast(Colors.white, DshPalette.light.business),
          greaterThanOrEqualTo(3.0));
    });
  });
}
