import 'dart:io';

import 'package:flutter/services.dart';

import 'package:tangram/services/device_files.dart';

const String kDeviceFileChannel = 'tangram/device_files';

const String kMethodCheck = 'checkAccess';
const String kMethodRequest = 'requestAccess';
const String kMethodRoots = 'storageRoots';

class AndroidDeviceFileGateway implements DeviceFileGateway {
  AndroidDeviceFileGateway({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(kDeviceFileChannel);

  final MethodChannel _channel;

  @override
  Future<DeviceFileAccess> check() async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>(kMethodCheck);
      return ok == true
          ? DeviceFileAccess.granted
          : DeviceFileAccess.needsSystemSettings;
    } on MissingPluginException {
      return DeviceFileAccess.denied;
    } on PlatformException {
      return DeviceFileAccess.denied;
    }
  }

  @override
  Future<DeviceFileAccess> request() async {
    try {

      final bool? ok = await _channel.invokeMethod<bool>(kMethodRequest);
      return ok == true
          ? DeviceFileAccess.granted
          : DeviceFileAccess.needsSystemSettings;
    } on MissingPluginException {
      return DeviceFileAccess.denied;
    } on PlatformException {
      return DeviceFileAccess.denied;
    }
  }

  @override
  List<DeviceRoot> roots() {
    try {
      final List<dynamic>? raw = _cachedRoots;
      if (raw == null) return _defaultAndroidRoots();
      return raw
          .map(
            (dynamic e) => DeviceRoot(
              (e['path'] ?? '').toString(),
              (e['label'] ?? '共享存储').toString(),
              writable: e['writable'] != false,
            ),
          )
          .toList();
    } on Object {
      return _defaultAndroidRoots();
    }
  }

  List<dynamic>? _cachedRoots;

  void setRoots(List<dynamic> raw) => _cachedRoots = raw;

  static List<DeviceRoot> _defaultAndroidRoots() => const <DeviceRoot>[
    DeviceRoot('/storage/emulated/0', '设备共享存储'),
    DeviceRoot('/storage/emulated/0/Download', '下载'),
    DeviceRoot('/storage/emulated/0/DCIM', '相册'),
    DeviceRoot('/storage/emulated/0/Documents', '文档'),
  ];

  Future<void> refreshRoots() async {
    try {
      final List<dynamic>? raw = await _channel.invokeListMethod<dynamic>(
        kMethodRoots,
      );
      if (raw != null) _cachedRoots = raw;
    } on MissingPluginException {
      _cachedRoots = null;
    } on PlatformException {
      _cachedRoots = null;
    }
  }
}

Future<Map<String, dynamic>> launchAndroidApp(String package) async {
  if (!Platform.isAndroid) {
    return <String, dynamic>{'ok': false, 'error': '当前平台没有 Android 应用启动器'};
  }
  try {
    final Map<dynamic, dynamic>? r =
        await const MethodChannel(
          kDeviceFileChannel,
        ).invokeMethod<Map<dynamic, dynamic>>('launchApp', <String, dynamic>{
          'package': package,
        });
    return r == null
        ? <String, dynamic>{'ok': false, 'error': '原生侧未返回结果'}
        : r.map((dynamic k, dynamic v) => MapEntry(k.toString(), v));
  } on MissingPluginException {
    return <String, dynamic>{'ok': false, 'error': '应用启动通道未注入'};
  } on PlatformException catch (e) {
    return <String, dynamic>{'ok': false, 'error': e.message ?? e.code};
  }
}

DeviceFileGateway buildPlatformGateway({String? appDocumentsPath}) {
  if (Platform.isAndroid) {
    return AndroidDeviceFileGateway();
  }
  if (Platform.isIOS) {

    final String base = appDocumentsPath ?? Directory.current.path;
    return LocalDeviceFileGateway(<DeviceRoot>[DeviceRoot(base, 'App 文档')]);
  }

  final String home =
      Platform.environment['HOME'] ??
      Platform.environment['USERPROFILE'] ??
      Directory.current.path;
  return LocalDeviceFileGateway(<DeviceRoot>[
    DeviceRoot(home, '用户目录'),
    DeviceRoot('$home/Downloads', '下载'),
    DeviceRoot('$home/Documents', '文档'),
  ]);
}
