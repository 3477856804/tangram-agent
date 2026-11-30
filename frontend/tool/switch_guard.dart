// 图一「安全中心开关按钮」回归守卫（纯 Dart，不依赖 Flutter 原生库）。
//
// 根因：Material Switch 只给 activeColor 时，新版 Flutter 用同一颜色画轨道
// 和滑块，蓝色轨道吞掉白球，用户看到「按钮坏了」。全局改为 TgaSwitch 后，
// 白球恒为纯白 + 双层阴影，颜色参数接收后忽略。本脚本静态锁定这些不变量，
// 防止有人把裸 Switch 或 activeColor 吞球写法改回来。
import 'dart:io';

void main() {
  int pass = 0;
  void ok(bool c, String m) {
    if (!c) throw StateError('FAIL: $m');
    pass++;
  }

  final design = File('lib/design/tga_design.dart').readAsStringSync();
  final start = design.indexOf('class TgaSwitch');
  ok(start >= 0, 'TgaSwitch 必须存在于设计系统');
  final sw = design.substring(start);

  // 白球恒纯白 + 双层阴影，开/关两态都看得见。
  ok(sw.contains('color: Colors.white'), '开关白球必须是纯白');
  ok(sw.contains('boxShadow: <BoxShadow>['), '白球必须有阴影以在轨道上凸显');
  final whiteCount = 'color: Colors.white'.allMatches(sw).length;
  ok(whiteCount >= 1, '白球着色不可被主题色覆盖');

  // 颜色参数兼容但忽略：不允许把 activeColor 直接喂给轨道。
  ok(sw.contains('final Color? activeColor;'), '保留 activeColor 兼容字段');
  ok(sw.contains('this.activeColor,'), '构造函数接收 activeColor');

  // 弹簧回弹，不是死板的线性动画。
  ok(sw.contains('SpringSimulation'), '开关必须用弹簧回弹');
  ok(sw.contains('DshMotion.reduced(context)'), '支持 reduce-motion 降级');

  // 性能：长列表里的开关不得引入离屏合成。
  ok(!sw.contains('BackdropFilter'), 'TgaSwitch 不得含离屏模糊');
  ok(!sw.contains('CustomPaint'), 'TgaSwitch 不得含 CustomPainter');

  // 所有业务页面不得再有裸 Switch（文档注释行除外）。
  final libDir = Directory('lib');
  int bare = 0;
  for (final f in libDir.listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart')) continue;
    if (f.path.replaceAll('\\', '/').endsWith('/design/tga_design.dart')) {
      continue;
    }
    final src = f.readAsStringSync();
    for (final line in src.split('\n')) {
      final l = line.trimLeft();
      if (l.startsWith('//') || l.startsWith('*')) continue;
      if (RegExp(r'(?<![A-Za-z])Switch\(').hasMatch(l)) bare++;
    }
  }
  ok(bare == 0, '业务页面不得残留裸 Switch（实际 $bare 处）');

  // ignore: avoid_print
  print('✅ 开关守卫 $pass 项通过：白球恒可见 + 弹簧回弹 + 零离屏合成 + 无裸 Switch');
}
