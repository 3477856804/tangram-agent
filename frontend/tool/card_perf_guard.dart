// 性能守卫：TgaCard 是全项目复用最广的容器（296 处、32 页）。
// 一旦有人把 BackdropFilter / 合成滤镜 / CustomPainter 加回 TgaCard，
// 低端真机打开列表页会同时跑几十个离屏合成，直接卡死（「啥都点不动」）。
// 本脚本用纯 Dart 读源码做静态断言，不依赖 Flutter 引擎/原生库，
// 可直接 `dart run tool/card_perf_guard.dart` 在任意环境回归。
import 'dart:io';

void main() {
  int pass = 0;
  void ok(bool c, String m) {
    if (!c) throw StateError('FAIL: $m');
    pass++;
  }

  // 剔除注释行，避免注释里提到的词触发误报。
  String stripComments(String src) => src
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('//'))
      .join('\n');

  final design = File('lib/design/tga_design.dart').readAsStringSync();
  final start = design.indexOf('class TgaCard');
  final end = design.indexOf('class TgaIconTile', start);
  if (start < 0 || end < 0) throw StateError('FAIL: 未定位到 TgaCard');
  final cardCode = stripComments(design.substring(start, end));
  ok(!cardCode.contains('BackdropFilter'),
      'TgaCard 不得含 BackdropFilter（离屏合成模糊→卡死）');
  ok(!cardCode.contains('ImageFilter.compose'), 'TgaCard 不得含合成滤镜');
  ok(!cardCode.contains('CustomPaint'), 'TgaCard 不得含 CustomPainter 叠层');
  ok(cardCode.contains('decoration: BoxDecoration'),
      'TgaCard 使用轻量 BoxDecoration');
  ok(cardCode.contains('boxShadow'), 'TgaCard 保留纵深阴影观感');

  final glass = File('lib/design/tga_glass.dart').readAsStringSync();
  final bdStart = glass.indexOf('class TgaGlassBackdrop');
  if (bdStart < 0) throw StateError('FAIL: 未定位到 TgaGlassBackdrop');
  final backdrop = stripComments(glass.substring(bdStart));
  ok(!backdrop.contains('ColorFiltered'),
      '全局背景层不得含常驻全屏 ColorFiltered（逐帧 4x5 矩阵）');
  ok(backdrop.contains('Image(') && backdrop.contains('imageProvider'),
      '全局背景层保留背景图（Image + imageProvider，支持 asset/自定义文件）');
  ok(backdrop.contains('errorBuilder'), '背景图有加载失败兜底（不崩）');

  // 运行时 BackdropFilter 仅允许少数顶层大面板：TgaLiquidGlass/LgSurface/输入框。
  const files = <String>[
    'lib/design/tga_design.dart',
    'lib/design/tga_glass.dart',
    'lib/design/liquid_glass.dart',
    'lib/flai/flows/chat/widgets/composer_v2.dart',
  ];
  int runtimeBlur = 0;
  for (final f in files) {
    runtimeBlur +=
        'BackdropFilter('.allMatches(stripComments(File(f).readAsStringSync())).length;
  }
  ok(runtimeBlur <= 3,
      '运行时 BackdropFilter 数量应≤3（实际 $runtimeBlur），TgaCard 复用 296 处绝不能带入');

  // ignore: avoid_print
  print('✅ 性能守卫 $pass 项通过：TgaCard 零离屏合成 + 背景层无全屏矩阵 + 运行时模糊仅 $runtimeBlur 处');
}
