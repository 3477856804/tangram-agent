import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'dsh_tokens.dart';
import 'tga_glass.dart';

/// Material AlertDialog 的玻璃内容实现。
///
/// 它不再创建第二层 Dialog；路由、居中和材质由 [showTgaGlassDialog] 统一处理。
/// 保留常用参数，业务页无需关心尺寸、裁切和背景。
class TgaGlassAlertDialog extends StatelessWidget {
  const TgaGlassAlertDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
    this.titlePadding,
    this.titleTextStyle,
    this.contentPadding,
    this.contentTextStyle,
    this.actionsPadding,
    this.actionsAlignment,
    this.scrollable = false,
    this.backgroundColor,
    this.surfaceTintColor,
    this.elevation,
    this.shape,
    this.insetPadding,
    this.constraints,
    this.semanticLabel,
  });

  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final EdgeInsetsGeometry? titlePadding;
  final TextStyle? titleTextStyle;
  final EdgeInsetsGeometry? contentPadding;
  final TextStyle? contentTextStyle;
  final EdgeInsetsGeometry? actionsPadding;
  final MainAxisAlignment? actionsAlignment;
  final bool scrollable;

  // 这些 Material 外观参数由统一玻璃接管；保留字段以兼容现有调用。
  final Color? backgroundColor;
  final Color? surfaceTintColor;
  final double? elevation;
  final ShapeBorder? shape;
  final EdgeInsets? insetPadding;
  final BoxConstraints? constraints;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DialogThemeData dialogTheme = DialogTheme.of(context);
    final EdgeInsetsGeometry effectiveTitlePadding =
        titlePadding ?? const EdgeInsets.fromLTRB(24, 22, 24, 0);
    final EdgeInsets effectiveContentPadding =
        (contentPadding ?? const EdgeInsets.fromLTRB(24, 14, 24, 20)).resolve(
      Directionality.of(context),
    );
    final EdgeInsetsGeometry effectiveActionsPadding =
        actionsPadding ?? const EdgeInsets.fromLTRB(16, 0, 16, 14);

    final Widget? titleWidget = title == null
        ? null
        : Padding(
            padding: effectiveTitlePadding,
            child: DefaultTextStyle(
              style: titleTextStyle ??
                  dialogTheme.titleTextStyle ??
                  theme.textTheme.titleLarge ??
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              child: title!,
            ),
          );
    final Widget? contentWidget = content == null
        ? null
        : Flexible(
            child: SingleChildScrollView(
              padding: effectiveContentPadding,
              child: DefaultTextStyle(
                style: contentTextStyle ??
                    dialogTheme.contentTextStyle ??
                    theme.textTheme.bodyMedium ??
                    const TextStyle(fontSize: 14),
                child: content!,
              ),
            ),
          );
    final Widget? actionsWidget = actions == null
        ? null
        : Padding(
            padding: effectiveActionsPadding,
            child: OverflowBar(
              alignment: actionsAlignment ?? MainAxisAlignment.end,
              spacing: 8,
              overflowSpacing: 8,
              overflowAlignment: OverflowBarAlignment.end,
              children: actions!,
            ),
          );

    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      namesRoute: true,
      label: semanticLabel,
      child: IntrinsicWidth(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (scrollable && titleWidget != null)
              Flexible(child: SingleChildScrollView(child: titleWidget))
            else if (titleWidget != null)
              titleWidget,
            if (contentWidget != null) contentWidget,
            if (actionsWidget != null) actionsWidget,
          ],
        ),
      ),
    );
  }
}

/// SimpleDialog 的统一玻璃内容版本。
class TgaGlassSimpleDialog extends StatelessWidget {
  const TgaGlassSimpleDialog({
    super.key,
    this.title,
    this.children,
    this.titlePadding,
    this.contentPadding,
    this.backgroundColor,
    this.elevation,
    this.semanticLabel,
  });

  final Widget? title;
  final List<Widget>? children;
  final EdgeInsetsGeometry? titlePadding;
  final EdgeInsetsGeometry? contentPadding;
  final Color? backgroundColor;
  final double? elevation;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return TgaGlassAlertDialog(
      title: title,
      titlePadding: titlePadding,
      contentPadding:
          contentPadding ?? const EdgeInsets.fromLTRB(12, 8, 12, 14),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children ?? const <Widget>[],
      ),
    );
  }
}

