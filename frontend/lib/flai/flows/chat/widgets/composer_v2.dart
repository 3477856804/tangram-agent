import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../design/dsh_motion.dart';
import '../../../../design/dsh_tokens.dart';
import '../../../../design/dsh_widgets.dart';
import '../../../../design/tga_glass.dart';
import '../../../../design/tga_glass_controls.dart';
import '../../../../services/background_store.dart';
import '../../../../services/model_registry.dart';
import '../../../../services/persona_store.dart';
import '../../../../services/audio_transcribe_service.dart';
import '../../../../ui/i18n/tga_strings.dart';
import '../chat_experience_config.dart';
import 'attachment_menu.dart';
import 'attachment_picker.dart';
import 'model_selector_sheet.dart';

typedef FlaiSendHandler =
    void Function(String text, bool thinking, bool search);

enum _VoiceFinish {
    send,

    insert,

    none,
}

class FlaiComposerV2 extends StatefulWidget {
  final ChatExperienceConfig config;

  final FlaiSendHandler onSend;

  final bool isStreaming;
  final VoidCallback? onStop;

  final String? currentModelId;

  final ValueChanged<ModelOption>? onModelChanged;

  final VoidCallback? onVoiceStart;

  final VoidCallback? onVoiceStop;

  final VoidCallback? onVoiceCancel;

  final VoidCallback? onCall;

  final bool isRecording;

  final bool isTranscribing;

  final String? voiceTranscript;

  final String? liveTranscript;

  final int voiceTranscriptSeq;

  final ValueListenable<double>? amplitude;

  const FlaiComposerV2({
    super.key,
    required this.config,
    required this.onSend,
    this.isStreaming = false,
    this.onStop,
    this.currentModelId,
    this.onModelChanged,
    this.onVoiceStart,
    this.onVoiceStop,
    this.onVoiceCancel,
    this.onCall,
    this.isRecording = false,
    this.isTranscribing = false,
    this.voiceTranscript,
    this.liveTranscript,
    this.voiceTranscriptSeq = 0,
    this.amplitude,
  });

  @override
  State<FlaiComposerV2> createState() => _FlaiComposerV2State();
}

class _FlaiComposerV2State extends State<FlaiComposerV2> {
  final TextEditingController _textController = TextEditingController();
  final List<PickedAttachment> _pendingAttachments = <PickedAttachment>[];

  final ValueNotifier<bool> _hasText = ValueNotifier<bool>(false);

  final FocusNode _focusNode = FocusNode();
  bool _focused = false;

    final GlobalKey _modelEntryKey = GlobalKey();

  bool _voiceCancelArmed = false;

    bool _voiceTranscribeArmed = false;

        _VoiceFinish _voiceFinish = _VoiceFinish.none;

  bool _holdVoiceActive = false;

    bool _voiceMode = false;

  int _appliedTranscriptSeq = 0;

  final AudioTranscribeService _asr = AudioTranscribeService();
  bool _audioTranscribing = false;
  String? _audioNotice;

  bool _deepThink = false;
  bool _smartSearch = false;

  static const String _kPrefDeepThink = 'tga.deepThink';
  static const String _kPrefSmartSearch = 'tga.smartSearch';

