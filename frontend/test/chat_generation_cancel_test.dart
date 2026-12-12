import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tangram/flai/core/models/chat_event.dart';
import 'package:tangram/flai/core/models/chat_request.dart';
import 'package:tangram/flai/core/models/message.dart';
import 'package:tangram/bridge/backend_client.dart';
import 'package:tangram/bridge/bridge_protocol.dart';
import 'package:tangram/flai/providers/ai_provider.dart';
import 'package:tangram/flai/providers/auth_provider.dart';
import 'package:tangram/flai/providers/tangram_ai_provider.dart';
import 'package:tangram/flai/providers/storage_provider.dart';
import 'package:tangram/flai/screens/home_controller.dart';
import 'package:tangram/design/dsh_widgets.dart';

class _CancelableAi implements AiProvider {
  final StreamController<ChatEvent> events = StreamController<ChatEvent>();
  int cancelCalls = 0;
  final Completer<void> cancelled = Completer<void>();

  @override
  Future<void> cancel() async {
    cancelCalls++;
    if (!cancelled.isCompleted) cancelled.complete();
    await events.close();
  }

  @override
  Stream<ChatEvent> streamChat(ChatRequest request) => events.stream;

  @override
  Future<ChatResponse> chat(ChatRequest request) async =>
      ChatResponse(message: request.messages.last);

  @override
  bool get supportsToolUse => true;
  @override
  bool get supportsVision => false;
  @override
  bool get supportsStreaming => true;
  @override
  bool get supportsThinking => false;
}

class _SequentialAi implements AiProvider {
  final List<StreamController<ChatEvent>> turns = <StreamController<ChatEvent>>[];
  int cancelCalls = 0;

  @override
  Future<void> cancel() async {
    cancelCalls++;
    if (turns.isNotEmpty) await turns.last.close();
  }

  @override
  Stream<ChatEvent> streamChat(ChatRequest request) {
    final controller = StreamController<ChatEvent>();
    turns.add(controller);
    return controller.stream;
  }

  @override
  Future<ChatResponse> chat(ChatRequest request) async =>
      ChatResponse(message: request.messages.last);

  @override
  bool get supportsToolUse => true;
  @override
  bool get supportsVision => false;
  @override
  bool get supportsStreaming => true;
  @override
  bool get supportsThinking => false;
}

class _ControlledClient extends BackendClient {
  final Completer<BridgeEnvelope> chatResponse = Completer<BridgeEnvelope>();
  final List<String> topics = <String>[];
  final Completer<void> cancelRequested = Completer<void>();

  @override
  bool get ready => true;

  @override
  Stream<BridgeEnvelope> get onHotPath => const Stream<BridgeEnvelope>.empty();

  @override
  Future<BridgeEnvelope> sendControl(
    String topic,
    Map<String, dynamic> payload,
  ) {
    topics.add(topic);
    if (topic == 'generation_cancel') {
      if (!cancelRequested.isCompleted) cancelRequested.complete();
      return Future<BridgeEnvelope>.value(
        BridgeEnvelope.control(topic, const <String, dynamic>{'ok': true}),
      );
    }
    return chatResponse.future;
  }
}

class _Auth implements AuthProvider {
  @override
  AuthUser? get currentUser => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('停止生成保留已有文本并真实落盘，不显示无回复错误', () async {
    final ai = _CancelableAi();
    final storage = InMemoryStorageProvider();
    final controller = HomeController(
      storage: storage,
      ai: ai,
      auth: _Auth(),
    );

    final sending = controller.sendMessage('讲个故事');
    await Future<void>.delayed(Duration.zero);
    ai.events.add(const TextDelta('已经生成的一半'));
    await Future<void>.delayed(Duration.zero);
    await controller.stopGeneration();
    await sending;

    expect(ai.cancelCalls, 1);
    expect(controller.isStreaming, isFalse);
    expect(controller.messages.last.content, '已经生成的一半');
    expect(controller.messages.last.status, MessageStatus.complete);
    final conversationId = controller.activeConversationId!;
    final saved = await storage.loadMessages(conversationId);
    expect(saved.last.content, '已经生成的一半');
    expect(saved.last.status, MessageStatus.complete);
  });

  test('尚无 token 时停止会移除空助手占位', () async {
    final ai = _CancelableAi();
    final controller = HomeController(
      storage: InMemoryStorageProvider(),
      ai: ai,
      auth: _Auth(),
    );

    final sending = controller.sendMessage('你好');
    await Future<void>.delayed(Duration.zero);
    await controller.stopGeneration();
    await sending;

    expect(controller.messages, hasLength(1));
    expect(controller.messages.single.role, MessageRole.user);
    expect(controller.isStreaming, isFalse);
  });

  test('停止后可立即发送下一轮，新回复正常完成', () async {
    final ai = _SequentialAi();
    final controller = HomeController(
      storage: InMemoryStorageProvider(),
      ai: ai,
      auth: _Auth(),
    );

    final first = controller.sendMessage('第一个问题');
    await Future<void>.delayed(Duration.zero);
    await controller.stopGeneration();
    await first;
    expect(controller.isStreaming, isFalse);

    final second = controller.sendMessage('第二个问题');
    await Future<void>.delayed(Duration.zero);
    ai.turns.last.add(const TextDelta('第二轮完整回答'));
    ai.turns.last.add(const ChatDone());
    await ai.turns.last.close();
    await second;

    expect(ai.turns, hasLength(2));
    expect(ai.cancelCalls, 1);
    expect(controller.isStreaming, isFalse);
    expect(controller.messages.last.content, '第二轮完整回答');
    expect(controller.messages.last.status, MessageStatus.complete);
  });

  test('Provider 停止时独立发送 generation_cancel，不等待 chat 返回', () async {
    final client = _ControlledClient();
    final provider = TangramAiProvider(client: client);
    final request = ChatRequest(
      messages: <Message>[
        Message(
          id: 'u1',
          role: MessageRole.user,
          content: '写一个长故事',
          timestamp: DateTime(2026),
        ),
      ],
    );
    final stream = provider.streamChat(request);
    final done = Completer<void>();
    final subscription = stream.listen(
      (_) {},
      onDone: done.complete,
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(client.topics, contains('agent_command'));

    await provider.cancel().timeout(const Duration(seconds: 2));
    await done.future.timeout(const Duration(seconds: 2));
    expect(client.topics, contains('generation_cancel'));
    expect(client.chatResponse.isCompleted, isFalse);

    client.chatResponse.complete(
      BridgeEnvelope.control(
        'agent_command',
        const <String, dynamic>{'ok': true, 'reply': '迟到回复'},
      ),
    );
    await subscription.cancel();
  });

  testWidgets('生成中停止键使用统一品牌玻璃按钮并可点击', (tester) async {
    var stopped = 0;
    var sent = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DshSendButton(
              enabled: false,
              running: true,
              onStop: () => stopped++,
              onSend: () => sent++,
            ),
          ),
        ),
      ),
    );

    final Finder button = find.byType(DshSendButton);
    final DshSendButton widget = tester.widget(button);
    expect(widget.running, isTrue);
    expect(widget.enabled, isFalse);
    final BoxDecoration decoration = tester
        .widgetList<Container>(
          find.descendant(of: button, matching: find.byType(Container)),
        )
        .map((Container c) => c.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((BoxDecoration d) => d.gradient != null);
    expect(decoration.shape, BoxShape.circle);
    expect(decoration.gradient, isNotNull);
    expect(decoration.boxShadow, isNotNull);

    await tester.tap(button);
    expect(stopped, 1);
    expect(sent, 0);
  });
}
