
library;

import 'dart:async';
import 'dart:typed_data';

import '../../services/tts_edge.dart';
import 'voice_provider.dart';

class LocalVoiceProvider implements VoiceProvider {
  LocalVoiceProvider({
    required VoiceProvider stt,
    this.ttsVoice = 'zh-CN-XiaoyiNeural',
  }) : _stt = stt;

  final VoiceProvider _stt;

  final String ttsVoice;

  @override
  VoiceProviderKind get kind => VoiceProviderKind.local;

  @override
  Future<void> checkAvailable() => _stt.checkAvailable();

  @override
  Stream<VoiceEvent> get conversationEvents => _stt.conversationEvents;

  @override
  bool get isListening => _stt.isListening;

  @override
  bool get isSpeaking => _stt.isSpeaking;

  @override
  Future<void> startConversation() => _stt.startConversation();

  @override
  Future<void> stopConversation() => _stt.stopConversation();

  @override
  Future<String> transcribe(Uint8List audio) => _stt.transcribe(audio);

  @override
  Future<Uint8List> synthesize(String text) =>
      EdgeTts.synthesizeMp3(text, voice: ttsVoice);
}
