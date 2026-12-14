import 'package:flutter/material.dart';

import '../../../core/theme/flai_theme.dart';

class AuthTextField extends StatelessWidget {
  const AuthTextField({
    super.key,
    required this.controller,
    this.label,
    this.hintText,
    this.errorText,
    this.obscureText = false,
    this.readOnly = false,
    this.keyboardType,
    this.textInputAction,
    this.suffix,
    this.autofocus = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String? label;
  final String? hintText;
  final String? errorText;
  final bool obscureText;
  final bool readOnly;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final Widget? suffix;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = FlaiTheme.of(context);
    final hasError = errorText != null;
    final errorStyle = theme.typography.sm.copyWith(
      color: theme.colors.destructive,
    );
    // 预留一行错误位（随字号放大），避免错误出现时下方内容跳动。
    final reservedErrorHeight = (errorStyle.fontSize ?? 13) * 1.5;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 名称在上：label 作为输入框上方的独立一行。
        if (label != null)
          Padding(
            padding: EdgeInsets.only(bottom: theme.spacing.sm),
            child: Text(
              label!,
              style: theme.typography.sm.copyWith(
                color: theme.colors.mutedForeground,
              ),
            ),
          ),
        // 输入区全宽，最小高度 48（≥44pt）。
        Container(
          decoration: BoxDecoration(
            border: Border.all(
              color: hasError ? theme.colors.destructive : theme.colors.border,
            ),
            borderRadius: BorderRadius.circular(theme.radius.md),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: TextField(
              controller: controller,
              obscureText: obscureText,
              readOnly: readOnly,
              keyboardType: keyboardType,
              textInputAction: textInputAction,
              autofocus: autofocus,
              onSubmitted: onSubmitted,
              style: theme.typography.base.copyWith(
                color: theme.colors.foreground,
              ),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: theme.typography.base.copyWith(
                  color: theme.colors.mutedForeground,
                ),
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: theme.spacing.md,
                  vertical: theme.spacing.sm,
                ),
                suffixIcon: suffix,
              ),
            ),
          ),
        ),
        // 错误提示：top=8 与输入框分隔，预留固定最小高度、不设 maxLines，
        // 允许长文本换行，出现/消失时布局不跳动。
        Padding(
          padding: EdgeInsets.only(top: theme.spacing.sm),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: reservedErrorHeight),
            child: Text(
              errorText ?? '',
              style: errorStyle,
            ),
          ),
        ),
      ],
    );
  }
}
