import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/design/tga_prediction_cone.dart';

void main() {
  group('预测锥三角形判定', () {
    // 鼠标起点在左，子菜单近侧边缘是 right=200 上的上下两个角。
    const Offset origin = Offset(0, 100);
    const Offset edgeA = Offset(200, 40); // 子菜单左上角
    const Offset edgeB = Offset(200, 160); // 子菜单左下角

    bool inCone(Offset p) => tgaPointInPredictionCone(
          point: p,
          origin: origin,
          edgeA: edgeA,
          edgeB: edgeB,
        );

    test('锥内点：朝子菜单移动的路径上应判为内', () {
      expect(inCone(const Offset(120, 100)), isTrue);
      expect(inCone(const Offset(190, 95)), isTrue);
      expect(inCone(const Offset(190, 105)), isTrue);
    });

    test('锥外点：明显偏离的路径应判为外', () {
      expect(inCone(const Offset(120, 20)), isFalse);
      expect(inCone(const Offset(120, 180)), isFalse);
      expect(inCone(const Offset(60, 300)), isFalse);
    });

    test('三个顶点与边上的点视为锥内（含边界）', () {
      expect(inCone(origin), isTrue);
      expect(inCone(edgeA), isTrue);
      expect(inCone(edgeB), isTrue);
      expect(inCone(const Offset(200, 100)), isTrue); // 右边中点
    });

    test('子菜单在左侧时同样成立（近侧边缘为右边）', () {
      const Offset o = Offset(400, 100);
      const Offset a = Offset(200, 40);
      const Offset b = Offset(200, 160);
      bool cone(Offset p) => tgaPointInPredictionCone(
            point: p,
            origin: o,
            edgeA: a,
            edgeB: b,
          );
      expect(cone(const Offset(280, 100)), isTrue);
      expect(cone(const Offset(280, 20)), isFalse);
    });
  });
}
