import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 官方背景图条目：对应官网（xiaoling-4o6.pages.dev）实拍照片，
/// 本地打包在 assets/backgrounds/ 下，供液态玻璃层透出纹理。
@immutable
class BackgroundPreset {
  const BackgroundPreset({
    required this.id,
    required this.asset,
    required this.label,
    required this.credit,
  });

  /// 稳定标识，用于持久化（不随数组顺序变化）。
  final String id;
  final String asset;
  final String label;
  final String credit;

  static const List<BackgroundPreset> presets = <BackgroundPreset>[
    BackgroundPreset(
      id: 'desk-code',
      asset: 'assets/backgrounds/desk-code.webp',
      label: '代码工作台',
      credit: 'Unsplash',
    ),
    BackgroundPreset(
      id: 'terminal',
      asset: 'assets/backgrounds/terminal.webp',
      label: '深夜终端',
      credit: 'Unsplash',
    ),
    BackgroundPreset(
      id: 'workspace',
      asset: 'assets/backgrounds/workspace.webp',
      label: '落地窗工作室',
      credit: 'Unsplash',
    ),
    BackgroundPreset(
      id: 'code-close',
      asset: 'assets/backgrounds/code-close.webp',
      label: '代码特写',
      credit: 'Unsplash',
    ),
    BackgroundPreset(
      id: 'typing',
      asset: 'assets/backgrounds/typing.webp',
      label: '键盘之上',
      credit: 'Unsplash',
    ),
    BackgroundPreset(
      id: 'macbook',
      asset: 'assets/backgrounds/macbook.webp',
      label: '木质桌面',
      credit: 'Unsplash',
    ),
    BackgroundPreset(
      id: 'people',
      asset: 'assets/backgrounds/people.webp',
      label: '头脑风暴',
      credit: 'Unsplash',
    ),
  ];

  static BackgroundPreset byId(String? id) {
    for (final BackgroundPreset p in presets) {
      if (p.id == id) return p;
    }
    return presets.first;
  }
}

/// 背景图状态：当前选择 + 是否启用液态玻璃背景 + 持久化。
///
/// 通过 [BackgroundStoreProvider] 注入到 widget 树，根层背景组件监听它，
/// 设置页可切换下一张 / 选择指定背景。
class BackgroundStore extends ChangeNotifier {
  BackgroundStore({SharedPreferences? prefs, bool enabled = true})
    : _prefs = prefs,
      _enabled = enabled;

  static const String _kIdKey = 'tga.background.id';
  static const String _kEnabledKey = 'tga.background.enabled';
  static const String _kIntensityKey = 'tga.background.intensity';

  /// 强度档位索引，对应 [intensityLabels]：柔和 / 标准 / 强烈。
  /// 默认「标准」(1)，比原先固定强度更透，玻璃纹理更明显。
  static const List<String> intensityLabels = <String>['柔和', '标准', '强烈'];
  static const int defaultIntensity = 1;

  final SharedPreferences? _prefs;

  BackgroundPreset _current = BackgroundPreset.presets.first;
  bool _enabled;
  int _intensity = defaultIntensity;

  BackgroundPreset get current => _current;
  String get assetPath => _current.asset;
  bool get enabled => _enabled;
  int get intensity => _intensity;
  String get intensityLabel => intensityLabels[_intensity];
  List<BackgroundPreset> get presets => BackgroundPreset.presets;

  /// 三档映射：遮罩暗度 / 饱和度 / 模糊 sigma。
  /// 「强烈」降低遮罩、提高饱和与模糊 → 背景纹理与玻璃折射更明显。
  double get darkness => <double>[0.62, 0.42, 0.24][_intensity];
  double get saturation => <double>[1.25, 1.6, 1.95][_intensity];
  double get blurSigma => <double>[18.0, 26.0, 36.0][_intensity];

  Future<void> load() async {
    final SharedPreferences? p = _prefs ?? await _safePrefs();
    if (p == null) return;
    final String? id = p.getString(_kIdKey);
    final bool en = p.getBool(_kEnabledKey) ?? true;
    final int intensity = p.getInt(_kIntensityKey) ?? defaultIntensity;
    _current = BackgroundPreset.byId(id);
    _enabled = en;
    _intensity = intensity.clamp(0, intensityLabels.length - 1);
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
    notifyListeners();
    await _persist();
  }

  Future<void> select(String id) async {
    final BackgroundPreset next = BackgroundPreset.byId(id);
    if (next.id == _current.id) return;
    _current = next;
    notifyListeners();
    await _persist();
  }

  /// 切换玻璃强度档位（柔和 / 标准 / 强烈），真实落盘。
  Future<void> setIntensity(int value) async {
    final int clamped = value.clamp(0, intensityLabels.length - 1);
    if (_intensity == clamped) return;
    _intensity = clamped;
    notifyListeners();
    await _persist();
  }

  /// 循环切到下一张背景图。
  Future<BackgroundPreset> next() async {
    final List<BackgroundPreset> list = BackgroundPreset.presets;
    final int idx = list.indexWhere(
      (BackgroundPreset p) => p.id == _current.id,
    );
    final BackgroundPreset nextPreset = list[(idx + 1) % list.length];
    await select(nextPreset.id);
    return nextPreset;
  }

  Future<void> _persist() async {
    final SharedPreferences? p = _prefs ?? await _safePrefs();
    if (p == null) return;
    try {
      await p.setString(_kIdKey, _current.id);
      await p.setBool(_kEnabledKey, _enabled);
      await p.setInt(_kIntensityKey, _intensity);
    } catch (_) {
      // 存储失败不影响当前会话显示。
    }
  }
}
