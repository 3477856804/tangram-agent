import 'package:flutter/material.dart';

import 'package:tangram/design/dsh_tokens.dart';
import 'package:tangram/design/tga_glass.dart';

import '../../../core/theme/flai_theme.dart';
import '../chat_experience_config.dart';
import 'attachment_picker.dart';
import '../../../../design/tga_glass_controls.dart';

Future<void> showAttachmentMenu({
  required BuildContext context,
  required ComposerConfig config,
  ValueChanged<PickedAttachment>? onAttachmentPicked,
  ValueChanged<PickedAttachment>? onAudioPicked,
  VoidCallback? onCall,
}) {
  final theme = FlaiTheme.of(context);
  return showTgaGlassSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.28),
    builder: (_) => FlaiTheme(
      data: theme,
      child: _AttachmentMenuSheet(
        config: config,
        onAttachmentPicked: onAttachmentPicked,
        onAudioPicked: onAudioPicked,
        onCall: onCall,
      ),
    ),
  );
}

class _AttachmentMenuSheet extends StatefulWidget {
  final ComposerConfig config;
  final ValueChanged<PickedAttachment>? onAttachmentPicked;
  final ValueChanged<PickedAttachment>? onAudioPicked;

  final VoidCallback? onCall;

  const _AttachmentMenuSheet({
    required this.config,
    this.onAttachmentPicked,
    this.onAudioPicked,
    this.onCall,
  });

  @override
  State<_AttachmentMenuSheet> createState() => _AttachmentMenuSheetState();
}

class _AttachmentMenuSheetState extends State<_AttachmentMenuSheet> {
  final Set<int> _selectedChipIndices = {};

  @override
  void initState() {
    super.initState();
    for (final section in widget.config.attachmentSections) {
      if (section is ChipsSection) {
        for (var i = 0; i < section.items.length; i++) {
          if (section.items[i].isDefault) {
            _selectedChipIndices.add(i);
          }
        }
      }
    }
  }

