import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';

import '../core/models/chat_event.dart';
import '../core/models/chat_request.dart';
import '../core/models/conversation.dart';
import '../core/models/message.dart';
import '../flows/sidebar/sidebar_config.dart';
import '../providers/ai_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/storage_provider.dart';

class HomeController extends ChangeNotifier {
  final StorageProvider storage;
  final AiProvider? ai;
  final AuthProvider auth;

  HomeController({
    required this.storage,
    required this.ai,
    required this.auth,
    this.onError,
  });

  final void Function(String message)? onError;

  List<ConversationItem> _conversations = [];
  List<ConversationItem> get conversations => _conversations;

  List<ConversationItem> _starred = [];
  List<ConversationItem> get starred => _starred;

  String? _activeConversationId;
  String? get activeConversationId => _activeConversationId;

  List<Message> _messages = [];
  List<Message> get messages => _messages;

  bool _isLoadingConversations = false;
  bool get isLoadingConversations => _isLoadingConversations;

  bool _isStreaming = false;
  bool get isStreaming => _isStreaming;
  bool _stopRequested = false;

  // StringBuffer 累积流式文本：Dart 字符串不可变，逐 token 用 += 拼接在
  // 长回复上是 O(n²) 复制；写入改为均摊 O(1)，读取时才一次性 toString。
  final StringBuffer _streamingText = StringBuffer();
  final StringBuffer _streamingThinking = StringBuffer();

  // 流式重绘节流：后端每产出一段文本都会回调，若逐段 notifyListeners，
  // 整条消息列表（含 Markdown 重新解析、代码块布局、滚动跟随）会按
  // token 频率被重建。按「时间间隔 + 累计字符数」合并刷新，最终由
  // _finalizeMessage 用完整 buffer 收尾，不丢任何内容、也不用 Timer。
  static const Duration _kStreamRepaintInterval = Duration(milliseconds: 48);
  static const int _kStreamRepaintChars = 24;
  DateTime _lastStreamRepaint = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastRepaintedLength = 0;
  final Map<String, ToolCall> _pendingToolCalls = {};
  List<Citation> _pendingCitations = [];

  /// 后端 chat_status 真实过程事件（联网检索 / 深度推理），仅在本次流式
  /// 回复期间展示于流式气泡上方；发送新消息或新会话时清空。
  final List<SearchStatus> _streamingStatus = [];
  List<SearchStatus> get streamingStatus =>
      List<SearchStatus>.unmodifiable(_streamingStatus);

  String? _serverChatId;

  UserProfile? _cachedProfile;
  AuthUser? _lastUser;

  UserProfile? get userProfile {
    final user = auth.currentUser;
    if (user == null) return null;
    if (identical(user, _lastUser) && _cachedProfile != null) {
      return _cachedProfile;
    }
    _lastUser = user;
    final name = user.displayName ?? user.email;
    final initials = name.isNotEmpty
        ? name
              .split(' ')
              .map((w) => w.isNotEmpty ? w[0] : '')
              .take(2)
              .join()
              .toUpperCase()
        : '?';
    _cachedProfile = UserProfile(
      name: name,
      email: user.email,
      avatarUrl: user.photoUrl,
      initials: initials,
      workspaceLabel: user.metadata?['defaultOrganizationId']?.toString(),
    );
    return _cachedProfile;
  }