  Future<void> _restoreToggles() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      setState(() {
        _deepThink = prefs.getBool(_kPrefDeepThink) ?? _deepThink;
        _smartSearch = prefs.getBool(_kPrefSmartSearch) ?? _smartSearch;
      });
    } on Object {}
  }

  Future<void> _persistToggles() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kPrefDeepThink, _deepThink);
      await prefs.setBool(_kPrefSmartSearch, _smartSearch);
    } on Object {}
  }

  void _toggleDeepThink() {
    setState(() => _deepThink = !_deepThink);
    _persistToggles();
  }

  void _toggleSmartSearch() {
    setState(() => _smartSearch = !_smartSearch);
    _persistToggles();
  }

  @override
  void initState() {
    super.initState();
    _restoreToggles();
    _textController.addListener(() {
      final bool has = _textController.text.trim().isNotEmpty;
      if (has != _hasText.value) _hasText.value = has;
    });
    _focusNode.addListener(() {
      final bool value = _focusNode.hasFocus;
      if (_focused != value) setState(() => _focused = value);
    });
  }

  @override
  void didUpdateWidget(FlaiComposerV2 oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.voiceTranscriptSeq < _appliedTranscriptSeq) {
      _appliedTranscriptSeq = 0;
    }

    if (widget.voiceTranscriptSeq > _appliedTranscriptSeq &&
        widget.voiceTranscript != null &&
        widget.voiceTranscript!.isNotEmpty) {
      _appliedTranscriptSeq = widget.voiceTranscriptSeq;

      final _VoiceFinish finish = _voiceFinish;
            _voiceFinish = _VoiceFinish.none;

            if (finish == _VoiceFinish.none) return;

      final String incoming = widget.voiceTranscript!.trim();
      final String existing = _textController.text.trim();
      if (existing.isEmpty) {
        _textController.text = incoming;
      } else if (!existing.endsWith(incoming)) {
        _textController.text = '$existing $incoming';
      }
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
      _hasText.value = true;

      if (finish == _VoiceFinish.send) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (_voiceMode) setState(() => _voiceMode = false);
          _handleSend();
        });
      } else {
                if (_voiceMode) setState(() => _voiceMode = false);
        _focusNode.requestFocus();
      }
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    _hasText.dispose();
    _focusNode.dispose();
    _asr.dispose();
    super.dispose();
  }

  void _handleSend() {
    final String text = _textController.text.trim();
    if (text.isEmpty && _pendingAttachments.isEmpty) return;

    final String payload = _composePayload(text);
    _textController.clear();
    if (_pendingAttachments.isNotEmpty) {
      setState(() => _pendingAttachments.clear());
    }

    widget.onSend(payload, _deepThink, _smartSearch);
  }

  String _composePayload(String text) {
    if (_pendingAttachments.isEmpty) return text;
    final buf = StringBuffer();
    if (text.isNotEmpty) buf.writeln(text);
    for (final PickedAttachment a in _pendingAttachments) {
      final String size = a.sizeBytes == null
          ? '大小未知'
          : _humanSize(a.sizeBytes!);

      if (a.mimeType?.startsWith('image/') == true && a.file.existsSync()) {
        buf.writeln('[图片] ${a.file.path}');
        continue;
      }
      buf.writeln('[附件] ${a.name}（${a.mimeType ?? '未知类型'}，$size）');
      final String? content = _readTextAttachment(a);
      if (content != null) {
        buf.writeln('--- 文件内容 ---');
        buf.writeln(content);
        buf.writeln('--- 内容结束 ---');
      } else {
        buf.writeln('（二进制或不可解码附件：仅登记元信息，不伪造文本内容。）');
      }
    }
    return buf.toString().trim();
  }

  static const Set<String> _textExtensions = <String>{
    '.txt',
    '.md',
    '.json',
    '.yaml',
    '.yml',
    '.csv',
    '.log',
    '.dart',
    '.py',
    '.js',
    '.ts',
    '.xml',
    '.html',
    '.css',
    '.sh',
    '.toml',
    '.ini',
    '.conf',
  };

  String? _readTextAttachment(PickedAttachment a) {
    final String lower = a.name.toLowerCase();
    final bool isText =
        a.mimeType?.startsWith('text/') == true ||
        _textExtensions.any(lower.endsWith);
    if (!isText) return null;
    try {
      final File file = a.file;
      if (!file.existsSync()) return null;
      final List<int> data = file.readAsBytesSync();
      if (data.length > 256 * 1024) return null;
      final String decoded = utf8.decode(data);
      return decoded.length > 8000
          ? '${decoded.substring(0, 8000)}\n…（内容已截断至 8000 字符）'
          : decoded;
    } on Object {
      return null;
    }
  }

  String _humanSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _openAttachmentMenu() async {
    await showAttachmentMenu(
      context: context,
      config: widget.config.composerConfig,
      onAttachmentPicked: (PickedAttachment picked) {
        setState(() => _pendingAttachments.add(picked));
      },
      onAudioPicked: _handleAudioForTranscription,
      onCall: widget.onCall,
    );
  }

  Future<void> _handleAudioForTranscription(PickedAttachment audio) async {
    setState(() {
      _audioTranscribing = true;
      _audioNotice = '正在转写「${audio.name}」…';
    });
    try {
      final TranscriptionResult result = await _asr.transcribeFile(audio.path);
      if (!mounted) return;

      final String existing = _textController.text.trim();
      _textController.text = existing.isEmpty
          ? result.text
          : '$existing\n${result.text}';
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
      setState(() {
        _audioTranscribing = false;
        _audioNotice = '已从录音提取文字，可编辑后发送。';
      });
    } on TranscriptionException catch (e) {
      if (!mounted) return;
      setState(() {
        _audioTranscribing = false;
        _audioNotice = '转写失败：${e.message}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _audioTranscribing = false;
        _audioNotice = '转写失败：$e';
      });
    }
  }

  List<ModelOption> _optionsOf(BuildContext context, ModelRegistry r) {
    final ModelEntry? rollback = r.rollbackModel;
    return <ModelOption>[
      if (rollback != null)
        ModelOption(
          id: rollback.id,
          name: '回滚到 ${rollback.displayName}',
          description: '恢复最近一次切换前的本地权重',
          icon: Icons.history_rounded,
          group: '最近切换',
          isRollback: true,
        ),
      ...r.entries.map((ModelEntry e) {
        final String group = e.builtin
            ? context.t('home.modelGroupBuiltin', zh: '内置')
            : (e.kind == ModelKind.cloud
                  ? context.t('home.modelGroupCloud', zh: '云端模型（API）')
                  : context.t('home.modelGroupLocal', zh: '本地模型（权重）'));
        final IconData icon = e.builtin
            ? Icons.bolt_rounded
            : (e.kind == ModelKind.cloud
                  ? Icons.cloud_outlined
                  : Icons.storage_outlined);
        return ModelOption(
          id: e.id,
          name: e.displayName,
          description: e.subtitle,
          icon: icon,
          group: group,
        );
      }),
    ];
  }

  Future<void> _openModelSelector() async {
    final ModelRegistry registry = context.read<ModelRegistry>();
    final PersonaStore persona = context.read<PersonaStore>();

    await registry.refresh();
    if (!mounted) return;

        Rect? anchor;
    final RenderBox? box =
        _modelEntryKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final Offset topLeft = box.localToGlobal(Offset.zero);
      anchor = topLeft & box.size;
    }

    final ModelOption? model = await showModelSelector(
      context: context,
      models: _optionsOf(context, registry),
      currentModelId: registry.selectedId,
      anchor: anchor,
    );
    if (model == null || !mounted) return;

    await registry.setSelected(model.id);
    if (!mounted) return;

    setState(() {});
    persona.setSelectedModelId(model.id);
    widget.onModelChanged?.call(model);
  }

  void _handleMicTap() {
            HapticFeedback.selectionClick();
    _focusNode.unfocus();
    setState(() => _voiceMode = true);
  }

  void _exitVoiceMode() {
    if (!_voiceMode) return;
        if (widget.isRecording) widget.onVoiceCancel?.call();
    _voiceFinish = _VoiceFinish.none;
    setState(() => _voiceMode = false);
    _focusNode.requestFocus();
  }

  void _holdStart(LongPressStartDetails _) {
    _focusNode.unfocus();
    _voiceFinish = _VoiceFinish.send;
    setState(() {
      _voiceCancelArmed = false;
      _voiceTranscribeArmed = false;
      _holdVoiceActive = true;
    });
    if (!widget.isRecording) widget.onVoiceStart?.call();
  }

  void _holdMove(LongPressMoveUpdateDetails details) {
    final double dy = details.offsetFromOrigin.dy;
        final bool cancelArmed = dy < -64;
    final bool transcribeArmed = !cancelArmed && dy > 64;
    if (cancelArmed == _voiceCancelArmed &&
        transcribeArmed == _voiceTranscribeArmed) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _voiceCancelArmed = cancelArmed;
      _voiceTranscribeArmed = transcribeArmed;
    });
  }

  void _holdEnd(LongPressEndDetails _) {
    if (_voiceCancelArmed) {
      _voiceFinish = _VoiceFinish.none;
      widget.onVoiceCancel?.call();
    } else {
      _voiceFinish = _voiceTranscribeArmed
          ? _VoiceFinish.insert
          : _VoiceFinish.send;
      widget.onVoiceStop?.call();
    }
    setState(() {
      _voiceCancelArmed = false;
      _voiceTranscribeArmed = false;
      _holdVoiceActive = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);

    context.watch<PersonaStore>();
    final background = context.watch<BackgroundStore?>();
    final glass =
        (background?.enabled ?? true) && !MediaQuery.highContrastOf(context);

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyM, control: true):
            _openModelSelector,
        const SingleActivator(LogicalKeyboardKey.keyM, meta: true):
            _openModelSelector,
      },
      child: Transform.translate(
        offset: const Offset(0, DshComposerSpec.translateY),

        child: ClipRRect(
          borderRadius: BorderRadius.circular(DshComposerSpec.radius),
          child: BackdropFilter(
            enabled: glass,
            filter: TgaGlass.glassFilter(
              TgaGlass.defaultBlurSigma,
              TgaGlass.defaultSaturation,
            ),
            child: AnimatedContainer(
              duration: DshMotion.reduced(context)
                  ? Duration.zero
                  : DshMotion.fast,
              curve: DshMotion.standard,
              decoration: glass
                  ? TgaGlass.panel(
                      context,
                      radius: DshComposerSpec.radius,
                      borderColor: _focused ? c.brandPrimary : null,
                    )
                  : BoxDecoration(
                      color: c.bgBase,
                      borderRadius: BorderRadius.circular(
                        DshComposerSpec.radius,
                      ),
                      border: Border.all(color: c.borderL2),
                    ),
              padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (_pendingAttachments.isNotEmpty)
                    _AttachmentPreviewRow(
                      attachments: _pendingAttachments,
                      onRemove: (int index) {
                        setState(() => _pendingAttachments.removeAt(index));
                      },
                    ),
                  if (_audioNotice != null) _buildAudioNotice(c),
                  if (_voiceMode)
                    _buildHoldToTalkRow(c)
                  else if ((widget.isRecording && !_holdVoiceActive) ||
                      widget.isTranscribing)
                    _buildRecordingRow(c)
                  else ...<Widget>[_buildEditorRow(c), _buildFeatureRow(c)],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAudioNotice(DshPalette c) {
    final bool isError = _audioNotice!.startsWith('转写失败');
    final Color fg = isError ? c.link : c.labelSecondary;
    return Semantics(
      liveRegion: true,
      label: _audioNotice,
      child: Padding(
        padding: const EdgeInsets.only(bottom: DshSpace.x8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            if (_audioTranscribing)
              SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.brandPrimary,
                ),
              )
            else
              Icon(
                isError ? Icons.error_outline : Icons.audiotrack_rounded,
                size: 15,
                color: fg,
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _audioNotice!,
                style: TextStyle(fontSize: 12, color: fg),
              ),
            ),
            if (!_audioTranscribing)
              GestureDetector(
                onTap: () => setState(() => _audioNotice = null),
                behavior: HitTestBehavior.opaque,
                child: Icon(Icons.close, size: 14, color: c.labelTertiary),
              ),
          ],
        ),
      ),
    );
  }

  Widget _roundGlyphButton(
    DshPalette c, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: TgaGlassTooltip(
        message: label,
        child: TgaGlassIconButton(
          icon: icon,
          onTap: onTap,
          tooltip: null,
          expanded: active,
          size: 32,
          iconSize: 18,
          foreground: active ? c.business : c.labelPrimary,
          background: active ? c.businessTertiary : null,
        ),
      ),
    );
  }

  Widget _roundMicButton(DshPalette c) {
    return Semantics(
      button: true,
      label: widget.isRecording
          ? context.t('home.stopRecording', zh: '停止录音')
          : context.t('home.voiceInput', zh: '按住说话'),
      child: TgaGlassIconButton(
        icon: widget.isRecording ? Icons.graphic_eq_rounded : Icons.mic_rounded,
                        onTap: _handleMicTap,
        tooltip: null,
        expanded: widget.isRecording,
        size: 32,
        iconSize: 17,
        foreground: widget.isRecording ? c.business : c.labelPrimary,
        background: widget.isRecording ? c.businessTertiary : null,
      ),
    );
  }

        Widget _buildHoldToTalkRow(DshPalette c) {
    final bool active = _holdVoiceActive;
            const double keyboardSlot = 48;
            return Padding(
      padding: const EdgeInsets.fromLTRB(6, 3, 6, 3),
      child: AnimatedContainer(
        duration: DshMotion.reduced(context) ? Duration.zero : DshMotion.fast,
        height: 44,
                                decoration: BoxDecoration(
          color: active ? c.brandPrimary.withValues(alpha: 0.10) : null,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(
          children: <Widget>[
                        const SizedBox(width: keyboardSlot),
            Expanded(
              child: Semantics(
                button: true,
                label: context.t('home.holdToTalk', zh: '按住说话'),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPressStart: _holdStart,
                  onLongPressMoveUpdate: _holdMove,
                  onLongPressEnd: _holdEnd,
                  onTap: () {
                                        HapticFeedback.selectionClick();
                    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                      TgaGlassSnackBar(
                        content: Text(
                          context.t(
                            'home.holdToTalkHint',
                            zh: '请按住说话，松开发送 · 上滑取消 · 下滑转文字',
                          ),
                        ),
                        duration: const Duration(milliseconds: 1200),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  },
                  child: SizedBox(
                    height: 44,
                    child: Center(
                      child: active
                          ? Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: _InlineWaveform(
                                color: c.business,
                                dim: c.labelCaption,
                                amplitude: widget.amplitude,
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.mic_rounded,
                                  size: 16,
                                  color: c.labelPrimary,
                                ),
                                const SizedBox(width: DshSpace.x8),
                                Text(
                                  context.t('home.holdToTalk', zh: '按住 说话'),
                                  style: DshType.body15.copyWith(
                                    color: c.labelPrimary,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
                        SizedBox(
              width: keyboardSlot,
              child: Semantics(
                button: true,
                label: context.t('home.keyboard', zh: '切换键盘'),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _exitVoiceMode,
                  child: Center(
                    child: Icon(
                      Icons.keyboard_rounded,
                      size: 20,
                      color: c.labelPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEditorRow(DshPalette c) {
    return ValueListenableBuilder<bool>(
      valueListenable: _hasText,
      builder: (BuildContext context, bool hasText, Widget? _) {
        final bool canSend = hasText || _pendingAttachments.isNotEmpty;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            _roundGlyphButton(
              c,
              icon: Icons.add_rounded,
              label: context.t('home.attach', zh: '添加附件'),
              onTap: _openAttachmentMenu,
            ),
            const SizedBox(width: DshSpace.x6),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: DshComposerSpec.editorMinHeight,
                ),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    AnimatedContainer(
                      duration: DshMotion.reduced(context)
                          ? Duration.zero
                          : DshMotion.fast,
                      curve: DshMotion.standard,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: const BoxDecoration(
                        color: Colors.transparent,
                      ),
                      child: TgaTextField(
                                                                        borderless: true,
                        controller: _textController,
                        focusNode: _focusNode,
                        maxLines: 8,
                        minLines: 1,
                        onSubmitted: (_) => _handleSend(),
                        textInputAction: TextInputAction.send,
                        cursorColor: c.business,
                        cursorWidth: 1.5,

                        style: DshType.body15.copyWith(color: c.chatText),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: widget.isRecording
                              ? context.t('home.listening', zh: '正在听…')
                              : (widget.config.enableVoice
                                    ? context.t(
                                        'home.voicePlaceholder',
                                        zh: '发消息或按住说话',
                                      )
                                    : context.t(
                                        'home.inputHint',
                                        zh: widget.config.resolvedPlaceholder,
                                      )),
                          hintStyle: DshType.body15.copyWith(
                            color: c.labelTertiary,
                          ),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),

                    if (widget.config.enableVoice &&
                        widget.onVoiceStart != null &&
                        !hasText &&
                        !_focused)
                      Positioned.fill(
                        key: const ValueKey<String>('hold-to-talk'),
                        child: Semantics(
                          button: true,
                          label: '按住说话',
                          hint: '按住说话，松开发送，上滑取消，下滑转文字',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _focusNode.requestFocus,
                            onLongPressStart: _holdStart,
                            onLongPressMoveUpdate: _holdMove,
                            onLongPressEnd: _holdEnd,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    if (_holdVoiceActive)
                      Positioned(
                        left: 0,
                        right: 0,
                        top: -36,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: c.inputMajor,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: c.borderL2, width: 0.6),
                            ),
                            child: Text(
                              _voiceCancelArmed
                                  ? '松开取消'
                                  : (_voiceTranscribeArmed
                                        ? '松开转文字'
                                        : '松开发送 · 上滑取消 · 下滑转文字'),
                              style: DshType.xxxs11m.copyWith(
                                color:
                                    _voiceCancelArmed || _voiceTranscribeArmed
                                    ? c.link
                                    : c.labelSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: DshSpace.x6),
            SizedBox(
              width: 32,
              height: 32,
              child: (canSend || (widget.isStreaming && widget.onStop != null))
                  ? _sendButton(context, enabled: canSend, size: 32)
                  : (widget.config.enableVoice
                        ? _roundMicButton(c)
                        : const SizedBox.shrink()),
            ),
          ],
        );
      },
    );
  }

  Widget _sendButton(
    BuildContext context, {
    required bool enabled,
    double size = 34,
  }) {
    final bool stopping = widget.isStreaming && widget.onStop != null;
    final String label = stopping
        ? context.t('home.stopGenerating', zh: '停止生成')
        : enabled
        ? context.t('home.send', zh: '发送消息')
        : context.t('home.sendDisabled', zh: '发送消息（暂无可发送内容）');
    return Semantics(
      button: true,
      enabled: stopping || enabled,
      label: label,
      child: DshSendButton(
        enabled: enabled,
        running: widget.isStreaming,
        onStop: widget.onStop,
        onSend: _handleSend,
        size: size,
      ),
    );
  }

  Widget _buildFeatureRow(DshPalette c) {
    Widget pill({
      required String label,
      required IconData icon,
      required bool active,
      required VoidCallback onTap,
    }) {
      return Semantics(
        button: true,
        toggled: active,
        label: label,
        child: DshPressable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          haptic: true,
          child: TgaGlassControlSurface(
            radius: 999,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            opacity: active ? 0.14 : 0.035,
            tint: active ? c.businessTertiary : null,
            borderColor: active ? c.business.withValues(alpha: 0.24) : null,
            stateLayer: c.labelPrimary.withValues(
              alpha: active ? TgaGlass.stateExpanded : 0,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  icon,
                  size: 13,
                  color: active ? c.business : c.labelSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: DshType.xxs12.copyWith(
                    fontSize: 11.5,
                    color: active ? c.business : c.labelSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 0),
      child: Row(
        children: <Widget>[
          pill(
            label: context.t('home.deepThink', zh: '深度思考'),
            icon: Icons.psychology_outlined,
            active: _deepThink,
            onTap: _toggleDeepThink,
          ),
          const SizedBox(width: 2),
          pill(
            label: context.t('home.smartSearch', zh: '智能搜索'),
            icon: Icons.travel_explore_outlined,
            active: _smartSearch,
            onTap: _toggleSmartSearch,
          ),
          const Spacer(),
          _buildModelEntry(c),
        ],
      ),
    );
  }

  String _modelEntryLabel(ModelEntry selected) {
    if (selected.builtin && selected.kind == ModelKind.local) {
      return context.t('home.engine', zh: 'TGA 引擎');
    }
    final String name = selected.name;
    return name.length > 8 ? '${name.substring(0, 8)}…' : name;
  }

  Widget _buildModelEntry(DshPalette c) {
    return Builder(
      builder: (BuildContext context) {
        final ModelEntry selected = context.watch<ModelRegistry>().selected;
        return Semantics(
          button: true,
          label: context.t(
            'home.switchModelSemantics',
            zh: '切换模型，快捷键 Ctrl 或 Command 加 M',
          ),
          child: TgaGlassTooltip(
            message: context.t('home.switchModelTooltip', zh: '切换模型（Ctrl + M）'),
            child: InkWell(
              key: _modelEntryKey,
              onTap: _openModelSelector,
              borderRadius: BorderRadius.circular(DshR.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: DshSpace.x4,
                  vertical: DshSpace.x2,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      _modelEntryLabel(selected),
                      style: DshType.xs13m.copyWith(color: c.labelPrimary),
                    ),
                    const SizedBox(width: DshSpace.x2),
                    Icon(
                      Icons.expand_more_rounded,
                      size: 16,
                      color: c.labelTertiary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildRecordingRow(DshPalette c) {
    return Semantics(
      liveRegion: true,
      label: widget.isTranscribing
          ? context.t('home.transcribing', zh: '识别中…')
          : context.t('home.recording', zh: '正在录音'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          DshSpace.x8,
          0,
          DshSpace.x8,
          DshSpace.x8,
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: widget.isTranscribing
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        DshSpinner(size: 14, color: c.labelTertiary),
                        const SizedBox(width: DshSpace.x8),
                        Text(
                          context.t('home.transcribing', zh: '识别中…'),
                          style: DshType.xs13.copyWith(color: c.labelTertiary),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (widget.liveTranscript != null &&
                            widget.liveTranscript!.trim().isNotEmpty)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 72),
                            child: SingleChildScrollView(
                              child: Text(
                                widget.liveTranscript!.trim(),
                                style: DshType.body15.copyWith(
                                  color: c.chatText,
                                ),
                              ),
                            ),
                          )
                        else
                          _InlineWaveform(
                            color: c.labelPrimary,
                            dim: c.labelCaption,
                            amplitude: widget.amplitude,
                          ),
                        const SizedBox(height: 2),
                        Text(
                          '松开结束',
                          style: DshType.xxxs11m.copyWith(
                            color: c.labelTertiary,
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(width: DshSpace.x8),
            Semantics(
              button: true,
              label: context.t('home.stopRecording', zh: '停止录音'),
              child: DshIconButton(
                icon: Icons.stop_rounded,
                size: 28,
                iconSize: 16,
                tint: c.labelPrimary,
                background: c.selector,
                onTap: () => widget.onVoiceStop?.call(),
                tooltip: context.t('home.stopRecording', zh: '停止录音'),
              ),
            ),
            const SizedBox(width: DshSpace.x4),
            ValueListenableBuilder<bool>(
              valueListenable: _hasText,
              builder: (BuildContext ctx, bool hasText, Widget? _) =>
                  _sendButton(ctx, enabled: hasText),
            ),
          ],
        ),
      ),
    );
  }
}

class _InlineWaveform extends StatefulWidget {
  const _InlineWaveform({
    required this.color,
    required this.dim,
    this.amplitude,
  });

  final Color color;
  final Color dim;
  final ValueListenable<double>? amplitude;

  @override
  State<_InlineWaveform> createState() => _InlineWaveformState();
}

class _InlineWaveformState extends State<_InlineWaveform>
    with SingleTickerProviderStateMixin {
  static const int _maxSamples = 24;

  late final Timer _timerTick;
  late final AnimationController _pulse;
  int _elapsedSeconds = 0;

  List<double> _samples = const <double>[];

  @override
  void initState() {
    super.initState();
    widget.amplitude?.addListener(_onAmplitude);

                _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
        
    _timerTick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _elapsedSeconds++);
    });
  }

  @override
  void didUpdateWidget(_InlineWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.amplitude != widget.amplitude) {
      oldWidget.amplitude?.removeListener(_onAmplitude);
      widget.amplitude?.addListener(_onAmplitude);
    }
  }

  void _onAmplitude() {
    if (!mounted) return;
    final double level = widget.amplitude?.value ?? 0.0;
    setState(() {
      final List<double> next = <double>[
        ..._samples,
        level.clamp(0.0, 1.0).toDouble(),
      ];
      _samples = next.length > _maxSamples
          ? next.sublist(next.length - _maxSamples)
          : next;
    });
  }

  @override
  void dispose() {
    _timerTick.cancel();
    _pulse.dispose();
    widget.amplitude?.removeListener(_onAmplitude);
    super.dispose();
  }

  String get _formattedTime {
    final String m = (_elapsedSeconds ~/ 60).toString().padLeft(2, '0');
    final String s = (_elapsedSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
            final bool useRealSamples = _samples.isNotEmpty;
    return Row(
      children: <Widget>[
        Expanded(
          child: SizedBox(
            height: 20,
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _WaveformPainter(
                  color: widget.color,
                  samples: useRealSamples ? _samples : null,
                  pulse: useRealSamples ? null : _pulse,
                  maxSamples: _maxSamples,
                                                      repaint: useRealSamples ? null : _pulse,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: DshSpace.x8),
        Text(_formattedTime, style: DshType.mono11.copyWith(color: widget.dim)),
      ],
    );
  }
}

class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({
    required this.color,
    required this.samples,
    required this.pulse,
    required this.maxSamples,
    super.repaint,
  });

  final Color color;
    final List<double>? samples;
  final Animation<double>? pulse;
  final int maxSamples;

    List<double> _breathSamples() {
    final double phase = (pulse?.value ?? 0) * 2 * math.pi;
    return List<double>.generate(maxSamples, (int i) {
      final double envelope = 0.5 + 0.5 * math.sin(phase + i * 0.45);
      return 0.18 + 0.5 * envelope;
    });
  }

  @override
  void paint(Canvas canvas, Size size) {
    final Paint paint = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final List<double> values = samples ?? _breathSamples();
    if (values.isEmpty) {
      canvas.drawLine(
        Offset(0, size.height / 2),
        Offset(size.width, size.height / 2),
        paint,
      );
      return;
    }

    const double gap = 3.0;
    final double barWidth = 2.0;
    final double step = barWidth + gap;
    final double totalWidth = values.length * step - gap;
    double x = size.width - totalWidth;
    final double midY = size.height / 2;
    for (final double sample in values) {
      final double half = (sample.clamp(0.0, 1.0) * midY)
          .clamp(1.0, midY)
          .toDouble();
      canvas.drawLine(
        Offset(x + barWidth / 2, midY - half),
        Offset(x + barWidth / 2, midY + half),
        paint,
      );
      x += step;
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) {
            if (pulse != null) return false;
    return oldDelegate.color != color || oldDelegate.samples != samples;
  }
}

class _AttachmentPreviewRow extends StatelessWidget {
  const _AttachmentPreviewRow({
    required this.attachments,
    required this.onRemove,
  });

  final List<PickedAttachment> attachments;
  final void Function(int index) onRemove;

  bool _isImage(PickedAttachment a) {
    final String mime = a.mimeType ?? '';
    return mime.startsWith('image/') ||
        a.name.endsWith('.jpg') ||
        a.name.endsWith('.jpeg') ||
        a.name.endsWith('.png') ||
        a.name.endsWith('.heic');
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return SizedBox(
      height: 76,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: DshSpace.x10,
          vertical: DshSpace.x4,
        ),
        itemCount: attachments.length,
        itemBuilder: (BuildContext context, int index) {
          final PickedAttachment a = attachments[index];
          return Padding(
            padding: const EdgeInsets.only(right: DshSpace.x8),
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Semantics(
                  label: '附件 ${a.name}',
                  child: Container(
                    width: 60,
                    height: 60,
                    decoration: BoxDecoration(
                      color: c.selector,
                      borderRadius: BorderRadius.circular(DshR.md),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: _isImage(a)
                        ? Image.file(File(a.path), fit: BoxFit.cover)
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Icon(
                                Icons.attach_file_rounded,
                                size: 18,
                                color: c.labelSecondary,
                              ),
                              const SizedBox(height: 2),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                child: Text(
                                  a.name,
                                  style: DshType.xxxs11.copyWith(
                                    color: c.labelTertiary,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
                Positioned(
                  top: -2,
                  right: -2,
                  child: Semantics(
                    button: true,
                    label: '移除附件 ${a.name}',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onRemove(index),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: const BoxDecoration(
                          color: Color(0x99000000),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close_rounded,
                          size: 12,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
