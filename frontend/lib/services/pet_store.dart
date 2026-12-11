import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 鹿灵桌宠状态：显隐、屏幕相对位置、睡醒、提示轮换，全部真实持久化。
///
/// 设计约束与项目其它 Store 一致：任何存储异常都只回退内存态，
/// 绝不阻断启动或设置页；位置以 0–1 的相对坐标保存，换机/旋转后仍有效。
class PetStore extends ChangeNotifier {
  PetStore({SharedPreferences? prefs, bool enabled = true})
    : _prefs = prefs,
      _enabled = enabled;

  static const String _kEnabled = 'tga.pet.enabled';
  static const String _kX = 'tga.pet.x';
  static const String _kY = 'tga.pet.y';
  static const String _kSleeping = 'tga.pet.sleeping';
  static const String _kTip = 'tga.pet.tip';

  /// 默认停靠点：右下角靠上，避开底部输入区与右下角悬浮按钮。
  static const double defaultX = 0.86;
  static const double defaultY = 0.78;

  /// 桌宠吹泡泡时的真实能力提示（不是编造数据，全部对应已有功能）。
  static const List<String> tips = <String>[
    '我住在鹿角里。拖我去你喜欢的位置吧。',
    'Ubuntu 用 apt 装软件，Alpine 用 apk。装好 Python 后就能在沙箱里跑脚本。',
    '长按我，选「停靠到最近的屏幕边缘」，就能给工作区腾出位置。',
    '点「+」开新会话，点菜单看全部工作台。',
    '本地 GGUF 模型能在端侧真推理，不联网也行。',
    '知识库只用真实命中的片段回答，找不到就说找不到。',
    '在设置里调节玻璃强度，可以改变聊天输入框的通透程度。',
    '双击我，我会睡着陪你安静一会儿。',
  ];

  final SharedPreferences? _prefs;

  bool _enabled;
  bool _sleeping = false;
  double _x = defaultX;
  double _y = defaultY;
  int _tipIndex = 0;
  String? _lastError;

  bool get enabled => _enabled;
  bool get sleeping => _sleeping;
  double get x => _x;
  double get y => _y;
  String? get lastError => _lastError;

  Future<void> load() async {
    final SharedPreferences? p = _prefs ?? await _safePrefs();
    if (p == null) return;
    try {
      _enabled = p.getBool(_kEnabled) ?? true;
      _sleeping = p.getBool(_kSleeping) ?? false;
      _x = (p.getDouble(_kX) ?? defaultX).clamp(0.0, 1.0).toDouble();
      _y = (p.getDouble(_kY) ?? defaultY).clamp(0.0, 1.0).toDouble();
      _tipIndex = (p.getInt(_kTip) ?? 0) % tips.length;
    } on Object catch (e) {
      _lastError = '读取桌宠偏好失败：$e';
    }
    notifyListeners();
  }

  Future<SharedPreferences?> _safePrefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<void> setEnabled(bool value) async {
    if (_enabled == value) return;
    _enabled = value;
    if (value) _sleeping = false;
    notifyListeners();
    await _persist();
  }

  /// 记录拖动后的相对位置；调用方在拖动结束时调用，避免每帧写盘。
  Future<void> setPosition(double x, double y) async {
    final double nx = x.clamp(0.0, 1.0).toDouble();
    final double ny = y.clamp(0.0, 1.0).toDouble();
    if (nx == _x && ny == _y) return;
    _x = nx;
    _y = ny;
    notifyListeners();
    await _persist();
  }

  Future<void> setSleeping(bool value) async {
    if (_sleeping == value) return;
    _sleeping = value;
    notifyListeners();
    await _persist();
  }

  /// 点击互动：醒来并轮换下一条提示，返回本次应显示的文案。
  String poke() {
    if (_sleeping) {
      _sleeping = false;
      notifyListeners();
      unawaitedPersist();
    }
    final String tip = tips[_tipIndex % tips.length];
    _tipIndex = (_tipIndex + 1) % tips.length;
    unawaitedPersist();
    return tip;
  }

  Future<void> resetPosition() async {
    _x = defaultX;
    _y = defaultY;
    _sleeping = false;
    _enabled = true;
    notifyListeners();
    await _persist();
  }

  void unawaitedPersist() {
    // ignore: discarded_futures - 持久化失败已内部吞掉，不阻断交互
    _persist();
  }

  Future<void> _persist() async {
    final SharedPreferences? p = _prefs ?? await _safePrefs();
    if (p == null) return;
    try {
      await p.setBool(_kEnabled, _enabled);
      await p.setBool(_kSleeping, _sleeping);
      await p.setDouble(_kX, _x);
      await p.setDouble(_kY, _y);
      await p.setInt(_kTip, _tipIndex);
    } on Object catch (e) {
      _lastError = '保存桌宠偏好失败：$e';
    }
  }
}
