
library;

import 'kernel_guard.dart';

enum PluginTier {

  system('T0'),

  official('T1'),

  user('T2'),

  thirdParty('T3');

  const PluginTier(this.wire);

  final String wire;

  static PluginTier parse(Object? raw) {
    if (raw is PluginTier) return raw;
    final String s = (raw ?? '').toString().trim();
    final String lower = s.toLowerCase();
    for (final PluginTier t in PluginTier.values) {
      if (t.wire.toLowerCase() == lower || t.name.toLowerCase() == lower) {
        return t;
      }
    }
    if (lower == 'third_party' || lower == 'thirdparty') {
      return PluginTier.thirdParty;
    }
    return PluginTier.official;
  }
}

class CapabilityDenied implements Exception {
  CapabilityDenied(this.pluginId, this.capability, this.reason);

  final String pluginId;
  final String capability;
  final String reason;

  @override
  String toString() => 'CapabilityDenied($pluginId, $capability): $reason';
}

bool seamAllowed(PluginTier tier, List<String> caps, String seam) {
  if (caps.isEmpty) {
    if (tier == PluginTier.thirdParty) return false;
    return !kHighRiskSeams.contains(seam);
  }
  if (caps.contains(seam)) return true;
  final List<String> need = defaultSeamCaps()[seam] ?? const <String>[];
  return need.any(caps.contains);
}

({String scheme, String path}) parsePluginAddress(String raw) {
  final String s = raw.trim();
  if (s.isEmpty) {
    throw const FormatException('地址为空');
  }
  final int i = s.indexOf(':');
  if (i <= 0) {
    throw FormatException('地址缺 scheme: $s');
  }
  final String scheme = s.substring(0, i);
  final String rest = s.substring(i + 1);
  if (scheme.contains(RegExp(r'[^A-Za-z0-9+.-]')) || rest.isEmpty) {
    throw FormatException('地址非法: $s');
  }
  return (scheme: scheme, path: rest);
}
