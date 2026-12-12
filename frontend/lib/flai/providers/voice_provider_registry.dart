
library;

import 'package:http/http.dart' as http;

import 'openai_compatible_voice_provider.dart';
import 'voice_credentials.dart';
import 'voice_provider.dart';

class VoiceProviderRegistry {
  VoiceProviderRegistry({VoiceProvider? defaultProvider})
    : _current = defaultProvider;

  final Map<VoiceProviderKind, VoiceProvider> _providers =
      <VoiceProviderKind, VoiceProvider>{};
  VoiceProvider? _current;

  String? lastFallbackReason;

  DateTime? lastFallbackAt;

  void register(VoiceProvider provider) {
    _providers[provider.kind] = provider;
    _current ??= provider;
  }

  OpenAiCompatibleVoiceProvider registerKokoro({
    required VoiceCredentials credentials,
    String baseUrl = OpenAiCompatibleVoiceProvider.kokoroDefaultBaseUrl,
    String ttsModel = OpenAiCompatibleVoiceProvider.kokoroDefaultModel,
    String ttsVoice = OpenAiCompatibleVoiceProvider.kokoroDefaultVoice,
    String? language,
    http.Client? client,
  }) {
    final OpenAiCompatibleVoiceProvider kokoro =
        OpenAiCompatibleVoiceProvider.kokoro(
          credentials: credentials,
          baseUrl: baseUrl,
          client: client,
          ttsModel: ttsModel,
          ttsVoice: ttsVoice,
          language: language,
        );
    register(kokoro);
    return kokoro;
  }

  List<VoiceProviderKind> get registeredKinds =>
      _providers.keys.toList(growable: false);

  bool get hasLocal => _providers.containsKey(VoiceProviderKind.local);

  VoiceProvider get current {
    final VoiceProvider? provider =
        _current ?? _providers[VoiceProviderKind.local];
    if (provider == null) {
      throw StateError('语音注册表为空：请先注册至少一个后端（建议本地）');
    }
    return provider;
  }
  VoiceProviderKind get currentKind => current.kind;

  Future<Map<VoiceProviderKind, bool>> availability() async {
    final Map<VoiceProviderKind, bool> out = <VoiceProviderKind, bool>{};
    for (final MapEntry<VoiceProviderKind, VoiceProvider> e
        in _providers.entries) {
      try {
        await e.value.checkAvailable();
        out[e.key] = true;
      } on Object {
        out[e.key] = false;
      }
    }
    return out;
  }

  Future<VoiceProvider> switchTo(VoiceProviderKind kind) async {
    final VoiceProvider? target = _providers[kind];
    if (target == null) {
      _recordFallback('目标语音后端未注册：${kind.label}');
      return _fallback();
    }
    try {
      await target.checkAvailable();
    } on Object catch (e) {
      _recordFallback('$e');
      return _fallback();
    }
    _current = target;
    return target;
  }

  VoiceProvider _fallback() {
    final VoiceProvider? local = _providers[VoiceProviderKind.local];
    if (local != null) {
      _current = local;
      return local;
    }

    return current;
  }

  void _recordFallback(String reason) {
    lastFallbackReason = reason;
    lastFallbackAt = DateTime.now();
  }
}
