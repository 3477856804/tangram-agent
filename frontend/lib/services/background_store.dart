import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AssetImage, FileImage, ImageProvider;
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

@immutable
class BackgroundPreset {
  const BackgroundPreset({
    required this.id,
    required this.label,
    required this.credit,
    this.asset,
    this.filePath,
  }) : assert(
          asset != null || filePath != null,
          '背景图必须有 asset 或 filePath 之一',
        );

  final String id;

  final String label;

  final String credit;

  final String? asset;

  final String? filePath;

  bool get isCustom => filePath != null;

  ImageProvider get imageProvider {
    if (filePath != null) return FileImage(File(filePath!));
    return AssetImage(asset!);
  }

  String get assetPath => asset ?? filePath!;

  static const List<BackgroundPreset> presets = <BackgroundPreset>[
    BackgroundPreset(
      id: 'roses',
      asset: 'assets/backgrounds/roses.webp',
      label: '暖灯玫瑰',
      credit: '用户提供的实拍图',
    ),
    BackgroundPreset(
      id: 'paper-plane',
      asset: 'assets/backgrounds/paper-plane.webp',
      label: '纸飞机',
      credit: '用户提供的实拍图',
    ),
  ];

  static BackgroundPreset byId(String? id) {
    for (final BackgroundPreset p in presets) {
      if (p.id == id) return p;
    }
    return presets.first;
  }

  static const String customId = 'custom';
}

class BackgroundStore extends ChangeNotifier {
  BackgroundStore({SharedPreferences? prefs, bool enabled = true})
    : _prefs = prefs,
      _enabled = enabled;

  static const String _kIdKey = 'tga.background.id';
  static const String _kEnabledKey = 'tga.background.enabled';
  static const String _kIntensityKey = 'tga.background.intensity';
  static const String _kCustomPathKey = 'tga.background.custom.path';

  static const List<String> intensityLabels = <String>['柔和', '标准', '强烈'];
  static const int defaultIntensity = 1;

  final SharedPreferences? _prefs;

  BackgroundPreset _current = BackgroundPreset.presets.first;
  bool _enabled;
  int _intensity = defaultIntensity;

  BackgroundPreset? _custom;

  String? _lastError;

  BackgroundPreset get current => _current;
  String get assetPath => _current.assetPath;
  ImageProvider get imageProvider => _current.imageProvider;
  bool get enabled => _enabled;
  int get intensity => _intensity;
  String get intensityLabel => intensityLabels[_intensity];
  List<BackgroundPreset> get presets => BackgroundPreset.presets;
  BackgroundPreset? get custom => _custom;
  String? get lastError => _lastError;

  double get darkness => <double>[0.62, 0.42, 0.24][_intensity];
  double get saturation => <double>[1.25, 1.6, 1.95][_intensity];
  double get blurSigma => <double>[18.0, 26.0, 36.0][_intensity];

  Future<void> load() async {
    final SharedPreferences? p = _prefs ?? await _safePrefs();
    if (p == null) return;
    final String? id = p.getString(_kIdKey);
    final bool en = p.getBool(_kEnabledKey) ?? true;
    final int intensity = p.getInt(_kIntensityKey) ?? defaultIntensity;

    final String? customPath = p.getString(_kCustomPathKey);
    if (customPath != null && customPath.isNotEmpty) {
      try {
        if (File(customPath).existsSync()) {
          _custom = BackgroundPreset(
            id: BackgroundPreset.customId,
            label: '我的图片',
            credit: '自定义',
            filePath: customPath,
          );
        }
      } catch (_) {
        _custom = null;
      }
    }

    _enabled = en;
    _intensity = intensity.clamp(0, intensityLabels.length - 1);
    if (id == BackgroundPreset.customId && _custom != null) {
      _current = _custom!;
    } else {
      _current = BackgroundPreset.byId(id);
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
    notifyListeners();
    await _persist();
  }

  Future<void> select(String id) async {
    final BackgroundPreset next;
    if (id == BackgroundPreset.customId && _custom != null) {
      next = _custom!;
    } else {
      next = BackgroundPreset.byId(id);
    }
    if (next.id == _current.id) return;
    _current = next;
    _clearError();
    notifyListeners();
    await _persist();
  }

  Future<void> setIntensity(int value) async {
    final int clamped = value.clamp(0, intensityLabels.length - 1);
    if (_intensity == clamped) return;
    _intensity = clamped;
    notifyListeners();
    await _persist();
  }

  Future<BackgroundPreset> next() async {
    final List<BackgroundPreset> list = <BackgroundPreset>[
      ...BackgroundPreset.presets,
      if (_custom != null) _custom!,
    ];
    final int idx = list.indexWhere(
      (BackgroundPreset p) => p.id == _current.id,
    );
    final BackgroundPreset nextPreset = list[(idx + 1) % list.length];
    await select(nextPreset.id);
    return nextPreset;
  }

  Future<bool> importFromGallery() async {
    _clearError();
    try {
      final XFile? picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 88,
      );
      if (picked == null) return false;
      return await importFile(picked.path);
    } catch (e) {
      _setError('选择图片失败：$e');
      return false;
    }
  }

