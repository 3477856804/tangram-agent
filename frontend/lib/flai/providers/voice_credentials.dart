
library;

import '../../harness/integration_registry.dart';
import 'voice_provider.dart';

class VoiceCredentials {
  VoiceCredentials(this._vault);

  final SecretVault _vault;

  static String keyName(VoiceProviderKind kind) {
    switch (kind) {
      case VoiceProviderKind.openAiCompatible:
        return 'voice.openai.api_key';
      case VoiceProviderKind.elevenLabs:
        return 'voice.elevenlabs.api_key';
      case VoiceProviderKind.local:
        return 'voice.local.api_key';
    }
  }

  static bool needsApiKey(VoiceProviderKind kind) =>
      kind != VoiceProviderKind.local;

  Future<String?> readApiKey(VoiceProviderKind kind) async {
    if (!needsApiKey(kind)) return null;
    final String? value = await _vault.read(keyName(kind));
    final String trimmed = (value ?? '').trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<bool> hasApiKey(VoiceProviderKind kind) async =>
      await readApiKey(kind) != null;

  Future<void> saveApiKey(VoiceProviderKind kind, String key) async {
    if (!needsApiKey(kind)) {
      throw UnsupportedError('本地语音后端不需要 API Key');
    }
    if (key.trim().isEmpty) {
      throw ArgumentError('API Key 为空，拒绝写入');
    }
    await _vault.write(keyName(kind), key.trim());
  }

  Future<void> deleteApiKey(VoiceProviderKind kind) async {
    if (!needsApiKey(kind)) return;
    await _vault.delete(keyName(kind));
  }
}
