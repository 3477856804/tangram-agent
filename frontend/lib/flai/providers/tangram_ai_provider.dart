import 'dart:async';

import '../../bridge/backend_client.dart';
import '../../bridge/bridge_protocol.dart';
import '../../harness/cloud_error.dart';
import '../../services/agents_store.dart';
import '../../services/model_registry.dart';
import '../../services/persona_store.dart';
import '../../services/presence_store.dart';
import '../core/models/chat_event.dart';
import '../core/models/chat_request.dart';
import '../core/models/message.dart';
import 'ai_provider.dart';

class TangramAiProvider implements AiProvider {
  TangramAiProvider({
    required this.client,

    this.timeout = const Duration(minutes: 10),
  });

  final BackendClient client;
  final Duration timeout;

  ModelRegistry? registry;

  PersonaStore? persona;

  PresenceStore? presence;

  StreamSubscription<BridgeEnvelope>? _active;
  StreamController<ChatEvent>? _activeController;
  int _sequence = 0;
  bool _cancelled = false;

  @override
  bool get supportsStreaming => true;

  @override
  bool get supportsToolUse => true;

  @override
  bool get supportsVision => false;

  @override
  bool get supportsThinking => false;

  String _textOf(dynamic payload) {
    if (payload is String) return payload;
    if (payload is Map) {
      final dynamic value =
          payload['token'] ??
          payload['text'] ??
          payload['reply'] ??
          payload['answer'] ??
          payload['content'];
      if (value is String) return value;
    }
    return '';
  }

  String _promptOf(ChatRequest request) {
    for (final Message message in request.messages.reversed) {
      if (message.role == MessageRole.user) return message.content;
    }
    return request.messages.isEmpty ? '' : request.messages.last.content;
  }

  String _friendlyCloudError(String raw) => friendlyCloudError(raw);

  Map<String, dynamic> _payload(ChatRequest request, String system) {
    final Map<String, dynamic> modelParams =
        registry?.chatParams() ?? <String, dynamic>{};
    return <String, dynamic>{
      'action': 'chat',
      'text': _promptOf(request),
      'model': request.model ?? '',
      'stream': request.stream ?? true,

      'thinking': request.thinking,
      'search': request.search,
      'messages': request.messages
          .map(
            (Message m) => <String, dynamic>{
              'id': m.id,
              'role': m.role.name,
              'content': m.content,
              'timestamp': m.timestamp.toIso8601String(),
            },
          )
          .toList(growable: false),
      'tools': (request.tools ?? <ToolDefinition>[])
          .map(
            (ToolDefinition t) => <String, dynamic>{
              'name': t.name,
              'description': t.description,
              'parameters': t.parameters,
            },
          )
          .toList(growable: false),
      'temperature': persona?.temperature ?? request.temperature ?? 0.7,
      'max_tokens': persona?.maxTokens ?? request.maxTokens ?? 2048,
      'top_p': persona?.topP ?? 0.9,
      'system': system,
      'metadata': <String, dynamic>{...?request.metadata, 'seq': _sequence++},
      ...modelParams,
    };
  }

  Future<String> _systemWithAgents() async {
    final String base = persona?.systemPrompt ?? '';
    final String agents = await AgentsStore.enabledSystemPromptBlock();
    final String presenceBlock = presence?.summaryBlock() ?? '';
    final List<String> parts = <String>[];
    if (base.isNotEmpty) parts.add(base);
    if (agents.isNotEmpty) parts.add(agents);
    if (presenceBlock.isNotEmpty) parts.add(presenceBlock);
    return parts.join('\n\n');
  }

