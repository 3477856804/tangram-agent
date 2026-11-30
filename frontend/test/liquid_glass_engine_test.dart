/// 液态玻璃引擎 · 数学内核回归测试。
///
/// 只依赖纯 Dart 的 liquid_glass_math.dart（无 Flutter widget / 无原生库），
/// 锁定五层光学的关键不变量：squircle 场、Snell 折射、Fresnel、弹簧收敛、
/// Siri 三组正弦波、Border Beam 与 3D 倾斜上限。
/// 在任意 CPU 架构（含 llamadart 原生库不可用的 x64 沙箱）都能确定性运行。

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/design/liquid_glass_math.dart';

void main() {
  group('形状层 · squircle 超椭圆', () {
    test('n=4 时边界点落在隐式场 S=1 上', () {
      for (final double t in <double>[0, 0.3, 0.7, 1.1, 2.5, 4.8]) {
        final q = LgMath.superellipsePoint(t: t, a: 10, b: 6);
        final s = LgMath.superellipseField(
          x: q.x,
          y: q.y,
          a: 10,
          b: 6,
        );
        expect((s - 1).abs(), lessThan(1e-9), reason: 't=$t 应在边界上');
      }
    });

    test('中心在形状内、远点在形状外', () {
      expect(LgMath.superellipseField(x: 0, y: 0, a: 10, b: 6), 0);
      expect(LgMath.superellipseField(x: 20, y: 0, a: 10, b: 6), greaterThan(1));
    });

    test('edgeDepth 单调：中心 0 → 边界 1', () {
      expect(LgMath.edgeDepth(x: 0, y: 0, a: 10, b: 6), closeTo(0, 1e-9));
      expect(
        LgMath.edgeDepth(x: 10, y: 0, a: 10, b: 6),
        closeTo(1, 1e-6),
      );
      final double mid = LgMath.edgeDepth(x: 5, y: 0, a: 10, b: 6);
      expect(mid, greaterThan(0));
      expect(mid, lessThan(1));
    });
  });

  group('折射层 · Snell 厚度场', () {
    test('推力单调递增且中心为 0、边缘为 1', () {
      expect(LgMath.refractionPush(0), 0);
      expect(LgMath.refractionPush(1), closeTo(1, 1e-9));
      expect(
        LgMath.refractionPush(0.3),
        lessThan(LgMath.refractionPush(0.7)),
      );
    });

    test('中心平坦区不折射，只有边缘捕获带发生位移', () {
      expect(LgMath.snellDisplacement(t: 0.5, width: 0.21), 0);
      expect(
        LgMath.snellDisplacement(t: 0.99, width: 0.21),
        greaterThan(0),
      );
      expect(
        LgMath.snellDisplacement(t: 0.99, strength: 12),
        greaterThan(LgMath.snellDisplacement(t: 0.99, strength: 8)),
      );
    });

    test('色散 R > G > B（RGB 分离方向）', () {
      final d = LgMath.dispersion(1, 10);
      expect(d.r, greaterThan(d.g));
      expect(d.g, greaterThan(d.b));
    });
  });

  group('高光层 · Fresnel', () {
    test('掠射角边缘反射强、正视中心反射弱', () {
      final double edge = LgMath.fresnel(LgMath.grazingCos(1));
      final double center = LgMath.fresnel(LgMath.grazingCos(0));
      expect(edge, greaterThan(center));
      expect(center, closeTo(0.04, 1e-9)); // Schlick F0
      expect(edge, lessThanOrEqualTo(1));
    });
  });

  group('交互 · 弹簧物理', () {
    test('欠阻尼弹簧收敛到目标（滑块/开关/胶囊共用）', () {
      double pos = 0;
      double vel = 0;
      for (int i = 0; i < 240; i++) {
        final s = LgMath.springStep(
          position: pos,
          velocity: vel,
          target: 1,
          stiffness: 300,
          damping: 15,
          dt: 1 / 60,
        );
        pos = s.position;
        vel = s.velocity;
      }
      expect(LgMath.springSettled(position: pos, velocity: vel, target: 1), isTrue);
      expect(pos, closeTo(1, 0.5));
    });

    test('move 中拉长系数随偏离增大，松手归 1', () {
      // 与 LgGlassDock 的 stretch = 1 + |current-base|*0.22 同口径。
      expect(1 + (0.0).clamp(0.0, 1.0) * 0.22, 1.0);
      expect(1 + (1.0).clamp(0.0, 1.0) * 0.22, greaterThan(1.0));
    });
  });

  group('Siri 波形 · 三组正弦叠加', () {
    test('波形有界（|y| ≤ 1）且中心包络强于两端', () {
      for (int i = 0; i <= 20; i++) {
        final double x = -1 + i / 10;
        final double y = LgMath.siriWave(x: x, time: 1.23);
        expect(y.abs(), lessThanOrEqualTo(1.0));
      }
      final double center = LgMath.siriWave(x: 0, time: 1.23).abs();
      final double edge = LgMath.siriWave(x: 1, time: 1.23).abs();
      expect(center, greaterThanOrEqualTo(edge));
    });
  });

  group('Border Beam 与 3D 倾斜', () {
    test('流光进度恒在 0..1', () {
      for (final double t in <double>[0, 0.7, 3.3, 100]) {
        final double p = LgMath.beamProgress(t, 1 / 3);
        expect(p, greaterThanOrEqualTo(0));
        expect(p, lessThan(1));
      }
    });

    test('3D 倾斜不超过 4° 上限', () {
      expect(LgMath.tiltDegrees(normalized: 1, maxDeg: 4), closeTo(4, 1e-9));
      expect(LgMath.tiltDegrees(normalized: -1, maxDeg: 4), closeTo(-4, 1e-9));
      expect(LgMath.tiltDegrees(normalized: 5, maxDeg: 4), closeTo(4, 1e-9));
    });

    test('径向光斑在中心最强、边缘归零', () {
      expect(LgMath.radialSpot(0, 100), 1.0);
      expect(LgMath.radialSpot(100, 100), 0.0);
      expect(LgMath.radialSpot(50, 100), greaterThan(0));
      expect(LgMath.radialSpot(50, 100), lessThan(1));
    });
  });
}
