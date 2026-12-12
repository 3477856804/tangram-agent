
import 'dart:io';

void main() {
  int pass = 0;
  void ok(bool c, String m) {
    if (!c) throw StateError('FAIL: $m');
    pass++;
  }

  String stripComments(String src) =>
      src.split('\n').where((l) => !l.trimLeft().startsWith('//')).join('\n');

  final design = File('lib/design/tga_design.dart').readAsStringSync();
  final start = design.indexOf('class TgaCard');
  final end = design.indexOf('class TgaIconTile', start);
  if (start < 0 || end < 0) throw StateError('FAIL: 未定位到 TgaCard');
  final cardCode = stripComments(design.substring(start, end));
  ok(
    !cardCode.contains('BackdropFilter'),
    'TgaCard 不得含 BackdropFilter（离屏合成模糊→卡死）',
  );
  ok(!cardCode.contains('ImageFilter.compose'), 'TgaCard 不得含合成滤镜');
  ok(!cardCode.contains('CustomPaint'), 'TgaCard 不得含 CustomPainter 叠层');
  ok(
    cardCode.contains('decoration: BoxDecoration'),
    'TgaCard 使用轻量 BoxDecoration',
  );
  ok(cardCode.contains('boxShadow'), 'TgaCard 保留纵深阴影观感');

  final background = File(
    'lib/design/tga_background_layer.dart',
  ).readAsStringSync();
  final bgStart = background.indexOf('class TgaBackgroundLayer');
  final bgEnd = background.indexOf('class _AuraPainter', bgStart);
  if (bgStart < 0 || bgEnd < 0) {
    throw StateError('FAIL: 未定位到 TgaBackgroundLayer');
  }
  final backdrop = stripComments(background.substring(bgStart, bgEnd));
  ok(
    !backdrop.contains('ColorFiltered'),
    '全局背景层不得含常驻全屏 ColorFiltered（逐帧 4x5 矩阵）',
  );
  ok(
    backdrop.contains('RepaintBoundary') && backdrop.contains('CustomPaint'),
    '全局背景保留 RepaintBoundary + 静态渐变光晕',
  );
  ok(
    backdrop.contains('store.enabled') && backdrop.contains('store.intensity'),
    '背景开关与三档强度必须真实传入绘制器',
  );
  final painterStart = background.indexOf('class _AuraPainter');
  final painter = stripComments(background.substring(painterStart));
  ok(
    painter.contains('intensity == null') && painter.contains('shouldRepaint'),
    '关闭背景时跳过绘制，强度变化触发重绘',
  );

  const files = <String>[
    'lib/design/tga_design.dart',
    'lib/design/tga_glass.dart',
    'lib/flai/flows/chat/widgets/composer_v2.dart',
    'lib/flai/flows/sidebar/screens/sidebar_drawer.dart',
  ];
  int runtimeBlur = 0;
  for (final f in files) {
    runtimeBlur += 'BackdropFilter('
        .allMatches(stripComments(File(f).readAsStringSync()))
        .length;
  }
  ok(
    runtimeBlur <= 3,
    '运行时 BackdropFilter 数量应≤3（实际 $runtimeBlur），TgaCard 复用 296 处绝不能带入',
  );

  // ignore: avoid_print
  print('✅ 性能守卫 $pass 项通过：TgaCard 零离屏合成 + 背景层无全屏矩阵 + 运行时模糊仅 $runtimeBlur 处');
}