  @override
  Stream<ChatEvent> streamChat(ChatRequest request) {
    late StreamController<ChatEvent> controller;
    StreamSubscription<BridgeEnvelope>? subscription;
    bool emitted = false;
    bool closed = false;
    bool replyRecorded = false;
    final StringBuffer buffer = StringBuffer();

    void emit(ChatEvent event) {
      if (!closed && !controller.isClosed) controller.add(event);
    }

    void detach() {
      if (identical(_activeController, controller)) _activeController = null;
    }

    Future<void> finish() async {
      if (closed) return;
      closed = true;
      await subscription?.cancel();
      if (_active == subscription) _active = null;
      detach();
      emit(const ChatDone());
      if (!controller.isClosed) await controller.close();
    }

    Future<void> start() async {
      _cancelled = false;

      final String prompt = _promptOf(request);
      if (prompt.trim().isNotEmpty) {
        presence?.recordUserMessage(prompt);
      }

      subscription = client.onHotPath.listen((BridgeEnvelope env) {
        if (env.topic == 'tool_call_start' ||
            env.topic == 'tool_call_delta' ||
            env.topic == 'tool_call_end') {
          final dynamic p = env.payload;
          if (p is Map) {
            final String id = (p['id'] ?? '').toString();
            if (id.isNotEmpty) {
              if (env.topic == 'tool_call_start') {
                emit(
                  ToolCallStart(id: id, name: (p['name'] ?? 'tool').toString()),
                );
                final String args = (p['arguments'] ?? '').toString();
                if (args.isNotEmpty) {
                  emit(ToolCallDelta(id: id, argumentsDelta: args));
                }
              } else if (env.topic == 'tool_call_delta') {
                final String args = (p['arguments_delta'] ?? '').toString();
                if (args.isNotEmpty) {
                  emit(ToolCallDelta(id: id, argumentsDelta: args));
                }
              } else {
                emit(ToolCallEnd(id: id));
              }
            }
          }
          return;
        }
        if (env.topic == 'chat_status') {
          final dynamic p = env.payload;
          if (p is Map) {
            final String phase = (p['phase'] ?? '').toString();
            if (phase.isEmpty) return;
            final List<Map<String, String>> results = <Map<String, String>>[];
            final dynamic rawResults = p['results'];
            if (rawResults is List) {
              for (final dynamic r in rawResults) {
                if (r is Map) {
                  results.add(<String, String>{
                    'title': (r['title'] ?? '').toString(),
                    'url': (r['url'] ?? '').toString(),
                  });
                }
              }
            }
            emit(
              SearchStatus(
                phase: phase,
                query: p['query']?.toString(),
                results: results,
                points: p['points']?.toString(),
              ),
            );
          }
          return;
        }
        if (env.topic != 'stream_token') return;
        final String token = _textOf(env.payload);
        if (token.isEmpty) return;
        final bool thinking =
            env.payload is Map && env.payload['thinking'] == true;
        if (thinking) {
          emit(ThinkingDelta(token));
          return;
        }
        emitted = true;
        buffer.write(token);
        emit(TextDelta(token));
      });
      _active = subscription;
      try {
        final Map<String, dynamic> payload = _payload(
          request,
          await _systemWithAgents(),
        );
        final BridgeEnvelope response = await client
            .sendControl('agent_command', payload)
            .timeout(timeout);
        if (_cancelled || closed) return;
        if (!emitted) {
          final Map<String, dynamic>? payloadMap = response.payload is Map
              ? response.payload as Map<String, dynamic>
              : null;

          if (payloadMap != null && payloadMap['ok'] == false) {
            final err = (payloadMap['error'] ?? '后端返回失败').toString();
            emit(
              ChatError(
                StateError(_friendlyCloudError(err)),
                StackTrace.current,
              ),
            );
            await finish();
            return;
          }
          final String reply = _textOf(response.payload);

          final runes = reply.runes.toList();

          const int chunk = 512;
          for (var i = 0; i < runes.length; i += chunk) {
            if (closed || _cancelled) break;
            final end = (i + chunk > runes.length) ? runes.length : i + chunk;
            final piece = String.fromCharCodes(runes.sublist(i, end));
            buffer.write(piece);
            emit(TextDelta(piece));
          }
        }
        emit(TextDone(buffer.toString()));
        if (!replyRecorded && buffer.isNotEmpty) {
          replyRecorded = true;
          presence?.recordAssistantReply(buffer.toString());
        }
        await finish();
      } catch (error, stack) {
        if (_cancelled || closed) return;
        emit(
          ChatError(StateError(_friendlyCloudError(error.toString())), stack),
        );
        await finish();
      }
    }

    controller = StreamController<ChatEvent>(
      onListen: start,
      onCancel: () async {
        _cancelled = true;
        closed = true;
        await subscription?.cancel();
        if (_active == subscription) _active = null;
        detach();
      },
    );
    _activeController = controller;
    return controller.stream;
  }

  @override
  Future<ChatResponse> chat(ChatRequest request) async {
    final StringBuffer buffer = StringBuffer();
    await for (final ChatEvent event in streamChat(request)) {
      if (event is TextDelta) buffer.write(event.text);
    }
    return ChatResponse(
      message: Message(
        id: 'assistant_${DateTime.now().microsecondsSinceEpoch}',
        role: MessageRole.assistant,
        content: buffer.toString(),
        timestamp: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> cancel() async {
    final bool firstCancel = !_cancelled;
    _cancelled = true;
    if (firstCancel) {
      final Future<BridgeEnvelope> request = client.sendControl(
        'generation_cancel',
        const <String, dynamic>{},
      );
      unawaited(
        request.catchError((Object _) {
          return BridgeEnvelope.control(
            'generation_cancel',
            const <String, dynamic>{'ok': false},
            '',
            '',
          );
        }),
      );
    }
    await _active?.cancel();
    _active = null;
    final StreamController<ChatEvent>? controller = _activeController;
    _activeController = null;
    if (controller != null && !controller.isClosed) {
      await controller.close();
    }
  }

  Future<void> dispose() async {
    await cancel();
  }
}
