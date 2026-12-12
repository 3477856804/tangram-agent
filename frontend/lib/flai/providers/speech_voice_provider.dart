import 'dart:async';
import 'dart:typed_data';

import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'voice_provider.dart';

class SpeechToTextVoiceProvider implements VoiceProvider {
  SpeechToTextVoiceProvider({SpeechToText? speech})
      : _speech = speech ?? SpeechToText();

  final SpeechToText _speech;
  final StreamController<VoiceEvent> _events =
      StreamController<VoiceEvent>.broadcast();
  bool _listening = false;

  bool _starting = false;

  bool _retryUsed = false;

  int _session = 0;

  static double normalizeSoundLevelDb(double db) =>
      ((db + 60.0) / 60.0).clamp(0.0, 1.0);

  @override
  VoiceProviderKind get kind => VoiceProviderKind.local;

  @override
  Future<void> checkAvailable() async {}

  @override
  Stream<VoiceEvent> get conversationEvents => _events.stream;

  @override
  bool get isListening => _listening && _speech.isListening;

  @override
  bool get isSpeaking => false;

  @override
  Future<void> startConversation() async {
    if (_listening || _starting) return;
    _starting = true;
    _retryUsed = false;
    final int session = ++_session;
    try {
      final bool available = await _speech.initialize(
        onError: _onSpeechError,
        onStatus: _onSpeechStatus,
      );

      if (session != _session) return;
      if (!available) {
        _events.add(const VoiceError('语音识别不可用：设备无识别器或未授予麦克风权限'));
        return;
      }
      await _listen(session, onDevice: false);
    } on Object catch (e) {
      if (session == _session) {
        _events.add(VoiceError('语音识别初始化失败：$e'));
      }
    } finally {
      _starting = false;
    }
  }

  Future<void> _listen(int session, {required bool onDevice}) async {
    if (session != _session) return;
    _listening = true;
    try {
      await _speech.listen(
        onResult: _onSpeechResult,
        onSoundLevelChange: (double level) {
          if (!_listening) return;
          _events.add(VoiceAmplitude(normalizeSoundLevelDb(level)));
        },

        listenOptions: SpeechListenOptions(
          listenFor: const Duration(minutes: 10),
          pauseFor: const Duration(seconds: 5),
          partialResults: true,
          onDevice: onDevice,
        ),
      );
    } on Object catch (e) {
      _listening = false;
      if (session == _session) {
        _events.add(VoiceError('语音识别启动失败：$e'));
      }
      return;
    }
    if (session != _session) {

      _listening = false;
      try {
        await _speech.stop();
      } catch (_) {

      }
    }
  }

  @override
  Future<void> stopConversation() async {
    ++_session;
    _retryUsed = false;
    if (!_listening) return;
    _listening = false;
    try {
      await _speech.stop();
    } finally {
      _events.add(const VoiceConversationDone());
    }
  }

  void _onSpeechResult(SpeechRecognitionResult result) {

    if (!result.finalResult) return;
    final String text = result.recognizedWords.trim();
    if (text.isEmpty) return;
    _events.add(VoiceTranscript(text));
  }

  void _onSpeechStatus(String status) {

    if (!_listening) return;
    if (status == 'done' || status == 'doneNoResult' || status == 'notListening') {
      _listening = false;
      _events.add(const VoiceConversationDone());
    }
  }

  void _onSpeechError(SpeechRecognitionError error) {
    if (!_listening && !_starting) return;
    _listening = false;
    final String raw = error.errorMsg.toLowerCase();

    if (!_retryUsed &&
        (raw == 'error_client' ||
            raw == 'error_network' ||
            raw == 'error_server')) {
      _retryUsed = true;
      final int session = _session;
      unawaited(Future<void>.delayed(
        const Duration(milliseconds: 350),
        () async {
          if (session != _session) return;
          try {
            await _speech.stop();
          } catch (_) {

          }
          await _listen(session, onDevice: true);
        },
      ));
      return;
    }

    if (error.permanent || _retryUsed) {
      _events.add(VoiceError('语音识别失败：${_friendlyError(raw)}'));
    }
  }

  static String _friendlyError(String raw) {
    switch (raw) {
      case 'error_client':
        return '设备语音识别服务不可用（error_client）。'
            '请确认系统「语音服务 / Google 语音」已启用，或改用文字输入';
      case 'error_network':
        return '语音识别网络不可用（error_network），请检查网络后重试';
      case 'error_permission':
        return '麦克风权限被拒绝（error_permission），请在系统设置中允许';
      case 'error_busy':
        return '语音识别正忙（error_busy），请稍等再试';
      case 'error_no_match':
        return '没有识别到语音（error_no_match），请再说一次';
      case 'error_speech_timeout':
        return '识别超时（error_speech_timeout），请再说一次';
      case 'error_audio':
        return '录音设备不可用（error_audio）';
      default:
        return raw.isEmpty ? '未知错误' : raw;
    }
  }

  @override
  Future<String> transcribe(Uint8List audio) {
    throw UnsupportedError(
      'SpeechToTextVoiceProvider 只支持实时麦克风识别，不支持离线音频转写',
    );
  }

  @override
  Future<Uint8List> synthesize(String text) {
    throw UnsupportedError('SpeechToTextVoiceProvider 不含语音合成功能');
  }
}
