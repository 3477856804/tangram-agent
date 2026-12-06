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

  // Muse 浅色：白底 / 近黑正文 / 浅蓝用户气泡 / #0064E0 强调。
  factory FlaiColors.light() => const FlaiColors(
        background: Color(0xFFFFFFFF),
        foreground: Color(0xFF111111),
        card: Color(0xFFFFFFFF),
        cardForeground: Color(0xFF111111),
        popover: Color(0xFFFFFFFF),
        popoverForeground: Color(0xFF111111),
        primary: Color(0xFF0064E0),
        primaryForeground: Color(0xFFFFFFFF),
        secondary: Color(0xFFF2F2F7),
        secondaryForeground: Color(0xFF111111),
        muted: Color(0xFFF2F2F7),
        mutedForeground: Color(0xFF6B7280),
        accent: Color(0xFFF2F2F7),
        accentForeground: Color(0xFF111111),
        destructive: Color(0xFFFF3B30),
        destructiveForeground: Color(0xFFFFFFFF),
        border: Color(0xFFE5E5EA),
        input: Color(0xFFE5E5EA),
        ring: Color(0xFF0064E0),
        userBubble: Color(0xFFD6E9FF),
        userBubbleForeground: Color(0xFF111111),
        assistantBubble: Color(0xFFF2F2F7),
        assistantBubbleForeground: Color(0xFF111111),
      );

  // Muse 深色：纯黑 / 纯白正文 / 深蓝用户气泡 / #0082FB 强调。
  factory FlaiColors.dark() => const FlaiColors(
        background: Color(0xFF000000),
        foreground: Color(0xFFFFFFFF),
        card: Color(0xFF1C1C1E),
        cardForeground: Color(0xFFFFFFFF),
        popover: Color(0xFF1C1C1E),
        popoverForeground: Color(0xFFFFFFFF),
        primary: Color(0xFF0082FB),
        primaryForeground: Color(0xFFFFFFFF),
        secondary: Color(0xFF2C2C2E),
        secondaryForeground: Color(0xFFFFFFFF),
        muted: Color(0xFF2C2C2E),
        mutedForeground: Color(0xFF8E8E93),
        accent: Color(0xFF2C2C2E),
        accentForeground: Color(0xFFFFFFFF),
        destructive: Color(0xFF7F1D1D),
        destructiveForeground: Color(0xFFFFFFFF),
        border: Color(0xFF2C2C2E),
        input: Color(0xFF2C2C2E),
        ring: Color(0xFF6E9BFF),
        userBubble: Color(0xFF1E3A5F),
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
