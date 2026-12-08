import 'package:flutter/material.dart';

class FlaiColors {
  final Color background;
  final Color foreground;
  final Color card;
  final Color cardForeground;
  final Color popover;
  final Color popoverForeground;
  final Color primary;
  final Color primaryForeground;
  final Color secondary;
  final Color secondaryForeground;
  final Color muted;
  final Color mutedForeground;
  final Color accent;
  final Color accentForeground;
  final Color destructive;
  final Color destructiveForeground;
  final Color border;
  final Color input;
  final Color ring;
  final Color userBubble;
  final Color userBubbleForeground;
  final Color assistantBubble;
  final Color assistantBubbleForeground;

  const FlaiColors({
    required this.background,
    required this.foreground,
    required this.card,
    required this.cardForeground,
    required this.popover,
    required this.popoverForeground,
    required this.primary,
    required this.primaryForeground,
    required this.secondary,
    required this.secondaryForeground,
    required this.muted,
    required this.mutedForeground,
    required this.accent,
    required this.accentForeground,
    required this.destructive,
    required this.destructiveForeground,
    required this.border,
    required this.input,
    required this.ring,
    required this.userBubble,
    required this.userBubbleForeground,
    required this.assistantBubble,
    required this.assistantBubbleForeground,
  });

  // Muse 浅色：DE 实测 AuraColorsPaletteKt——画布 #FFFCFCFC / 主文字 #FF111112 /
  // 强调 #FF0064D4 / 错误 #FFFF3040（见 docs/ui-reference/design-tokens.md §10.6）。
  factory FlaiColors.light() => const FlaiColors(
        background: Color(0xFFFCFCFC),
        foreground: Color(0xFF111112),
        card: Color(0xFFFFFFFF),
        cardForeground: Color(0xFF111112),
        popover: Color(0xFFFFFFFF),
        popoverForeground: Color(0xFF111112),
        primary: Color(0xFF0064D4),
        primaryForeground: Color(0xFFFFFFFF),
        secondary: Color(0xFFF1F4F7),
        secondaryForeground: Color(0xFF111112),
        muted: Color(0xFFF1F4F7),
        mutedForeground: Color(0xFF6B7280),
        accent: Color(0xFFF1F4F7),
        accentForeground: Color(0xFF111112),
        destructive: Color(0xFFFF3040),
        destructiveForeground: Color(0xFFFFFFFF),
        border: Color(0xFFE9EAEB),
        input: Color(0xFFE9EAEB),
        ring: Color(0xFF0064D4),
        // Muse 实测 bubble #EEEFF0（§10.6），中性灰气泡。
        userBubble: Color(0xFFEEEFF0),
        userBubbleForeground: Color(0xFF111111),
        assistantBubble: Color(0xFFF2F2F7),
        assistantBubbleForeground: Color(0xFF111111),
      );

  // Muse 深色：DE 实测——画布 #FF050505 / 主文字 #FFF5F5F5 / 强调 #FF007FFD /
  // 表面 #FF1C2B33 / 错误 #FFE7354A。
  factory FlaiColors.dark() => const FlaiColors(
        background: Color(0xFF050505),
        foreground: Color(0xFFF5F5F5),
        card: Color(0xFF1C2B33),
        cardForeground: Color(0xFFFFFFFF),
        popover: Color(0xFF1C2B33),
        popoverForeground: Color(0xFFFFFFFF),
        primary: Color(0xFF007FFD),
        primaryForeground: Color(0xFFFFFFFF),
        secondary: Color(0xFF1F1F1F),
        secondaryForeground: Color(0xFFF5F5F5),
        muted: Color(0xFF1F1F1F),
        mutedForeground: Color(0xFF8E8E93),
        accent: Color(0xFF1F1F1F),
        accentForeground: Color(0xFFFFFFFF),
        destructive: Color(0xFFE7354A),
        destructiveForeground: Color(0xFFFFFFFF),
        border: Color(0xFF343638),
        input: Color(0xFF343638),
        ring: Color(0xFF007FFD),
        userBubble: Color(0xFF2D2E30),
        userBubbleForeground: Color(0xFFFFFFFF),
        assistantBubble: Color(0xFF1C1C1E),
        assistantBubbleForeground: Color(0xFFFFFFFF),
      );