/// 输入框、工具条、选中行等紧凑表面。
///
/// 与面板共享 blur/saturation/hairline；仅阴影更轻，避免列表里层层投影。
class TgaGlassControlSurface extends StatelessWidget {
  const TgaGlassControlSurface({
    super.key,
    required this.child,
    this.radius = 12,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.stateLayer,
    this.opacity,
    this.tint,
    this.borderColor,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final Color? stateLayer;
  final double? opacity;
  final Color? tint;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return TgaLiquidGlass(
      radius: radius,
      padding: padding,
      stateLayer: stateLayer,
      opacity: opacity,
      tint: tint,
      borderColor: borderColor,
      child: child,
    );
  }
}

/// Material 按钮的统一玻璃外壳。
///
/// 保留原生 ButtonStyle、焦点、禁用语义和 onPressed；只移除默认实色底，
/// 避免业务页各自复制一套 BackdropFilter。
enum TgaGlassButtonKind { filled, elevated, outlined, text }

class TgaGlassButton extends StatelessWidget {
  const TgaGlassButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.onLongPress,
    this.onHover,
    this.onFocusChange,
    this.style,
    this.focusNode,
    this.autofocus = false,
    this.clipBehavior = Clip.none,
    this.kind = TgaGlassButtonKind.filled,
  })  : icon = null,
        label = null;

  const TgaGlassButton.icon({
    super.key,
    required this.onPressed,
    required Widget this.icon,
    required Widget this.label,
    this.onLongPress,
    this.onHover,
    this.onFocusChange,
    this.style,
    this.focusNode,
    this.autofocus = false,
    this.clipBehavior = Clip.none,
    this.kind = TgaGlassButtonKind.filled,
  }) : child = null;

  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onHover;
  final ValueChanged<bool>? onFocusChange;
  final ButtonStyle? style;
  final FocusNode? focusNode;
  final bool autofocus;
  final Clip clipBehavior;
  final Widget? child;
  final Widget? icon;
  final Widget? label;
  final TgaGlassButtonKind kind;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onPressed != null;
    final DshPalette c = DshPalette.of(context);
    final bool quiet = kind == TgaGlassButtonKind.text;
    final ButtonStyle merged = (style ?? const ButtonStyle()).copyWith(
      backgroundColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      elevation: const WidgetStatePropertyAll<double>(0),
      overlayColor: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
        if (states.contains(WidgetState.pressed)) {
          return c.labelPrimary.withValues(alpha: TgaGlass.statePressed);
        }
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused)) {
          return c.labelPrimary.withValues(alpha: TgaGlass.stateHover);
        }
        return Colors.transparent;
      }),
    );
    final ButtonStyle effectiveStyle = quiet
        ? merged.copyWith(
            padding: const WidgetStatePropertyAll<EdgeInsetsGeometry>(
              EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            minimumSize: const WidgetStatePropertyAll<Size>(Size(40, 36)),
          )
        : merged;

    Widget button;
    switch (kind) {
      case TgaGlassButtonKind.filled:
        button = icon == null
            ? FilledButton(
                onPressed: onPressed,
                onLongPress: onLongPress,
                onHover: onHover,
                onFocusChange: onFocusChange,
                style: effectiveStyle,
                focusNode: focusNode,
                autofocus: autofocus,
                clipBehavior: clipBehavior,
                child: child!,
              )
            : FilledButton.icon(
                onPressed: onPressed,
                onLongPress: onLongPress,
                onHover: onHover,
                onFocusChange: onFocusChange,
                style: effectiveStyle,
                focusNode: focusNode,
                autofocus: autofocus,
                clipBehavior: clipBehavior,
                icon: icon!,
                label: label!,
              );
      case TgaGlassButtonKind.elevated:
        button = icon == null
            ? ElevatedButton(
                onPressed: onPressed,
                onLongPress: onLongPress,
                onHover: onHover,
                onFocusChange: onFocusChange,
                style: effectiveStyle,
                focusNode: focusNode,
                autofocus: autofocus,
                clipBehavior: clipBehavior,
                child: child!,
              )
            : ElevatedButton.icon(
                onPressed: onPressed,
                onLongPress: onLongPress,
                onHover: onHover,
                onFocusChange: onFocusChange,
                style: effectiveStyle,
                focusNode: focusNode,
                autofocus: autofocus,
                clipBehavior: clipBehavior,
                icon: icon!,
                label: label!,
              );
      case TgaGlassButtonKind.outlined:
        button = icon == null
            ? OutlinedButton(
                onPressed: onPressed,
                onLongPress: onLongPress,
                onHover: onHover,
                onFocusChange: onFocusChange,
                style: effectiveStyle,
                focusNode: focusNode,
                autofocus: autofocus,
                clipBehavior: clipBehavior,
                child: child!,
              )
            : OutlinedButton.icon(
                onPressed: onPressed,
                onLongPress: onLongPress,
                onHover: onHover,
                onFocusChange: onFocusChange,
                style: effectiveStyle,
                focusNode: focusNode,
                autofocus: autofocus,
                clipBehavior: clipBehavior,
                icon: icon!,
                label: label!,
              );
      case TgaGlassButtonKind.text:
        button = icon == null
            ? TextButton(
                onPressed: onPressed,
                onLongPress: onLongPress,
                onHover: onHover,
                onFocusChange: onFocusChange,
                style: effectiveStyle,
                focusNode: focusNode,
                autofocus: autofocus,
                clipBehavior: clipBehavior,
                child: child!,
              )
            : TextButton.icon(
                onPressed: onPressed,
                onLongPress: onLongPress,
                onHover: onHover,
                onFocusChange: onFocusChange,
                style: effectiveStyle,
                focusNode: focusNode,
                autofocus: autofocus,
                clipBehavior: clipBehavior,
                icon: icon!,
                label: label!,
              );
    }

    final double radius = _radiusOf(style?.shape?.resolve(<WidgetState>{}));
    final Widget glass = TgaGlassControlSurface(
      radius: radius,
      padding: EdgeInsets.zero,
      opacity: quiet ? 0.035 : null,
      child: button,
    );
    return Opacity(
      opacity: enabled ? 1 : TgaGlass.disabledOpacity,
      child: glass,
    );
  }

  double _radiusOf(ShapeBorder? shape) {
    if (shape is RoundedRectangleBorder && shape.borderRadius is BorderRadius) {
      return (shape.borderRadius as BorderRadius).topLeft.x;
    }
    return kind == TgaGlassButtonKind.text ? 10 : 14;
  }
}

