import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../design/dsh_motion.dart';
import '../../../../design/dsh_tokens.dart';
import '../../../../design/tga_glass.dart';
import '../../../../ui/i18n/tga_strings.dart';
import '../chat_experience_config.dart';

class _QuickPrompt {
  const _QuickPrompt(this.icon, this.label);

  final IconData icon;
  final String label;
}

/// 空态快捷指令：仅在调用方提供 onSuggestion 时展示（无回调的旧调用点
/// 保持原视觉），点击即把文案交给真实发送链路。
const List<_QuickPrompt> _quickPrompts = <_QuickPrompt>[
  _QuickPrompt(Icons.auto_awesome_rounded, '帮我梳理这段内容'),
  _QuickPrompt(Icons.lightbulb_outline_rounded, '用一句话解释这个概念'),
  _QuickPrompt(Icons.edit_note_rounded, '帮我起草一段文案'),
  _QuickPrompt(Icons.checklist_rounded, '帮我做个本周计划'),
];

/// 空会话态（设计稿 2026-11-12）：居中的品牌组合（七巧板鹿标 + 问候语），
/// 紧跟输入区。底部功能行（加号 / 深度思考 / 智能搜索 / TGA 引擎）由输入区
/// composer 承载；此处仅保留一排轻量快捷指令，带语义标签与按压反馈。
class FlaiEmptyChatState extends StatelessWidget {
  final ChatExperienceConfig config;

  /// 输入区（由 home 页传入，保证与空态一起垂直居中）。
  final Widget? footer;

  /// 快捷指令回调：非空时展示一排快捷指令，点击把文案交给真实发送链路；
  /// 为 null 的旧调用点不渲染快捷指令，保持原有视觉。
  final ValueChanged<String>? onSuggestion;

  const FlaiEmptyChatState({
    super.key,
    required this.config,
    this.footer,
    this.onSuggestion,
  });

  /// 问候语按时段动态（用户实测反馈 2026-11-13）：
  /// <5 夜深了 / <9 早上好 / <12 上午好 / <14 中午好 / <18 下午好 / 其余 晚上好。
  static String _greetKey() {
    final int hour = DateTime.now().hour;
    if (hour < 5) return 'home.greet.night';
    if (hour < 9) return 'home.greet.early';
    if (hour < 12) return 'home.greet.am';
    if (hour < 14) return 'home.greet.noon';
    if (hour < 18) return 'home.greet.afternoon';
    return 'home.greet.evening';
  }

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    // Muse strings.xml 实测 0x7f1201cf：首页主标题为「请问需要什么帮助？」，
    // 居中的 How can I help；时段问候降为副标题，不丢失原有的时段语义。
    final String title = context.t('muse.homeTitle');
    final String timeGreeting = context.t(_greetKey());

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        DshSpace.x24,
        DshSpace.x8,
        DshSpace.x24,
        DshSpace.x16,
      ),
      child: Column(
        // Muse 式：大标题左对齐，头像/名字留在顶栏，正文从左上角起排。
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          // TGA 自有吉祥物（鹿耳 + 黑西装 + 几何鹿角标），白底/透明底两版；
          // 这是 TGA 自己的品牌资产，替换掉此前误用的 Muse 形象。
          DshFadeSlideIn(
            duration: DshMotion.entrance,
            offsetY: 12,
            child: Center(
              child: Semantics(
                label: 'TGA 助手',
                child: Image.asset(
                  c.isDark
                      ? 'assets/brand/tga_mascot_transparent.webp'
                      : 'assets/brand/tga_mascot_white.webp',
                  width: 132,
                  height: 132,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
          const SizedBox(height: DshSpace.x12),
          DshFadeSlideIn(
            duration: DshMotion.entrance,
            offsetY: 8,
            child: Text(
              title,
              // Muse AuraOptimisticAi2 largeTitle1 = 48sp/52（DEX 实测 §10.1），
              // 首页大问候逐像素对齐原版。
              style: DshType.largeTitle1.copyWith(color: c.labelPrimary),
            ),
          ),
          if (timeGreeting.isNotEmpty ||
              config.resolvedGreetingSubtitle.isNotEmpty)
            DshFadeSlideIn(
              delay: const Duration(milliseconds: 70),
              duration: DshMotion.normal,
              offsetY: 8,
              child: Padding(
                padding: const EdgeInsets.only(top: DshSpace.x8),
                child: Text(
                  config.resolvedGreetingSubtitle.isNotEmpty
                      ? '$timeGreeting · ${config.resolvedGreetingSubtitle}'
                      : timeGreeting,
                  style: DshType.body15.copyWith(
                    color: c.labelSecondary,
                    height: 1.45,
                  ),
                ),
              ),
            ),
          if (onSuggestion != null) ...<Widget>[
            const SizedBox(height: DshSpace.x24),
            Text(
              '试试这样问',
              style: DshType.xxs12m.copyWith(
                color: c.labelTertiary,
                letterSpacing: 0.2,
              ),
            ),
            const SizedBox(height: DshSpace.x12),
            Wrap(
              alignment: WrapAlignment.start,
              spacing: DshSpace.x8,
              runSpacing: DshSpace.x8,
              children: _quickPrompts
                  .asMap()
                  .entries
                  .map(
                    (MapEntry<int, _QuickPrompt> e) => DshFadeSlideIn(
                      delay: Duration(milliseconds: 120 + e.key * 45),
                      duration: DshMotion.normal,
                      offsetY: 8,
                      child: _QuickPromptChip(
                        prompt: e.value,
                        onTap: () => onSuggestion!(e.value.label),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ],
          const SizedBox(height: DshSpace.x24),
          if (footer != null) footer!,
        ],
      ),
    );
  }
}

class _QuickPromptChip extends StatelessWidget {
  const _QuickPromptChip({required this.prompt, required this.onTap});

  final _QuickPrompt prompt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return Semantics(
      button: true,
      label: '快捷指令：${prompt.label}',
      child: Material(
        color: Colors.transparent,
        child: Ink(
          // 轻量玻璃：多个快捷卡片同屏，用纯 paint 避免多层 BackdropFilter。
          decoration: TgaGlass.surface(
            context: context,
            radius: 999,
            opacity: c.isDark ? 0.08 : 0.45,
            borderColor: c.isDark ? null : c.borderL2,
          ),
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            borderRadius: BorderRadius.circular(999),
            splashColor: c.pressed,
            highlightColor: c.hover,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: DshSpace.x12,
                vertical: 9,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(prompt.icon, size: 15, color: c.labelSecondary),
                  const SizedBox(width: DshSpace.x6),
                  Text(
                    prompt.label,
                    style: DshType.xxs12.copyWith(
                      fontSize: 13,
                      height: 18 / 13,
                      color: c.labelPrimary,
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
}
