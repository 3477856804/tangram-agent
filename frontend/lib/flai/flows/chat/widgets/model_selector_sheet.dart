import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:tangram/design/dsh_tokens.dart';
import 'package:tangram/design/tga_glass.dart';
import 'package:tangram/ui/pages/tga_training_page.dart';

import '../../../core/theme/flai_theme.dart';
import '../chat_experience_config.dart';

Future<ModelOption?> showModelSelector({
  required BuildContext context,
  required List<ModelOption> models,
  String? currentModelId,
  Rect? anchor,
}) {
  final MediaQueryData media = MediaQuery.of(context);
  final NavigatorState navigator = Navigator.of(context);

  const double maxPanelWidth = 352.0;
  final double width = (media.size.width - 24).clamp(240.0, maxPanelWidth);

  double right = 12;
  double? top;
  double? bottom = 88;

  if (anchor != null) {
    final double rightEdge = anchor.right.clamp(
      width + 12.0,
      media.size.width - 12.0,
    );
    right = media.size.width - rightEdge;
    final double above = anchor.top - media.padding.top - 16;
    if (above >= 210) {
      top = null;
      bottom = media.size.height - anchor.top + 8;
    } else {
      top = anchor.bottom + 8;
      bottom = null;
    }
  }

  final double maxHeight =
      media.size.height - media.padding.top - media.padding.bottom - 28;

  return navigator.push<ModelOption>(
    PageRouteBuilder<ModelOption>(
      opaque: false,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.22),
      transitionDuration: const Duration(milliseconds: 120),
      reverseTransitionDuration: const Duration(milliseconds: 90),
      pageBuilder: (_, __, ___) => _ModelSelectorPopup(
        models: models,
        currentModelId: currentModelId,
        width: width,
        right: right,
        top: top,
        bottom: bottom,
        maxHeight: maxHeight,
      ),
      transitionsBuilder:
          (
            BuildContext context,
            Animation<double> anim,
            Animation<double> secondary,
            Widget child,
          ) {
            final CurvedAnimation curved = CurvedAnimation(
              parent: anim,
              curve: Curves.easeOutCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
                alignment: Alignment.bottomRight,
                child: child,
              ),
            );
          },
    ),
  );
}

class _ModelSelectorPopup extends StatelessWidget {
  final List<ModelOption> models;
  final String? currentModelId;
  final double width;
  final double right;
  final double? top;
  final double? bottom;
  final double maxHeight;

  const _ModelSelectorPopup({
    required this.models,
    this.currentModelId,
    required this.width,
    required this.right,
    this.top,
    this.bottom,
    required this.maxHeight,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        Positioned(
          right: right,
          top: top,
          bottom: bottom,
          width: width,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: _buildPanel(context),
          ),
        ),
      ],
    );
  }

  Widget _buildPanel(BuildContext context) {
    final FlaiThemeData theme = FlaiTheme.of(context);
    final bool onlyBuiltin = models.every((ModelOption m) => m.group == '内置');

    return TgaLiquidGlass(
      radius: 18,
      padding: EdgeInsets.zero,
      opacity: DshPalette.of(context).isDark ? 0.2 : 0.26,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
              child: Text(
                '选择模型',
                style: theme.typography.base.copyWith(
                  fontWeight: FontWeight.w600,
                  color: theme.colors.foreground,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
              child: Text(
                '只显示已添加的模型 · 云端走 API · 本地用权重',
                style: theme.typography.sm.copyWith(
                  color: theme.colors.mutedForeground,
                  height: 1.3,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (onlyBuiltin)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colors.muted.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: RichText(
                    textAlign: TextAlign.center,
                    text: TextSpan(
                      style: theme.typography.sm.copyWith(
                        color: theme.colors.mutedForeground,
                        height: 1.5,
                      ),
                      children: <InlineSpan>[
                        const TextSpan(text: '暂未有模型，是否前往'),
                        TextSpan(
                          text: '添加',
                          style: TextStyle(
                            color: theme.colors.primary,
                            fontWeight: FontWeight.w600,
                          ),
                          recognizer: TapGestureRecognizer()
                            ..onTap = () {
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => const TgaTrainingPage(),
                                ),
                              );
                            },
                        ),
                        const TextSpan(text: '？'),
                      ],
                    ),
                  ),
                ),
              ),
            ..._buildGroups(theme, context),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildGroups(FlaiThemeData theme, BuildContext context) {
    final List<Widget> out = <Widget>[];
    String? lastGroup;
    for (final ModelOption model in models) {
      final String? g = model.group;
      if (g != null && g != lastGroup) {
        out.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 14, 3),
            child: Text(
              g,
              style: theme.typography.sm.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colors.mutedForeground,
                letterSpacing: 0.4,
              ),
            ),
          ),
        );
        lastGroup = g;
      }
      final bool isSelected = model.id == currentModelId;
      out.add(
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Material(
            key: ValueKey<String>(
              'model-option-${model.id}${model.isRollback ? '-rollback' : ''}',
            ),
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(11),
              onTap: () => Navigator.of(context).pop(model),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: TgaGlass.surface(
                  context: context,
                  radius: 11,
                  opacity: isSelected
                      ? 0.16
                      : model.isRollback
                      ? 0.10
                      : 0.05,
                  borderColor: isSelected || model.isRollback
                      ? theme.colors.primary.withValues(
                          alpha: model.isRollback ? 0.20 : 0.30,
                        )
                      : null,
                ),
                child: Row(
                  children: <Widget>[
                    if (model.icon != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 9),
                        child: Icon(
                          model.icon,
                          size: 17,
                          color: model.isRollback
                              ? theme.colors.primary
                              : theme.colors.foreground,
                        ),
                      ),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            model.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DshType.xs13m.copyWith(
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: theme.colors.foreground,
                            ),
                          ),
                          if (model.description != null)
                            Text(
                              model.description!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.typography.sm.copyWith(
                                color: theme.colors.mutedForeground,
                                fontSize: 11,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (isSelected)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Icon(
                          Icons.check_circle_rounded,
                          size: 17,
                          color: theme.colors.primary,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }
    return out;
  }
}
