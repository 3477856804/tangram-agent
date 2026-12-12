import 'package:flutter/material.dart';

import '../../../../design/dsh_motion.dart';
import '../../../../design/dsh_tokens.dart';
import '../../../../ui/i18n/tga_strings.dart';
import '../chat_experience_config.dart';

class FlaiEmptyChatState extends StatelessWidget {
  final ChatExperienceConfig config;

  final Widget? footer;

  final ValueChanged<String>? onSuggestion;

  const FlaiEmptyChatState({
    super.key,
    required this.config,
    this.footer,
    this.onSuggestion,
  });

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
    final String timeGreeting = context.t(_greetKey());
    final String greeting = config.resolvedGreetingSubtitle.isNotEmpty
        ? '$timeGreeting · ${config.resolvedGreetingSubtitle}'
        : timeGreeting;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          DshSpace.x24,
          DshSpace.x8,
          DshSpace.x24,
          DshSpace.x16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (greeting.isNotEmpty)
              DshFadeSlideIn(
                duration: DshMotion.entrance,
                offsetY: 8,
                child: Text(
                  greeting,
                  textAlign: TextAlign.center,
                  style: DshType.base16.copyWith(
                    color: c.labelSecondary,
                    height: 1.45,
                  ),
                ),
              ),
            if (footer != null) footer!,
          ],
        ),
      ),
    );
  }
}
