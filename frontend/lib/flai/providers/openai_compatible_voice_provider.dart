
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'voice_credentials.dart';
import 'voice_provider.dart';

class OpenAiCompatibleVoiceProvider implements VoiceProvider {
  OpenAiCompatibleVoiceProvider({
    required VoiceCredentials credentials,
    required this.baseUrl,
    http.Client? client,
    this.sttModel = 'whisper-1',
    this.ttsModel = 'tts-1',
    this.ttsVoice = 'alloy',
    this.language,
    this.allowEmptyApiKey = false,
  })  : _credentials = credentials,
        _client = client ?? http.Client(),
        _ownsClient = client == null;

  factory OpenAiCompatibleVoiceProvider.kokoro({
    required VoiceCredentials credentials,
    String baseUrl = kokoroDefaultBaseUrl,
    http.Client? client,
    String ttsModel = kokoroDefaultModel,
    String ttsVoice = kokoroDefaultVoice,
    String? language,
  }) => OpenAiCompatibleVoiceProvider(
    credentials: credentials,
    baseUrl: baseUrl,
    client: client,
    ttsModel: ttsModel,
    ttsVoice: ttsVoice,
    language: language,
    allowEmptyApiKey: true,
  );

  static const String kokoroDefaultBaseUrl = 'http://localhost:8880/v1';

  static const String kokoroDefaultModel = 'kokoro';

  static const String kokoroDefaultVoice = 'af_heart';

  final VoiceCredentials _credentials;

  final String baseUrl;
  final String sttModel;
  final String ttsModel;
  final String ttsVoice;

  final String? language;

  final bool allowEmptyApiKey;

  final http.Client _client;
  final bool _ownsClient;

  static const Duration _timeout = Duration(seconds: 90);

  final StreamController<VoiceEvent> _events =
      StreamController<VoiceEvent>.broadcast();

  @override
  VoiceProviderKind get kind => VoiceProviderKind.openAiCompatible;

  @override
  Future<void> checkAvailable() async {
    if (baseUrl.trim().isEmpty) {
      throw VoiceNotConfiguredException(
        VoiceProviderKind.openAiCompatible.label,
        '未配置 Base URL',
      );
    }
    if (!allowEmptyApiKey && !await _credentials.hasApiKey(kind)) {
      throw VoiceNotConfiguredException(
        VoiceProviderKind.openAiCompatible.label,
        '未在安全存储中配置 API Key',
      );
    }
  }

  Future<String?> _apiKey() async {
    final String? key = await _credentials.readApiKey(kind);
    if (key == null && !allowEmptyApiKey) {
      throw VoiceNotConfiguredException(
        VoiceProviderKind.openAiCompatible.label,
        '未在安全存储中配置 API Key',
      );
    }
    return key;
  }

  String get _base => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  @override
  Stream<VoiceEvent> get conversationEvents => _events.stream;

  @override
  bool get isListening => false;

  @override
  bool get isSpeaking => false;

  @override
  Future<void> startConversation() {
    throw UnsupportedError(
      'OpenAI 兼容后端不支持实时语音会话（无麦克风流式链路），'
      '请用 transcribe / synthesize，或切换回本地语音',
    );
  }

  @override
  Future<void> stopConversation() async {}

  @override
  Future<String> transcribe(Uint8List audio) async {
    final String? key = await _apiKey();
    if (audio.isEmpty) throw ArgumentError('待转写音频为空');
    final Uri uri = Uri.parse('$_base/audio/transcriptions');
    final http.MultipartRequest req = http.MultipartRequest('POST', uri)
      ..fields['model'] = sttModel
      ..files.add(http.MultipartFile.fromBytes(
        'file',
        audio,
        filename: 'audio.wav',
      ));

    if (key != null) req.headers['Authorization'] = 'Bearer $key';
    if (language != null && language!.trim().isNotEmpty) {
      req.fields['language'] = language!.trim();
    }
    final http.StreamedResponse resp;
    try {
      resp = await _client.send(req).timeout(_timeout);
    } on TimeoutException {
      throw TimeoutException('语音转写超时（${_timeout.inSeconds}s）');
    }
    final String body = await resp.stream.transform(utf8.decoder).join();
    if (resp.statusCode != 200) {
      throw StateError('语音转写失败：HTTP ${resp.statusCode}');
    }
    final Object? decoded = jsonDecode(body);
    final String text =
        decoded is Map ? '${decoded['text'] ?? ''}'.trim() : '';
    if (text.isEmpty) throw StateError('语音转写返回空文字');
    return text;
  }

  @override
  Future<Uint8List> synthesize(String text) async {
    final String? key = await _apiKey();
    if (text.trim().isEmpty) throw ArgumentError('合成文本为空');
    final Uri uri = Uri.parse('$_base/audio/speech');

    final Map<String, String> headers = <String, String>{
      'Content-Type': 'application/json',
    };
    if (key != null) headers['Authorization'] = 'Bearer $key';
    final http.Response resp;
    try {
      resp = await _client
          .post(
            uri,
            headers: headers,
            body: jsonEncode(<String, dynamic>{
              'model': ttsModel,
              'input': text,
              'voice': ttsVoice,
              'response_format': 'mp3',
            }),
          )
          .timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw TimeoutException('语音合成超时（60s）');
    }
    if (resp.statusCode != 200) {
      throw StateError('语音合成失败：HTTP ${resp.statusCode}');
    }
    if (resp.bodyBytes.isEmpty) throw StateError('语音合成返回空音频');
    return resp.bodyBytes;
  }

  Future<void> dispose() async {
    await _events.close();
    if (_ownsClient) _client.close();
  }
}
