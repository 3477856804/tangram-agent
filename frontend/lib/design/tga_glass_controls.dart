import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dsh_motion.dart';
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

/// 全局文本输入入口。
///
/// 已位于 TgaLiquidGlass/TgaGlassControlSurface 内时不重复叠加模糊；
/// 裸 TextField 自动获得同一套真实背景折射、描边与焦点状态。
class TgaTextField extends StatefulWidget {
  const TgaTextField({
    super.key,
    this.controller,
    this.focusNode,
    this.decoration,
    this.style,
    this.keyboardType,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.none,
    this.readOnly = false,
    this.obscureText = false,
    this.maxLines = 1,
    this.minLines,
    this.maxLength,
    this.expands = false,
    this.inputFormatters,
    this.enabled = true,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
    this.onTap,
    this.onTapOutside,
    this.cursorColor,
    this.cursorWidth = 2.0,
    this.keyboardAppearance,
    this.textAlign = TextAlign.start,
    this.textAlignVertical,
    this.borderless = false,
  });

  final TextEditingController? controller;
  final FocusNode? focusNode;
  final InputDecoration? decoration;
  final TextStyle? style;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization textCapitalization;
  final bool readOnly;
  final bool obscureText;
  final int? maxLines;
  final int? minLines;
  final int? maxLength;
  final bool expands;
  final List<TextInputFormatter>? inputFormatters;
  final bool enabled;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onTap;
  final TapRegionCallback? onTapOutside;
  final Color? cursorColor;
  final double cursorWidth;
  final Brightness? keyboardAppearance;
  final TextAlign textAlign;
  final TextAlignVertical? textAlignVertical;

  /// 外层已有玻璃容器时置 true：不画自身的描边玻璃层，只返回裸输入框，
  /// 避免「框里套框」。
  final bool borderless;

  @override
  State<TgaTextField> createState() => _TgaTextFieldState();
}

class _TgaTextFieldState extends State<TgaTextField> {
  FocusNode? _ownedFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownedFocus ??= FocusNode());
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _focused = _focus.hasFocus;
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (!mounted || _focused == _focus.hasFocus) return;
    setState(() => _focused = _focus.hasFocus);
  }

  @override
  void didUpdateWidget(covariant TgaTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode?.removeListener(_onFocus);
      _ownedFocus?.removeListener(_onFocus);
      _focus.addListener(_onFocus);
      _focused = _focus.hasFocus;
    }
  }

  @override
  void dispose() {
    widget.focusNode?.removeListener(_onFocus);
    _ownedFocus?.removeListener(_onFocus);
    _ownedFocus?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool alreadyGlass = context
            .findAncestorWidgetOfExactType<TgaLiquidGlass>() !=
        null;
    final DshPalette c = DshPalette.of(context);
    final InputDecoration base = widget.decoration ?? const InputDecoration();
    final Color border = widget.decoration?.errorText != null ||
            widget.decoration?.error != null
        ? c.error.withValues(alpha: .72)
        : _focused
            ? c.brandPrimary.withValues(alpha: .62)
            : TgaGlass.clearWhite.withValues(alpha: c.isDark ? .18 : .46);
    final Color secondaryText = c.labelSecondary.withValues(alpha: .88);
    final InputDecoration decoration = base.copyWith(
      filled: base.filled ?? !alreadyGlass,
      fillColor: Colors.transparent,
      hintStyle: base.hintStyle ??
          (widget.style ?? const TextStyle()).copyWith(color: secondaryText),
      labelStyle: base.labelStyle ??
          (widget.style ?? const TextStyle()).copyWith(color: secondaryText),
      prefixIconColor: base.prefixIconColor ?? c.labelSecondary,
      suffixIconColor: base.suffixIconColor ?? c.labelSecondary,
      border: base.border ?? InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
      contentPadding: base.contentPadding ??
          (alreadyGlass
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 12, vertical: 11)),
    );
    Widget field = TextField(
      controller: widget.controller,
      focusNode: _focus,
      decoration: decoration,
      style: widget.style,
      keyboardType: widget.keyboardType,
      textInputAction: widget.textInputAction,
      textCapitalization: widget.textCapitalization,
      readOnly: widget.readOnly,
      obscureText: widget.obscureText,
      maxLines: widget.maxLines,
      minLines: widget.minLines,
      maxLength: widget.maxLength,
      expands: widget.expands,
      inputFormatters: widget.inputFormatters,
      enabled: widget.enabled,
      autofocus: widget.autofocus,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      onTap: widget.onTap,
      onTapOutside: widget.onTapOutside,
      cursorColor: widget.cursorColor,
      cursorWidth: widget.cursorWidth,
      keyboardAppearance: widget.keyboardAppearance,
      textAlign: widget.textAlign,
      textAlignVertical: widget.textAlignVertical,
    );
    if (alreadyGlass || widget.borderless) return field;
    return AnimatedContainer(
      duration: DshMotion.fast,
      curve: DshMotion.standard,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border, width: _focused ? 1.1 : .8),
      ),
      child: TgaGlassControlSurface(
        radius: 12,
        padding: EdgeInsets.zero,
        opacity: c.isDark
            ? TgaGlass.controlFillAlphaDark
            : TgaGlass.controlFillAlphaLight,
        borderColor: Colors.transparent,
        child: field,
      ),
    );
  }
}

