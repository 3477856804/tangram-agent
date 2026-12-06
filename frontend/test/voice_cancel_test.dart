import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/flai/flows/chat/voice_controller.dart';
import 'package:tangram/flai/providers/voice_provider.dart';

class _FakeVoice implements VoiceProvider {
  final StreamController<VoiceEvent> _events =
      StreamController<VoiceEvent>.broadcast();
  int stops = 0;

  @override
  VoiceProviderKind get kind => VoiceProviderKind.local;

  @override
  Stream<VoiceEvent> get conversationEvents => _events.stream;

  @override
  bool get isListening => false;

  @override
  bool get isSpeaking => false;

  @override
  Future<void> checkAvailable() async {}

  @override
  Future<String> transcribe(Uint8List audio) async => '';

  @override
  Future<Uint8List> synthesize(String text) async => Uint8List(0);

  @override
  Future<void> startConversation() async {}

  @override
  Future<void> stopConversation() async {
    stops++;
  }

  void emit(VoiceEvent event) => _events.add(event);
}

void main() {
  test('上滑取消后，平台补发的最后一段转写会被丢弃', () async {
    final _FakeVoice provider = _FakeVoice();
    final List<String> transcripts = <String>[];
    final FlaiVoiceController c = FlaiVoiceController(
      provider: provider,
      onTranscribed: transcripts.add,
    );

    await c.startRecording();
    provider.emit(const VoiceTranscript('正常一句'));
    await Future<void>.delayed(Duration.zero);
    expect(transcripts, <String>['正常一句']);

    await c.cancelRecording();
    expect(provider.stops, 1);
    provider.emit(const VoiceTranscript('取消时补发的尾句'));
    await Future<void>.delayed(Duration.zero);
    expect(transcripts, <String>['正常一句']); // 取消的尾句不写入

    // 下一次录音恢复正常接收。
    await c.startRecording();
    provider.emit(const VoiceTranscript('新一句'));
    await Future<void>.delayed(Duration.zero);
    expect(transcripts, <String>['正常一句', '新一句']);

    c.dispose();
    await provider._events.close();
  });
}
