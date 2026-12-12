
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

  ok(sw.contains('activeThumbColor: Colors.white'), '开启态白球必须纯白');
  ok(sw.contains('inactiveThumbColor: Colors.white'), '关闭态白球必须纯白');
  ok(sw.contains('activeTrackColor: Tga.primary'), '开启轨用品牌蓝');

  ok(
    sw.contains('Switch(') &&
        (sw.contains('return Switch(') || sw.contains('Transform.scale')),
    '必须复用 Material Switch 而非自绘',
  );
  ok(!sw.contains('GestureDetector'), '不得自绘手势（会吞父级点击）');
  ok(!sw.contains('HitTestBehavior.opaque'), '绝不能用 opaque 吞点击');

  ok(sw.contains('final Color? activeColor;'), '保留 activeColor 兼容字段');
  ok(sw.contains('this.activeColor,'), '构造函数接收 activeColor');

  ok(!sw.contains('BackdropFilter'), 'TgaSwitch 不得含离屏模糊');
  ok(!sw.contains('CustomPaint'), 'TgaSwitch 不得含 CustomPainter');
  ok(!sw.contains('SpringSimulation'), '移除弹簧自绘（回归原生手感）');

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

  final sections = File(
    'lib/flai/flows/workspace/workspace_sections.dart',
  ).readAsStringSync();
  final drawer = File(
    'lib/flai/flows/sidebar/screens/sidebar_drawer.dart',
  ).readAsStringSync();
  final custom = File('lib/harness/ui_customization.dart').readAsStringSync();
  ok(!sections.contains('TgaLiquidGlassPage'), '导航项不得含液态玻璃展厅页');
  ok(!drawer.contains("'sidebar.liquidGlass'"), '侧栏分组映射不得含液态玻璃');
  ok(!custom.contains("'sidebar.liquidGlass'"), '自定义配置不得含液态玻璃 key');

  // ignore: avoid_print
  print('✅ 开关守卫 $pass 项通过：白球恒可见 + 点击冒泡 + 无裸 Switch + 侧栏无液态玻璃入口');
}
