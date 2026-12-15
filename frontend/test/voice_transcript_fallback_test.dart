import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/flai/flows/chat/voice_controller.dart';
import 'package:tangram/flai/providers/voice_provider.dart';

/// 模拟国内 Android 识别器：只回调 partial，stop() 后不再回调 final/done。
/// 这正是「说话了却不转文字」的现场。
class _PartialOnlyProvider implements VoiceProvider {
  final StreamController<VoiceEvent> _events =
      StreamController<VoiceEvent>.broadcast();

  final String partialText;

  _PartialOnlyProvider(this.partialText);

  @override
  Stream<VoiceEvent> get conversationEvents => _events.stream;

  @override
  VoiceProviderKind get kind => VoiceProviderKind.local;

  @override
  Future<void> checkAvailable() async {}

  @override
  Future<String> transcribe(Uint8List audio) async => '';

  @override
  Future<Uint8List> synthesize(String text) async => Uint8List(0);

  @override
  bool isListening = false;

  @override
  bool isSpeaking = false;

  @override
  Future<void> startConversation() async {
    isListening = true;
    _events.add(VoiceTranscript(partialText, partial: true));
  }

  @override
  Future<void> stopConversation() async {
    isListening = false;
    // 故意不发 final / done。
  }

  void close() => _events.close();
}

Future<void> _pumpEvents() =>
    Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  test('停止录音后把最后的 partial 兜底提交为正式转写', () async {
    final _PartialOnlyProvider provider = _PartialOnlyProvider('下午好，帮我查一下天气');
    String? transcribed;
    final FlaiVoiceController controller = FlaiVoiceController(
      provider: provider,
      onTranscribed: (String text) => transcribed = text,
    );

    await controller.startRecording();
    await _pumpEvents();
    expect(controller.liveTranscript, '下午好，帮我查一下天气');
    expect(controller.lastTranscript, isNull);

    await controller.stopRecording();

    expect(controller.lastTranscript, '下午好，帮我查一下天气');
    expect(controller.transcriptSeq, 1);
    expect(transcribed, '下午好，帮我查一下天气');
    expect(controller.liveTranscript, isNull);

    controller.dispose();
    provider.close();
  });

  test('取消录音时不提交 partial', () async {
    final _PartialOnlyProvider provider = _PartialOnlyProvider('这段应当被丢弃');
    String? transcribed;
    final FlaiVoiceController controller = FlaiVoiceController(
      provider: provider,
      onTranscribed: (String text) => transcribed = text,
    );

    await controller.startRecording();
    await _pumpEvents();
    await controller.cancelRecording();

    expect(controller.lastTranscript, isNull);
    expect(controller.transcriptSeq, 0);
    expect(transcribed, isNull);

    controller.dispose();
    provider.close();
  });
}
