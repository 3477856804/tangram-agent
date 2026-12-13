import 'dart:typed_data';

sealed class VoiceEvent {
  const VoiceEvent();
}

class VoiceTranscript extends VoiceEvent {
  const VoiceTranscript(this.text, {this.partial = false});
  final String text;
  final bool partial;
}

class VoiceAudio extends VoiceEvent {
  const VoiceAudio(this.audio);
  final Uint8List audio;
}

class VoiceAmplitude extends VoiceEvent {
  const VoiceAmplitude(this.level);
  final double level;
}

class VoiceConversationDone extends VoiceEvent {
  const VoiceConversationDone();
}

class VoiceError extends VoiceEvent {
  const VoiceError(this.message);
  final String message;
}

enum VoiceProviderKind {

  local('本地', '无需配置，开箱即用'),

  openAiCompatible('OpenAI 兼容', '需在安全存储中配置 API Key 与 Base URL'),

  elevenLabs('ElevenLabs', '需在安全存储中配置 API Key');

  const VoiceProviderKind(this.label, this.configHint);
  final String label;
  final String configHint;

  static VoiceProviderKind? tryParse(String raw) {
    for (final VoiceProviderKind kind in VoiceProviderKind.values) {
      if (kind.name == raw) return kind;
    }
    return null;
  }
}

class VoiceNotConfiguredException implements Exception {
  VoiceNotConfiguredException(this.providerLabel, this.hint);
  final String providerLabel;
  final String hint;

  @override
  String toString() => '$providerLabel 未配置：$hint';
}

abstract class VoiceStt {
  Future<String> transcribe(Uint8List audio);
}

abstract class VoiceTts {
  Future<Uint8List> synthesize(String text);
}

abstract class VoiceProvider implements VoiceStt, VoiceTts {

  VoiceProviderKind get kind;

  Future<void> checkAvailable();

  @override
  Future<String> transcribe(Uint8List audio);

  @override
  Future<Uint8List> synthesize(String text);

  Future<void> startConversation();

  Future<void> stopConversation();

  Stream<VoiceEvent> get conversationEvents;

  bool get isListening;

  bool get isSpeaking;
}
