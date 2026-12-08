// 图一「安全中心开关按钮」回归守卫（纯 Dart，不依赖 Flutter 原生库）。
//
// 两个已修复的坑：
//   1) Material Switch 只给 activeColor → 蓝轨吞白球，看不见开关；
//   2) 自绘开关用 HitTestBehavior.opaque → 吞掉父级 ListTile/InkWell 点击，
//      整行点不动（「程序用不了」）。
// 现方案：TgaSwitch 直接复用 Material Switch 标准配色，白球恒纯白、点击照常冒泡。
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

  // 白球两态恒纯白，蓝轨上清晰可见。
  ok(sw.contains('activeThumbColor: Colors.white'), '开启态白球必须纯白');
  ok(sw.contains('inactiveThumbColor: Colors.white'), '关闭态白球必须纯白');
  ok(sw.contains('activeTrackColor: Tga.primary'), '开启轨用品牌蓝');

  // 复用原生 Switch：点击冒泡到父级，绝不吞事件。
  // 允许 Transform.scale 做纯视觉缩放（对齐 Muse 64×28 实测）——它只改绘制，
  // 不改命中测试语义，包裹的仍是原生 Switch，点击照常冒泡。
  ok(
    sw.contains('Switch(') &&
        (sw.contains('return Switch(') || sw.contains('Transform.scale')),
    '必须复用 Material Switch 而非自绘',
  );
  ok(!sw.contains('GestureDetector'), '不得自绘手势（会吞父级点击）');
  ok(!sw.contains('HitTestBehavior.opaque'), '绝不能用 opaque 吞点击');

  // 兼容字段保留，颜色参数接收后忽略。
  ok(sw.contains('final Color? activeColor;'), '保留 activeColor 兼容字段');
  ok(sw.contains('this.activeColor,'), '构造函数接收 activeColor');

  // 性能：零离屏合成、零自定义绘制。
  ok(!sw.contains('BackdropFilter'), 'TgaSwitch 不得含离屏模糊');
  ok(!sw.contains('CustomPaint'), 'TgaSwitch 不得含 CustomPainter');
  ok(!sw.contains('SpringSimulation'), '移除弹簧自绘（回归原生手感）');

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

  // 侧边栏不得再有液态玻璃展厅入口（用户明确要求移除）。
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
