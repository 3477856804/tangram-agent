import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'dsh_tokens.dart';
import 'tga_glass_controls.dart';

class TgaSidebarToggleOverlay extends StatelessWidget {
  const TgaSidebarToggleOverlay({
    super.key,
    required this.drawerOpen,
    required this.visible,
    required this.onToggle,
  });

  final bool drawerOpen;
  final bool visible;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final EdgeInsets padding = MediaQuery.paddingOf(context);
    final String label = drawerOpen ? '收起侧栏' : '打开侧栏';

    return Positioned(
            left: DshDs.gap16,
      top: padding.top + DshDs.gap8,
      child: Semantics(
        button: true,
        label: label,
        tooltip: label,
        child: TgaGlassIconButton(
          icon: drawerOpen ? Icons.close_rounded : Icons.menu_rounded,
          tooltip: label,
          semanticLabel: label,
          size: DshDs.minTap,
          iconSize: DshDs.iconGlyph,
          onTap: onToggle,
        ),
      ),
    );
  }
}