  Future<bool> importFile(String sourcePath) async {
    _clearError();
    try {
      final File src = File(sourcePath);
      if (!src.existsSync()) {
        _setError('图片文件不存在');
        return false;
      }
      final Uint8List bytes = Uint8List.fromList(await src.readAsBytes());
      final img.Image? decoded = img.decodeImage(bytes);
      if (decoded == null) {
        _setError('无法解码该图片');
        return false;
      }

      img.Image result = decoded;
      const int maxEdge = 1920;
      final int longest = decoded.width > decoded.height
          ? decoded.width
          : decoded.height;
      if (longest > maxEdge) {
        final double scale = maxEdge / longest;
        result = img.copyResize(
          decoded,
          width: (decoded.width * scale).round(),
          height: (decoded.height * scale).round(),
        );
      }
      final Directory dir = await _backgroundDir();
      final String dest = '${dir.path}${Platform.pathSeparator}'
          'custom_${DateTime.now().microsecondsSinceEpoch}.webp';
      await File(dest).writeAsBytes(
        Uint8List.fromList(img.encodeWebP(result, quality: 82, method: 6)),
        flush: true,
      );

      _custom = BackgroundPreset(
        id: BackgroundPreset.customId,
        label: '我的图片',
        credit: '自定义',
        filePath: dest,
      );
      _current = _custom!;
      _enabled = true;
      notifyListeners();
      await _persist();
      return true;
    } catch (e) {
      _setError('保存背景失败：$e');
      return false;
    }
  }

  Future<void> deleteCustom() async {
    final String? path = _custom?.filePath;
    _custom = null;
    if (_current.id == BackgroundPreset.customId) {
      _current = BackgroundPreset.presets.first;
    }
    _clearError();
    notifyListeners();
    await _persist();
    if (path == null) return;
    try {
      final SharedPreferences? p = _prefs ?? await _safePrefs();
      await p?.remove(_kCustomPathKey);
      final File f = File(path);
      if (f.existsSync()) await f.delete();
    } catch (_) {

    }
  }

  Future<Directory> _backgroundDir() async {
    late final Directory base;
    try {
      base = await getApplicationDocumentsDirectory();
    } catch (_) {
      base = Directory.systemTemp;
    }
    final Directory dir = Directory(
      '${base.path}${Platform.pathSeparator}backgrounds',
    );
    if (!dir.existsSync()) await dir.create(recursive: true);
    return dir;
  }

  void _clearError() {
    if (_lastError != null) {
      _lastError = null;
    }
  }

  void _setError(String message) {
    _lastError = message;
    notifyListeners();
  }

  Future<void> _persist() async {
    final SharedPreferences? p = _prefs ?? await _safePrefs();
    if (p == null) return;
    try {
      await p.setString(_kIdKey, _current.id);
      await p.setBool(_kEnabledKey, _enabled);
      await p.setInt(_kIntensityKey, _intensity);
      if (_custom != null) {
        await p.setString(_kCustomPathKey, _custom!.filePath!);
      } else {
        await p.remove(_kCustomPathKey);
      }
    } catch (_) {

    }
  }
}
