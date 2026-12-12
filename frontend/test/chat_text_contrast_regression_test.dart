
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tangram/flai/components/message_bubble/message_bubble.dart';
import 'package:tangram/flai/core/theme/flai_theme.dart';

double luminance(Color c) => c.computeLuminance();

void main() {
  group('AI 对话正文前景色（深色白字 / 浅色黑字）', () {
    test('深色主题前景为浅色（近白），对照深色背景对比度 >= 4.5:1', () {
      final Color fg = chatForegroundColor(FlaiThemeData.dark());
      final Color bg = FlaiThemeData.dark().colors.background;
      final double cr = (luminance(fg) + 0.05) / (luminance(bg) + 0.05);
      expect(luminance(fg), greaterThan(0.5), reason: '深色模式正文应为浅色字');
      expect(cr, greaterThanOrEqualTo(4.5), reason: '深色正文与背景对比度不足');
    });

    test('浅色主题前景为深色（近黑），对照浅色背景对比度 >= 4.5:1', () {
      final Color fg = chatForegroundColor(FlaiThemeData.light());
      final Color bg = FlaiThemeData.light().colors.background;
      final double cr = (luminance(bg) + 0.05) / (luminance(fg) + 0.05);
      expect(luminance(fg), lessThan(0.5), reason: '浅色模式正文应为深色字');
      expect(cr, greaterThanOrEqualTo(4.5), reason: '浅色正文与背景对比度不足');
    });

    test('前景色由 FlaiTheme 决定，与 Material 亮度无关', () {

      final Color darkFg = chatForegroundColor(FlaiThemeData.dark());
      final Color lightFg = chatForegroundColor(FlaiThemeData.light());
      expect(darkFg, isNot(Colors.black));
      expect(lightFg, isNot(Colors.white));
      expect(luminance(darkFg), greaterThan(luminance(lightFg)));
    });
  });
}