/// 所有图标按钮共用同一玻璃材质、状态层与动效，不复制私有装饰。
class TgaGlassIconButton extends StatefulWidget {
  const TgaGlassIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.onLongPress,
    this.tooltip,
    this.semanticLabel,
    this.expanded = false,
    this.enabled = true,
    this.size = 36,
    this.iconSize = 18,
    this.radius,
    this.foreground,
    this.background,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? tooltip;
  final String? semanticLabel;
  final bool expanded;
  final bool enabled;
  final double size;
  final double iconSize;

  /// 默认圆形；通用顶栏可传 DshR.sm，不复制玻璃实现。
  final double? radius;
  final Color? foreground;

  /// 仅用于录音停止等语义色；仍保留统一高光与状态层。
  final Color? background;

  @override
  State<TgaGlassIconButton> createState() => _TgaGlassIconButtonState();
}

class _TgaGlassIconButtonState extends State<TgaGlassIconButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final bool enabled = widget.enabled && widget.onTap != null;
    final double stateAlpha = !enabled
        ? 0
        : _pressed
            ? TgaGlass.statePressed
            : _hovered
                ? TgaGlass.stateHover
                : widget.expanded
                    ? TgaGlass.stateExpanded
                    : _focused
                        ? TgaGlass.stateHover
                        : 0;
    final Color state = c.labelPrimary.withValues(alpha: stateAlpha);

    Widget button = Focus(
      onFocusChange: (bool value) => setState(() => _focused = value),
      child: MouseRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: Semantics(
          button: true,
          enabled: enabled,
          toggled: widget.expanded,
          label: widget.semanticLabel ?? widget.tooltip,
          child: Opacity(
            opacity: enabled ? 1 : TgaGlass.disabledOpacity,
            child: SizedBox(
              width: widget.size,
              height: widget.size,
              child: TgaLiquidGlass(
                radius: widget.radius ?? widget.size / 2,
                padding: EdgeInsets.zero,
                tint: widget.background,
                stateLayer: state,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: enabled ? widget.onTap : null,
                    onLongPress: widget.onLongPress,
                    borderRadius: BorderRadius.circular(
                      widget.radius ?? widget.size / 2,
                    ),
                    onHighlightChanged: (bool value) =>
                        setState(() => _pressed = value),
                    child: Center(
                      child: Icon(
                        widget.icon,
                        size: widget.iconSize,
                        color: widget.foreground ?? c.labelPrimary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      button = TgaGlassTooltip(message: widget.tooltip!, child: button);
    }
    return button;
  }
}

/// 所有 Tooltip 共用同一玻璃气泡。使用 RawTooltip 保留悬停、长按、键盘和
/// 语义行为，同时避免 Material Tooltip 默认实色 decoration。
class TgaGlassTooltip extends StatelessWidget {
  const TgaGlassTooltip({
    super.key,
    required this.message,
    required this.child,
  });

  final String message;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return RawTooltip(
      semanticsTooltip: message,
      hoverDelay: const Duration(milliseconds: 350),
      tooltipBuilder: (BuildContext context, Animation<double> animation) {
        return FadeTransition(
          opacity: animation,
          child: TgaLiquidGlass(
            radius: 10,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Text(
              message,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                height: 1.25,
              ),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// SnackBar 自身的 Material 背景保持透明，实际模糊由共享玻璃内容承担。
class TgaGlassSnackBar extends SnackBar {
  TgaGlassSnackBar({
    super.key,
    required Widget content,
    super.duration,
    super.behavior,
    super.margin,
    super.padding,
    super.width,
    super.action,
    super.showCloseIcon,
    super.closeIconColor,
    super.onVisible,
    super.dismissDirection,
    super.clipBehavior,
    Color? backgroundColor,
  }) : super(
         content: TgaLiquidGlass(
           radius: 14,
           padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
           tint: backgroundColor,
           child: content,
         ),
         backgroundColor: Colors.transparent,
         elevation: 0,
         shape: const RoundedRectangleBorder(
           borderRadius: BorderRadius.all(Radius.circular(14)),
         ),
       );
}

Future<T?> showTgaGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  Color? barrierColor,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: barrierColor ??
        (Theme.of(context).brightness == Brightness.dark
            ? Colors.black54
            : Colors.black26),
    builder: (BuildContext ctx) {
      final MediaQueryData media = MediaQuery.of(ctx);
      final double maxHeight = math.max(
        160.0,
        media.size.height - media.viewInsets.bottom - 48,
      );
      return MediaQuery.removeViewInsets(
        context: ctx,
        removeLeft: true,
        removeTop: true,
        removeRight: true,
        removeBottom: true,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            24,
            24,
            24 + media.viewInsets.bottom,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: 560, maxHeight: maxHeight),
              child: TgaLiquidGlass(
                radius: DshR.panel,
                padding: EdgeInsets.zero,
                child: Theme(
                  data: Theme.of(ctx).copyWith(
                    dialogTheme: const DialogThemeData(
                      backgroundColor: Colors.transparent,
                      surfaceTintColor: Colors.transparent,
                      elevation: 0,
                    ),
                  ),
                  child: builder(ctx),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

Future<T?> showTgaGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool enableDrag = true,
  bool isDismissible = true,
  bool useSafeArea = false,
  bool? showDragHandle,
  Color? barrierColor,
  Color? backgroundColor,
  ShapeBorder? shape,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    enableDrag: enableDrag,
    isDismissible: isDismissible,
    useSafeArea: useSafeArea,
    showDragHandle: showDragHandle,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: barrierColor ?? Colors.black26,
    builder: (BuildContext ctx) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          child: TgaLiquidGlass(
            radius: DshR.panel,
            padding: EdgeInsets.zero,
            child: Theme(
              data: Theme.of(ctx).copyWith(
                bottomSheetTheme: const BottomSheetThemeData(
                  backgroundColor: Colors.transparent,
                  surfaceTintColor: Colors.transparent,
                  elevation: 0,
                ),
              ),
              child: builder(ctx),
            ),
          ),
        ),
      );
    },
  );
}