  factory FlaiColors.ios() => const FlaiColors(
        background: Color(0xFFF2F2F7),
        foreground: Color(0xFF000000),
        card: Color(0xFFFFFFFF),
        cardForeground: Color(0xFF000000),
        popover: Color(0xFFFFFFFF),
        popoverForeground: Color(0xFF000000),
        primary: Color(0xFF007AFF),
        primaryForeground: Color(0xFFFFFFFF),
        secondary: Color(0xFFE5E5EA),
        secondaryForeground: Color(0xFF000000),
        muted: Color(0xFFE5E5EA),
        mutedForeground: Color(0xFF8E8E93),
        accent: Color(0xFF007AFF),
        accentForeground: Color(0xFFFFFFFF),
        destructive: Color(0xFFFF3B30),
        destructiveForeground: Color(0xFFFFFFFF),
        border: Color(0xFFD1D1D6),
        input: Color(0xFFD1D1D6),
        ring: Color(0xFF007AFF),
        userBubble: Color(0xFF007AFF),
        userBubbleForeground: Color(0xFFFFFFFF),
        assistantBubble: Color(0xFFE5E5EA),
        assistantBubbleForeground: Color(0xFF000000),
      );

  factory FlaiColors.premium() => const FlaiColors(
        background: Color(0xFF0A0A0F),
        foreground: Color(0xFFEEEEF0),
        card: Color(0xFF12121A),
        cardForeground: Color(0xFFEEEEF0),
        popover: Color(0xFF12121A),
        popoverForeground: Color(0xFFEEEEF0),
        primary: Color(0xFF818CF8),
        primaryForeground: Color(0xFFFFFFFF),
        secondary: Color(0xFF1E1E2E),
        secondaryForeground: Color(0xFFEEEEF0),
        muted: Color(0xFF1E1E2E),
        mutedForeground: Color(0xFF71717A),
        accent: Color(0xFF6366F1),
        accentForeground: Color(0xFFFFFFFF),
        destructive: Color(0xFFEF4444),
        destructiveForeground: Color(0xFFFFFFFF),
        border: Color(0xFF1E1E2E),
        input: Color(0xFF1E1E2E),
        ring: Color(0xFF818CF8),
        userBubble: Color(0xFF6366F1),
        userBubbleForeground: Color(0xFFFFFFFF),
        assistantBubble: Color(0xFF1E1E2E),
        assistantBubbleForeground: Color(0xFFEEEEF0),
      );

  FlaiColors copyWith({
    Color? background,
    Color? foreground,
    Color? card,
    Color? cardForeground,
    Color? popover,
    Color? popoverForeground,
    Color? primary,
    Color? primaryForeground,
    Color? secondary,
    Color? secondaryForeground,
    Color? muted,
    Color? mutedForeground,
    Color? accent,
    Color? accentForeground,
    Color? destructive,
    Color? destructiveForeground,
    Color? border,
    Color? input,
    Color? ring,
    Color? userBubble,
    Color? userBubbleForeground,
    Color? assistantBubble,
    Color? assistantBubbleForeground,
  }) {
    return FlaiColors(
      background: background ?? this.background,
      foreground: foreground ?? this.foreground,
      card: card ?? this.card,
      cardForeground: cardForeground ?? this.cardForeground,
      popover: popover ?? this.popover,
      popoverForeground: popoverForeground ?? this.popoverForeground,
      primary: primary ?? this.primary,
      primaryForeground: primaryForeground ?? this.primaryForeground,
      secondary: secondary ?? this.secondary,
      secondaryForeground: secondaryForeground ?? this.secondaryForeground,
      muted: muted ?? this.muted,
      mutedForeground: mutedForeground ?? this.mutedForeground,
      accent: accent ?? this.accent,
      accentForeground: accentForeground ?? this.accentForeground,
      destructive: destructive ?? this.destructive,
      destructiveForeground:
          destructiveForeground ?? this.destructiveForeground,
      border: border ?? this.border,
      input: input ?? this.input,
      ring: ring ?? this.ring,
      userBubble: userBubble ?? this.userBubble,
      userBubbleForeground: userBubbleForeground ?? this.userBubbleForeground,
      assistantBubble: assistantBubble ?? this.assistantBubble,
      assistantBubbleForeground:
          assistantBubbleForeground ?? this.assistantBubbleForeground,
    );
  }
}