  Future<void> _handleAttachTap(AttachItem item) async {
    Navigator.of(context).pop();

    if (item.onTap != null) {
      item.onTap!.call();
      return;
    }

    if (item.label == FlaiAttachmentPicker.audioLabel) {
      final PickedAttachment? audio = await FlaiAttachmentPicker.openAudio();
      if (audio != null) {
        if (widget.onAudioPicked != null) {
          widget.onAudioPicked!.call(audio);
        } else {
          widget.onAttachmentPicked?.call(audio);
        }
      }
      return;
    }

    PickedAttachment? picked;
    switch (item.label) {
      case FlaiAttachmentPicker.cameraLabel:
        picked = await FlaiAttachmentPicker.openCamera();
      case FlaiAttachmentPicker.photosLabel:
        picked = await FlaiAttachmentPicker.openPhotos();
      case FlaiAttachmentPicker.filesLabel:
        picked = await FlaiAttachmentPicker.openFiles();
    }
    if (picked != null) {
      widget.onAttachmentPicked?.call(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlaiTheme.of(context);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          theme.spacing.sm,
          0,
          theme.spacing.sm,
          theme.spacing.sm,
        ),
        child: TgaLiquidGlass(
          radius: 26,
          padding: EdgeInsets.zero,
          opacity: DshPalette.of(context).isDark ? 0.16 : 0.22,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: theme.spacing.sm),
                  child: Center(
                    child: Container(
                      width: 32,
                      height: 4,
                      decoration: BoxDecoration(
                        color: theme.colors.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    theme.spacing.sm,
                    theme.spacing.sm,
                    theme.spacing.md,
                    0,
                  ),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () => Navigator.of(context).pop(),
                        behavior: HitTestBehavior.opaque,
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: Container(
                              width: 32,
                              height: 32,
                              decoration: TgaGlass.surface(
                                context: context,
                                radius: 16,
                                opacity: 0.09,
                              ),
                              child: Icon(
                                Icons.close,
                                size: 18,
                                color: theme.colors.foreground,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '添加到会话',
                        style: theme.typography.lg.copyWith(
                          color: theme.colors.foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(width: 44),
                    ],
                  ),
                ),
                SizedBox(height: theme.spacing.xs),
                if (widget.onCall != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      theme.spacing.md,
                      0,
                      theme.spacing.md,
                      theme.spacing.sm,
                    ),
                    child: Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(15),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(15),
                        onTap: () {
                          Navigator.of(context).pop();
                          widget.onCall!.call();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          child: Row(
                            children: <Widget>[
                              Icon(
                                Icons.call_outlined,
                                size: 20,
                                color: theme.colors.foreground,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      '打电话',
                                      style: theme.typography.base.copyWith(
                                        color: theme.colors.foreground,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '与鹿灵实时语音对话（麦克风识别 + 语音回复）',
                                      style: theme.typography.sm.copyWith(
                                        color: theme.colors.mutedForeground,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                size: 18,
                                color: theme.colors.mutedForeground,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ...widget.config.attachmentSections.map(
                  (section) => _buildSection(context, theme, section),
                ),
                SizedBox(height: theme.spacing.sm),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSection(
    BuildContext context,
    FlaiThemeData theme,
    AttachmentSection section,
  ) {
    return switch (section) {
      AttachSection() => _buildAttachSection(context, theme, section),
      CustomSection() => _buildCustomSection(context, theme, section),
      ChipsSection() => _buildChipsSection(context, theme, section),
    };
  }

  Widget _buildAttachSection(
    BuildContext context,
    FlaiThemeData theme,
    AttachSection section,
  ) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: theme.spacing.md,
        vertical: theme.spacing.sm,
      ),
      child: Row(
        children: section.items.map((item) {
          final index = section.items.indexOf(item);
          return Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                right: index < section.items.length - 1 ? theme.spacing.sm : 0,
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(theme.radius.lg),
                  onTap: () => _handleAttachTap(item),
                  child: SizedBox(
                    height: 88,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          item.icon,
                          size: 28,
                          color: theme.colors.foreground,
                        ),
                        SizedBox(height: theme.spacing.sm),
                        Text(
                          item.label,
                          style: theme.typography.sm.copyWith(
                            color: theme.colors.foreground,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildCustomSection(
    BuildContext context,
    FlaiThemeData theme,
    CustomSection section,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: theme.spacing.md,
            vertical: theme.spacing.xs,
          ),
          child: Text(
            section.title,
            style: theme.typography.sm.copyWith(
              color: theme.colors.mutedForeground,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
            ),
          ),
        ),
        ...section.items.map(
          (item) => ListTile(
            leading: Icon(item.icon, color: theme.colors.foreground),
            title: Text(
              item.label,
              style: theme.typography.base.copyWith(
                color: theme.colors.foreground,
              ),
            ),
            trailing: Icon(
              Icons.chevron_right,
              color: theme.colors.mutedForeground,
            ),
            onTap: () => _handleAttachTap(item),
          ),
        ),
      ],
    );
  }

  Widget _buildChipsSection(
    BuildContext context,
    FlaiThemeData theme,
    ChipsSection section,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: theme.spacing.md,
            vertical: theme.spacing.xs,
          ),
          child: Text(
            section.title,
            style: theme.typography.sm.copyWith(
              color: theme.colors.mutedForeground,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
            ),
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: theme.spacing.md),
            itemCount: section.items.length,
            itemBuilder: (_, index) {
              final chip = section.items[index];
              final isSelected = _selectedChipIndices.contains(index);
              return Padding(
                padding: EdgeInsets.only(right: theme.spacing.xs),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 130),
                  child: GestureDetector(
                    onTap: () {
                      setState(() {
                        _selectedChipIndices.clear();
                        _selectedChipIndices.add(index);
                      });
                    },
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: theme.spacing.sm,
                        vertical: theme.spacing.xs,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? theme.colors.primary
                            : theme.colors.muted,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isSelected
                              ? theme.colors.primary
                              : theme.colors.border,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (chip.icon != null) ...[
                            Icon(
                              chip.icon,
                              size: 14,
                              color: isSelected
                                  ? theme.colors.primaryForeground
                                  : theme.colors.foreground,
                            ),
                            SizedBox(width: theme.spacing.xs),
                          ],
                          Text(
                            chip.label,
                            style: theme.typography.sm.copyWith(
                              color: isSelected
                                  ? theme.colors.primaryForeground
                                  : theme.colors.foreground,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        SizedBox(height: theme.spacing.sm),
      ],
    );
  }
}
