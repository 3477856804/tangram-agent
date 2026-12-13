import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../providers/voice_provider.dart';

class FlaiVoiceController extends ChangeNotifier {
  final VoiceProvider provider;

  final ValueChanged<String>? onTranscribed;

  final ValueChanged<String>? onError;

  FlaiVoiceController({
    required this.provider,
    this.onTranscribed,
    this.onError,
  }) {
    _subscription = provider.conversationEvents.listen(_onVoiceEvent);
  }

  StreamSubscription<VoiceEvent>? _subscription;

  bool _isRecording = false;
  bool _isTranscribing = false;
  String? _lastTranscript;
  bool _discardNextTranscript = false;

  int _transcriptSeq = 0;

  int get transcriptSeq => _transcriptSeq;

  final ValueNotifier<double> amplitude = ValueNotifier<double>(0.0);

  bool get isRecording => _isRecording;

  bool get isTranscribing => _isTranscribing;

  String? get lastTranscript => _lastTranscript;

  bool get isBusy => _isRecording || _isTranscribing;

  Future<void> startRecording() async {
    if (_isRecording) return;

    _isRecording = true;
    _discardNextTranscript = false;
    _liveTranscript = null;
    amplitude.value = 0.0;
    notifyListeners();

    try {
      await provider.startConversation();
    } catch (e) {
      _isRecording = false;
      notifyListeners();
      onError?.call('Could not start voice recording');
    }
  }

  Future<void> stopRecording() async {
    if (!_isRecording) return;

    _isRecording = false;
    _isTranscribing = true;
    notifyListeners();

    try {
      await provider.stopConversation();
    } catch (e) {
      onError?.call('Could not stop voice recording');
    } finally {
      _isTranscribing = false;
      notifyListeners();
    }
  }

  Future<void> cancelRecording() async {
    if (!_isRecording) return;

    _isRecording = false;

    _discardNextTranscript = true;
    _liveTranscript = null;
    amplitude.value = 0.0;
    notifyListeners();

    try {
      await provider.stopConversation();
    } catch (_) {}
  }

  String? _liveTranscript;
  String? get liveTranscript => _liveTranscript;

  void _onVoiceEvent(VoiceEvent event) {
    switch (event) {
      case VoiceTranscript(:final text, :final partial):
        if (_discardNextTranscript) {
          if (!partial) {
            _discardNextTranscript = false;
            _isTranscribing = false;
          }
          notifyListeners();
          break;
        }
        if (partial) {
          _liveTranscript = text.trim();
          notifyListeners();
          break;
        }
        if (text.trim().isNotEmpty) {
          _liveTranscript = null;
          _lastTranscript = text.trim();
          _transcriptSeq++;
          _isTranscribing = false;
          notifyListeners();
          onTranscribed?.call(text.trim());
        }
      case VoiceAmplitude(:final level):
        amplitude.value = math.min(1.0, math.max(0.0, level));
      case VoiceError(:final message):
        _isRecording = false;
        _isTranscribing = false;
        amplitude.value = 0.0;
        notifyListeners();
        onError?.call(message);
      case VoiceConversationDone():
        _isRecording = false;
        _isTranscribing = false;
        amplitude.value = 0.0;
        notifyListeners();
      case VoiceAudio():
        break;
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    amplitude.dispose();
    super.dispose();
  }
}
