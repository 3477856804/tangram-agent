/// 液态玻璃引擎 · 纯数学内核。
///
/// 这里只放不依赖 Flutter 的确定性算法，供渲染层（liquid_glass.dart）调用，
/// 也能被纯 Dart 测试直接验证，绕开 llamadart 原生库在 x64 沙箱里的加载问题。
///
/// 光学模型参考 webgl-apple-liquid-glass 的五层结构：
///   形状层 squircle → 模糊层 → 折射层（Snell 厚度场）→ 高光层（Fresnel）
///   → 阴影层。WebGL 版在 fragment shader 里逐像素算，Flutter 没有通用
///   fragment shader 通道，因此把「厚度场 / 折射 / Fresnel」降维成可复用的
///   标量函数，渲染层用 CustomPainter 沿 squircle 路径铺高光/暗带近似。
library;

import 'dart:math' as math;

class LgMath {
  const LgMath._();

  /// 超椭圆指数：n=2 为标准圆/椭圆，n=4 接近 Apple 的连续曲率 squircle，
  /// n→∞ 退化为直角矩形。取 4.0 是与 Apple 图标最接近的常用值。
  static const double squircleExponent = 4.0;

  /// 有符号幂：保留底数符号的 |v|^p，用于超椭圆参数方程。
  static double signedPow(double v, double p) =>
      v.sign * math.pow(v.abs(), p).toDouble();

  /// 超椭圆（squircle）参数点。t 为极角，a/b 为半宽半高。
  ///
  /// x = a·sgn(cos t)·|cos t|^(2/n)，y = b·sgn(sin t)·|sin t|^(2/n)。
  /// n=4 时四条边近乎平直、四角连续弯曲且无折点。
  static ({double x, double y}) superellipsePoint({
    required double t,
    required double a,
    required double b,
    double n = squircleExponent,
  }) {
    final double p = 2.0 / n;
    return (
      x: a * signedPow(math.cos(t), p),
      y: b * signedPow(math.sin(t), p),
    );
  }

  /// 超椭圆隐式函数值 S(x,y) = |x/a|^n + |y/b|^n。
  /// S<1 在形状内，S=1 在边界，S>1 在形状外。用于命中测试与厚度场。
  static double superellipseField({
    required double x,
    required double y,
    required double a,
    required double b,
    double n = squircleExponent,
  }) =>
      math.pow((x / a).abs(), n).toDouble() +
      math.pow((y / b).abs(), n).toDouble();

  /// 边缘归一化深度：t=0 形状中心、t=1 边界。
  /// 由隐式场开 n 次方反解出「相对半径」，再裁剪到 0..1。
  static double edgeDepth({
    required double x,
    required double y,
    required double a,
    required double b,
    double n = squircleExponent,
  }) {
    final double s = superellipseField(x: x, y: y, a: a, b: b, n: n);
    return math.pow(s, 1.0 / n).toDouble().clamp(0.0, 1.0);
  }

  /// 折射推力：t=0 中心几乎不推，t=1 边缘急剧推远，模拟玻璃「厚度」。
  /// 三次缓动，对应 WebGL 版 squircle 厚度场 → Snell 偏折的单调近似。
  static double refractionPush(double t) {
    final double x = t.clamp(0.0, 1.0).toDouble();
    return x * x * x;
  }

  /// Snell 折射近似位移（像素）：给定厚度场 t、边缘捕获宽度 width、
  /// 最大折射强度 strength，返回背景采样点应向内偏移的距离。
  ///
  /// 真实 Snell：sin θ₂ = (n₁/n₂)·sin θ₁；这里用 t 代理法线倾角，
  /// 用三次推力 + 强度得到单调、可控、可测试的位移量。
  static double snellDisplacement({
    required double t,
    double width = 0.21,
    double strength = 9.0,
  }) {
    // 只有靠边 width 宽的环带发生折射，中心平坦区不发生。
    final double band = ((t - (1.0 - width)) / width).clamp(0.0, 1.0).toDouble();
    return refractionPush(band) * strength;
  }

  /// 色散（RGB 分离）：折射越强，RGB 采样点分离越大。返回每个通道的
  /// 附加位移比例，R 最大、G 居中、B 最小，对应 WebGL 的 dispersion。
  static ({double r, double g, double b}) dispersion(double t, double px) => (
        r: px * t,
        g: px * t * 0.5,
        b: -px * t * 0.5,
      );

  /// Fresnel 边缘反射强度：cosθ 越小（越掠射、越靠边）反射越强。
  /// 标准 Schlick 近似：F = F₀ + (1-F₀)(1-cosθ)^5。
  static double fresnel(double cosTheta, {double f0 = 0.04, double power = 5.0}) {
    final double c = cosTheta.clamp(0.0, 1.0).toDouble();
    return f0 + (1.0 - f0) * math.pow(1.0 - c, power).toDouble();
  }

  /// 由边缘深度 t 反推掠射余弦：中心正对（cos≈1），边缘掠射（cos≈0）。
  static double grazingCos(double t) =>
      (1.0 - t.clamp(0.0, 1.0).toDouble()).clamp(0.0, 1.0).toDouble();

  /// 半隐式欧拉弹簧单步积分。返回积分后的 [位移, 速度]。
  /// stiffness 大=硬、damping 大=阻尼强（回弹少）。dt 建议 ≤ 1/60。
  static ({double position, double velocity}) springStep({
    required double position,
    required double velocity,
    required double target,
    double stiffness = 260.0,
    double damping = 22.0,
    double dt = 1.0 / 60.0,
  }) {
    final double force = -stiffness * (position - target) - damping * velocity;
    final double v = velocity + force * dt;
    return (position: position + v * dt, velocity: v);
  }

  /// 弹簧是否收敛：位移与速度都进入阈值即视为停稳。
  static bool springSettled({
    required double position,
    required double velocity,
    required double target,
    double posEpsilon = 0.4,
    double velEpsilon = 1.5,
  }) =>
      (position - target).abs() < posEpsilon && velocity.abs() < velEpsilon;

  /// Siri 波形采样：低/中/高三组正弦波叠加，中间大两端小的包络。
  /// [x] 归一化位置 -1..1，[time] 秒，返回 -1..1 的波形高度。
  static double siriWave({
    required double x,
    required double time,
    double bass = 1.0,
    double mid = 0.6,
    double treble = 0.3,
    double phase = 0.0,
  }) {
    final double envelope = math.exp(-x * x * 3.0);
    final double low = math.sin(x * 3.0 + time * 2.0 + phase) * bass;
    final double midWave = math.sin(x * 6.0 - time * 3.1) * mid;
    final double high = math.sin(x * 11.0 + time * 4.7) * treble;
    return envelope * (low + midWave + high) / (bass + mid + treble);
  }

  /// Border Beam 流光位置：0..1 沿周长循环。[t] 为时间秒，[speed] 圈/秒。
  static double beamProgress(double t, double speed) =>
      (t * speed) % 1.0;

  /// 高斯权重：用于光标径向光斑。d=0 权重 1，d≥radius 权重 0。
  static double radialSpot(double d, double radius) {
    if (radius <= 0 || d >= radius) return 0.0;
    final double u = d / radius;
    return math.exp(-4.0 * u * u) * (1.0 - u);
  }

  /// 3D 倾斜角（度）：由光标相对中心的归一化位置映射到 ±maxDeg，
  /// 保证不超过上限（需求：≤4°）。
  static double tiltDegrees({
    required double normalized,
    double maxDeg = 4.0,
  }) =>
      (normalized.clamp(-1.0, 1.0).toDouble() * maxDeg);
}