/// 下拉控件统一入口。触发区与弹出层都复用共享玻璃组件，
/// 不再允许业务页用 dropdownColor 覆盖成实色。
class TgaDropdownButton<T> extends StatelessWidget {
  const TgaDropdownButton({
    super.key,
    required this.items,
    required this.onChanged,
    this.value,
    this.hint,
    this.style,
    this.isExpanded = false,
    this.isDense = false,
    this.underline,
    this.borderRadius,
    this.icon,
    this.dropdownColor,
  });

  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final T? value;
  final Widget? hint;
  final TextStyle? style;
  final bool isExpanded;
  final bool isDense;
  final Widget? underline;
  final BorderRadius? borderRadius;
  final Widget? icon;
  final Color? dropdownColor;

  @override
  Widget build(BuildContext context) {
    final bool alreadyGlass =
        context.findAncestorWidgetOfExactType<TgaLiquidGlass>() != null;
    final DshPalette c = DshPalette.of(context);
    final DropdownMenuItem<T>? selected = items
        ?.where((DropdownMenuItem<T> item) => item.value == value)
        .firstOrNull;
    final Widget content = Row(
      mainAxisSize: isExpanded ? MainAxisSize.max : MainAxisSize.min,
      children: <Widget>[
        if (isExpanded)
          Expanded(child: selected?.child ?? hint ?? const SizedBox.shrink())
        else
          selected?.child ?? hint ?? const SizedBox.shrink(),
        const SizedBox(width: 8),
        icon ??
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 20,
              color: c.labelTertiary,
            ),
      ],
    );
    final Widget dropdown = TgaPopupMenuButton<T>(
      tooltip: hint is Text ? (hint as Text).data : null,
      enabled: onChanged != null,
      position: PopupMenuPosition.under,
      onSelected: onChanged,
      itemBuilder: (BuildContext context) => <PopupMenuEntry<T>>[
        for (final DropdownMenuItem<T> item in items ?? const [])
          PopupMenuItem<T>(
            value: item.value,
            enabled: item.enabled,
            child: item.child,
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: DefaultTextStyle.merge(style: style, child: content),
      ),
    );
    if (alreadyGlass) return dropdown;
    return TgaGlassControlSurface(
      radius: 12,
      padding: EdgeInsets.zero,
      opacity: c.isDark
          ? TgaGlass.controlFillAlphaDark
          : TgaGlass.controlFillAlphaLight,
      borderColor: TgaGlass.clearWhite.withValues(
        alpha: c.isDark ? .18 : .46,
      ),
      child: dropdown,
    );
  }
}

class TgaDropdownButtonFormField<T> extends StatelessWidget {
  const TgaDropdownButtonFormField({
    super.key,
    required this.items,
    required this.onChanged,
    this.value,
    this.decoration,
    this.style,
    this.dropdownColor,
  });