  Future<void> loadConversations() async {
    _isLoadingConversations = true;
    notifyListeners();
    try {
      final results = await Future.wait([
        storage.loadConversations(),
        storage.loadStarredConversations(),
      ]);
      _conversations = results[0].map(_toItem).toList();
      _starred = results[1].map((c) => _toItem(c, isStarred: true)).toList();
    } catch (e) {
      onError?.call('Failed to load conversations');
      debugPrint('Failed to load conversations: $e');
    } finally {
      _isLoadingConversations = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    ai?.cancel();
    super.dispose();
  }

  Future<void> selectConversation(ConversationItem item) async {
    _activeConversationId = item.id;
    _messages = await storage.loadMessages(item.id);
    notifyListeners();
  }

  void newChat() {
    _activeConversationId = null;
    _messages = [];
    _streamingText.clear();
    _streamingThinking.clear();
    _streamingStatus.clear();
    notifyListeners();
  }

  Future<void> starConversation(ConversationItem item) async {
    try {
      if (item.isStarred) {
        await storage.unstarConversation(item.id);
      } else {
        await storage.starConversation(item.id);
      }
      await loadConversations();
    } catch (e) {
      onError?.call('Failed to update star');
      debugPrint('Failed to star conversation: $e');
    }
  }

  Future<void> renameConversation(
    ConversationItem item,
    String newTitle,
  ) async {
    try {
      await storage.renameConversation(item.id, newTitle);
      await loadConversations();
    } catch (e) {
      onError?.call('Failed to rename conversation');
      debugPrint('Failed to rename conversation: $e');
    }
  }

  Future<void> deleteConversation(ConversationItem item) async {
    try {
      await storage.deleteConversation(item.id);
      if (_activeConversationId == item.id) {
        newChat();
      }
      await loadConversations();
    } catch (e) {
      onError?.call('Failed to delete conversation');
      debugPrint('Failed to delete conversation: $e');
      await loadConversations(); // reload to restore UI state
    }
  }

  Future<void> shareConversation(ConversationItem item) async {
    try {
      final messages = await storage.loadMessages(item.id);
      final buffer = StringBuffer()
        ..writeln(item.title)
        ..writeln();
      for (final msg in messages) {
        final role = msg.role == MessageRole.user ? 'You' : 'Assistant';
        buffer.writeln('$role: ${msg.content}');
        buffer.writeln();
      }
      await Share.share(buffer.toString());
    } catch (e) {
      onError?.call('Failed to share conversation');
      debugPrint('Failed to share conversation: $e');
    }
  }

  /// [thinking] / [search] 来自输入区「深度思考 / 智能搜索」胶囊的真实开关，
  /// 随 ChatRequest 透传到 TangramAiProvider，最终进后端 chat payload。
  Future<void> sendMessage(
    String text, {
    bool thinking = false,
    bool search = false,
  }) async {
    if (text.trim().isEmpty || ai == null || _isStreaming) return;

    final isNewConversation = _activeConversationId == null;
    final localConvId = 'local-${DateTime.now().millisecondsSinceEpoch}';

    if (isNewConversation) {
      _activeConversationId = localConvId;
      await storage.saveConversation(
        Conversation(
          id: localConvId,
          title: text.length > 40 ? '${text.substring(0, 40)}...' : text,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        ),
      );
    }

    final userMsg = Message(
      id: '${DateTime.now().millisecondsSinceEpoch}-user',
      role: MessageRole.user,
      content: text,
      timestamp: DateTime.now(),
    );
    _messages = [..._messages, userMsg];
    await storage.saveMessage(_activeConversationId!, userMsg);

    _isStreaming = true;
    _stopRequested = false;
    _streamingText.clear();
    _streamingThinking.clear();
    _lastStreamRepaint = DateTime.now();
    _lastRepaintedLength = 0;
    _pendingToolCalls.clear();
    _pendingCitations = [];
    _streamingStatus.clear();

    final assistantId = '${DateTime.now().millisecondsSinceEpoch}-assistant';
    _messages = [
      ..._messages,
      Message(
        id: assistantId,
        role: MessageRole.assistant,
        content: '',
        timestamp: DateTime.now(),
        status: MessageStatus.streaming,
      ),
    ];
    notifyListeners();

    try {
      final metadata = <String, dynamic>{};
      final serverChatId = _serverChatId;
      if (!isNewConversation && serverChatId != null) {
        metadata['conversationId'] = serverChatId;
      }

      final request = ChatRequest(
        messages: _messages
            .where((m) => m.status != MessageStatus.streaming)
            .toList(),
        metadata: metadata,
        thinking: thinking,
        search: search,
      );

      await for (final event in ai!.streamChat(request)) {
        switch (event) {
          case TextDelta(:final text):
            _streamingText.write(text);
            _maybeRepaintStreaming(assistantId);
          case ThinkingStart():
            break;
          case ThinkingDelta(:final text):
            _streamingThinking.write(text);
            _maybeRepaintStreaming(assistantId);
          case ThinkingEnd():
            break;
          case TextDone() || ChatDone():
            if (_stopRequested) break;
            if (_messages.isNotEmpty &&
                _messages.last.id == assistantId &&
                _messages.last.status == MessageStatus.streaming) {
              if (_streamingText.isEmpty) {
                _finalizeWithError(assistantId, 'No response received');
              } else {
                _finalizeMessage(assistantId);
              }
            }
          case ChatError(:final error):
            _finalizeWithError(assistantId, error.toString());
          case ToolCallStart(:final id, :final name):
            _pendingToolCalls[id] = ToolCall(id: id, name: name, arguments: '');
            _updateStreamingMessage(assistantId);
          case ToolCallDelta(:final id, :final argumentsDelta):
            final existing = _pendingToolCalls[id];
            if (existing != null) {
              _pendingToolCalls[id] = existing.copyWith(
                arguments: existing.arguments + argumentsDelta,
              );
            }
          case ToolCallEnd(:final id):
            final existing = _pendingToolCalls[id];
            if (existing != null) {
              _pendingToolCalls[id] = existing.copyWith(isComplete: true);
              _updateStreamingMessage(assistantId);
            }
          case CitationsReceived(:final citations):
            _pendingCitations.addAll(citations);
            _updateStreamingMessage(assistantId);
          case SearchStatus(:final phase):
            // 同一阶段只保留最新一条（searching → search_done 自然覆盖）。
            _streamingStatus.removeWhere((SearchStatus s) => s.phase == phase);
            _streamingStatus.add(event);
            notifyListeners();
          default:
            break;
        }
      }
    } catch (e) {
      if (!_stopRequested) _finalizeWithError(assistantId, e.toString());
    }

    if (_stopRequested) {
      _finishStoppedMessage(assistantId);
    }
    _isStreaming = false;

    // 本地会话 ID 是唯一真源（PersistentStorageProvider 真实落盘）。
    // 不再从 ai provider 读取不存在的 lastChatId 字段来伪造服务端会话。
    _serverChatId = _activeConversationId;

    if (isNewConversation && _activeConversationId != null) {
      await loadConversations();
    }

    await loadConversations();

    // 不再用固定 2 秒延时伪造「等待后端同步会话」：会话由
    // PersistentStorageProvider 从磁盘真实恢复，不需要定时器假装在等。
    notifyListeners();
  }

  /// 用户停止生成：立即关闭事件订阅并通知原生引擎。已有文本作为部分
  /// 回复保留；一个字都没有时移除空白助手占位，不显示成错误回答。
  Future<void> stopGeneration() async {
    if (!_isStreaming || _stopRequested) return;
    _stopRequested = true;
    notifyListeners();
    await ai?.cancel();
  }

  void _finishStoppedMessage(String assistantId) {
    if (_messages.isEmpty || _messages.last.id != assistantId) return;
    if (_streamingText.toString().trim().isEmpty &&
        _streamingThinking.isEmpty) {
      _messages = _messages
          .where((Message m) => m.id != assistantId)
          .toList(growable: false);
      notifyListeners();
      return;
    }
    _finalizeMessage(assistantId);
  }

  /// 合并高频流式刷新：距上次刷新不足 48ms 且新增不足 24 字符时跳过，
  /// 避免每个 token 都重建整条消息列表。结束时的 finalize 使用完整 buffer，
  /// 因此跳过中间帧不会造成内容缺失，也不需要任何 Timer / 异步回调。
  void _maybeRepaintStreaming(String id) {
    final DateTime now = DateTime.now();
    final int length = _streamingText.length + _streamingThinking.length;
    if (now.difference(_lastStreamRepaint) < _kStreamRepaintInterval &&
        length - _lastRepaintedLength < _kStreamRepaintChars) {
      return;
    }
    _lastStreamRepaint = now;
    _lastRepaintedLength = length;
    _updateStreamingMessage(id);
  }

  void _updateStreamingMessage(String id) {
    if (_messages.isEmpty) return;
    final last = _messages.last;
    if (last.id != id) return;

    _messages = [
      ..._messages.sublist(0, _messages.length - 1),
      last.copyWith(
        content: _streamingText.toString(),
        thinkingContent: _streamingThinking.isNotEmpty
            ? _streamingThinking.toString()
            : null,
        toolCalls: _pendingToolCalls.isNotEmpty
            ? _pendingToolCalls.values.toList()
            : null,
        citations: _pendingCitations.isNotEmpty
            ? _pendingCitations.toList()
            : null,
        processStatuses: _streamingStatus.isNotEmpty
            ? _streamingStatus
                  .map((SearchStatus s) => s.toProcessStatus())
                  .toList()
            : null,
      ),
    ];
    notifyListeners();
  }

  void _finalizeMessage(String id) {
    if (_messages.isEmpty) return;
    final last = _messages.last;
    if (last.id != id) return;

    final msg = last.copyWith(
      content: _streamingText.toString(),
      thinkingContent: _streamingThinking.isNotEmpty
          ? _streamingThinking.toString()
          : null,
      toolCalls: _pendingToolCalls.isNotEmpty
          ? _pendingToolCalls.values.toList()
          : null,
      citations: _pendingCitations.isNotEmpty
          ? _pendingCitations.toList()
          : null,
      processStatuses: _streamingStatus.isNotEmpty
          ? _streamingStatus
                .map((SearchStatus s) => s.toProcessStatus())
                .toList()
          : null,
      status: MessageStatus.complete,
    );
    _messages = [..._messages.sublist(0, _messages.length - 1), msg];

    final convId = _activeConversationId;
    if (convId != null) {
      storage.saveMessage(convId, msg);
    }
    notifyListeners();
  }

  void _finalizeWithError(String id, String error) {
    if (_messages.isEmpty) return;
    final last = _messages.last;
    if (last.id != id) return;

    final errorText = _streamingText.isNotEmpty
        ? _streamingText.toString()
        : error;

    _messages = [
      ..._messages.sublist(0, _messages.length - 1),
      last.copyWith(content: errorText, status: MessageStatus.error),
    ];
    onError?.call(error);
    notifyListeners();
  }

  ConversationItem _toItem(Conversation c, {bool isStarred = false}) {
    return ConversationItem(
      id: c.id,
      title: c.displayTitle,
      preview: c.lastMessage?.content ?? '',
      timestamp: c.updatedAt,
      isStarred: isStarred,
    );
  }
}