  final List<DropdownMenuItem<T>>? items;
  final ValueChanged<T?>? onChanged;
  final T? value;
  final InputDecoration? decoration;
  final TextStyle? style;
  final Color? dropdownColor;

  @override
  Widget build(BuildContext context) {
    final InputDecoration base = decoration ?? const InputDecoration();
    return InputDecorator(
      decoration: base.copyWith(
        filled: false,
        fillColor: Colors.transparent,
        border: base.border ?? InputBorder.none,
        enabledBorder: base.enabledBorder ?? InputBorder.none,
        focusedBorder: base.focusedBorder ?? InputBorder.none,
        contentPadding: base.contentPadding ??
            const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      ),
      child: TgaDropdownButton<T>(
        value: value,
        items: items,
        onChanged: onChanged,
        style: style,
        isExpanded: true,
      ),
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

/// 兼容 Material [IconButton] 常用参数的玻璃图标按钮。
///
/// 旧页面可直接把 IconButton 换成 TgaIconButton；背景、描边、折射、
/// 悬停/按下/选中/禁用状态和 tooltip 均由共享 token 与组件提供。
class TgaIconButton extends StatelessWidget {
  const TgaIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.onLongPress,
    this.onHover,
    this.focusNode,
    this.autofocus = false,
    this.tooltip,
    this.padding,
    this.constraints,
    this.visualDensity,
    this.style,
    this.color,
    this.disabledColor,
    this.iconSize,
    this.splashRadius,
    this.alignment,
    this.mouseCursor,
    this.isSelected,
    this.selectedIcon,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onHover;
  final FocusNode? focusNode;
  final bool autofocus;
  final String? tooltip;
  final EdgeInsetsGeometry? padding;
  final BoxConstraints? constraints;
  final VisualDensity? visualDensity;
  final ButtonStyle? style;
  final Color? color;
  final Color? disabledColor;
  final double? iconSize;
  final double? splashRadius;
  final AlignmentGeometry? alignment;
  final MouseCursor? mouseCursor;
  final bool? isSelected;
  final Widget? selectedIcon;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final bool enabled = onPressed != null;
    final ButtonStyle merged = (style ?? const ButtonStyle()).copyWith(
      backgroundColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      surfaceTintColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
      elevation: const WidgetStatePropertyAll<double>(0),
      overlayColor: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
        if (!states.contains(WidgetState.disabled)) {
          if (states.contains(WidgetState.pressed)) {
            return c.labelPrimary.withValues(alpha: TgaGlass.statePressed);
          }
          if (states.contains(WidgetState.hovered) ||
              states.contains(WidgetState.focused)) {
            return c.labelPrimary.withValues(alpha: TgaGlass.stateHover);
          }
        }
        return Colors.transparent;
      }),
      shape: style?.shape ??
          const WidgetStatePropertyAll<OutlinedBorder>(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
          ),
    );
    Widget button = Opacity(
      opacity: enabled ? 1 : TgaGlass.disabledOpacity,
      child: TgaLiquidGlass(
        radius: 12,
        padding: EdgeInsets.zero,
        stateLayer: isSelected == true
            ? c.labelPrimary.withValues(alpha: TgaGlass.stateExpanded)
            : null,
        child: IconButton(
          icon: icon,
          onPressed: onPressed,
          onLongPress: onLongPress,
          onHover: onHover,
          focusNode: focusNode,
          autofocus: autofocus,
          tooltip: null,
          padding: padding,
          constraints: constraints,
          visualDensity: visualDensity,
          style: merged,
          color: color,
          disabledColor: disabledColor,
          iconSize: iconSize,
          splashRadius: splashRadius,
          alignment: alignment,
          mouseCursor: mouseCursor,
          isSelected: isSelected,
          selectedIcon: selectedIcon,
        ),
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      button = TgaGlassTooltip(message: tooltip!, child: button);
    }
    return button;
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
    final Color foreground = DshPalette.of(context).labelPrimary;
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
              style: TextStyle(
                color: foreground,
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

/// 旧版 PopupMenuButton 的玻璃兼容入口。
///
/// 保留 PopupMenuItem、分割线、选中值、取消回调和锚点位置；只把触发区与
/// 弹出容器替换为统一玻璃，禁止业务页再用 color: Tga.card 覆盖实色底。
class TgaPopupMenuButton<T> extends StatelessWidget {
  const TgaPopupMenuButton({
    super.key,
    required this.itemBuilder,
    this.initialValue,
    this.onOpened,
    this.onSelected,
    this.onCanceled,
    this.tooltip,
    this.icon,
    this.iconSize,
    this.child,
    this.enabled = true,
    this.padding = const EdgeInsets.all(8),
    this.offset = Offset.zero,
    this.position,
    this.constraints,
    this.color,
    this.elevation,
    this.shadowColor,
    this.surfaceTintColor,
    this.shape,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final T? initialValue;
  final VoidCallback? onOpened;
  final PopupMenuItemSelected<T>? onSelected;
  final PopupMenuCanceled? onCanceled;
  final String? tooltip;
  final Widget? icon;
  final double? iconSize;
  final Widget? child;
  final bool enabled;
  final EdgeInsetsGeometry padding;
  final Offset offset;
  final PopupMenuPosition? position;
  final BoxConstraints? constraints;

  // 这些外观参数保留用于兼容旧调用，实际由 TgaLiquidGlass 统一接管。
  final Color? color;
  final double? elevation;
  final Color? shadowColor;
  final Color? surfaceTintColor;
  final ShapeBorder? shape;

  Future<void> _show(BuildContext context) async {
    if (!enabled) return;
    final RenderBox box = context.findRenderObject()! as RenderBox;
    final RenderBox overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final Offset topLeft = box.localToGlobal(
      Offset.zero,
      ancestor: overlay,
    );
    final List<PopupMenuEntry<T>> items = itemBuilder(context);
    if (items.isEmpty) return;
    onOpened?.call();
    final bool under = (position ?? PopupMenuPosition.over) ==
        PopupMenuPosition.under;
    final double estimatedWidth = constraints?.minWidth ?? 184;
    final double left = (topLeft.dx + offset.dx)
        .clamp(8.0, math.max(8.0, overlay.size.width - estimatedWidth - 8))
        .toDouble();
    final double top = topLeft.dy +
        offset.dy +
        (under ? box.size.height + 6 : 0);
    final T? value = await showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black26,
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (BuildContext ctx, Animation<double> animation,
          Animation<double> secondary) {
        final double maxHeight = math.max(
          160,
          overlay.size.height - top - 24,
        );
        return Stack(
          children: <Widget>[
            Positioned(
              left: left,
              top: top,
              child: ConstrainedBox(
                constraints: constraints ??
                    BoxConstraints(
                      minWidth: estimatedWidth,
                      maxWidth: math.min(320, overlay.size.width - 16),
                      maxHeight: maxHeight,
                    ),
                child: TgaLiquidGlass(
                  radius: 16,
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Semantics(
                    role: SemanticsRole.menu,
                    explicitChildNodes: true,
                    child: Material(
                      color: Colors.transparent,
                      child: SingleChildScrollView(
                        child: IntrinsicWidth(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: items,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      transitionBuilder: (BuildContext ctx, Animation<double> animation,
          Animation<double> secondary, Widget child) {
        final CurvedAnimation curve = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curve,
          child: ScaleTransition(
            alignment: Alignment.topRight,
            scale: Tween<double>(begin: .96, end: 1).animate(curve),
            child: child,
          ),
        );
      },
    );
    if (value != null) {
      onSelected?.call(value);
    } else {
      onCanceled?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (child != null) {
      return InkWell(
        onTap: enabled ? () => _show(context) : null,
        borderRadius: BorderRadius.circular(12),
        child: child,
      );
    }
    return TgaIconButton(
      icon: icon ?? const Icon(Icons.more_vert_rounded),
      iconSize: iconSize,
      tooltip: tooltip,
      onPressed: enabled ? () => _show(context) : null,
      padding: padding,
    );
  }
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
