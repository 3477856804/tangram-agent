import 'package:flutter/material.dart';

import 'dsh_motion.dart';
import 'dsh_tokens.dart';
import 'tga_glass.dart';

class TgaAnchorMenuItem {
  const TgaAnchorMenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool destructive;
}

Future<void> showTgaAnchorMenu<T>({
  required BuildContext context,
  required GlobalKey anchorKey,
  required List<TgaAnchorMenuItem> items,
}) async {
  final RenderBox? box = anchorKey.currentContext?.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize || !mountedOf(context)) return;
  final Offset anchor = box.localToGlobal(Offset.zero);
  final Size anchorSize = box.size;

  await showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭菜单',
    barrierColor: Colors.transparent,
    transitionDuration: DshMotion.reduced(context) ? Duration.zero : DshMotion.fast,
    pageBuilder: (BuildContext ctx, Animation<double> a, Animation<double> sa) =>
        const SizedBox.shrink(),
    transitionBuilder: (BuildContext ctx, Animation<double> animation,
        Animation<double> secondary, Widget child) {
      final CurvedAnimation curve = CurvedAnimation(
        parent: animation,
        curve: DshMotion.standard,
        reverseCurve: DshMotion.gentle,
      );
      return _AnchorMenuLayer(
        animation: curve,
        anchor: anchor,
        anchorSize: anchorSize,
        items: items,
      );
    },
  );
}

bool mountedOf(BuildContext context) => context.mounted;

class _AnchorMenuLayer extends StatelessWidget {
  const _AnchorMenuLayer({
    required this.animation,
    required this.anchor,
    required this.anchorSize,
    required this.items,
  });

  final Animation<double> animation;
  final Offset anchor;
  final Size anchorSize;
  final List<TgaAnchorMenuItem> items;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    final Size screen = MediaQuery.sizeOf(context);
    const double menuWidth = 224;
    const double edge = 12;

    final double rightSpace = screen.width - anchor.dx - anchorSize.width;
    final double left = rightSpace >= menuWidth + edge
        ? anchor.dx + anchorSize.width - menuWidth
        : (anchor.dx >= menuWidth + edge
            ? anchor.dx - menuWidth
            : edge);
    final double top = anchor.dy + anchorSize.height + 8;
    final double maxH = screen.height - top - edge;

    final Offset pivot = Offset(
      (left + menuWidth - (anchor.dx + anchorSize.width / 2)) / menuWidth + 0.5,
      0,
    );
    final double scaled = 0.86 + 0.14 * animation.value;

    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            onTap: () => Navigator.of(context).pop(),
            behavior: HitTestBehavior.opaque,
            child: const ColoredBox(color: Color(0x01000000)),
          ),
        ),
        Positioned(
          left: left,
          top: top,
          child: FadeTransition(
            opacity: animation,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH > 0 ? maxH : 240),
              child: Transform(
                alignment: Alignment(pivot.dx.clamp(0.0, 1.0), pivot.dy),
                transform: Matrix4.identity()..scale(scaled),
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    width: menuWidth,
                    decoration: TgaGlass.panel(context, radius: DshR.panel),
                    padding: const EdgeInsets.symmetric(vertical: DshSpace.x6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(DshR.panel),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            for (final TgaAnchorMenuItem item in items)
                              _MenuItem(
                                item: item,
                                color: item.destructive
                                    ? Theme.of(context).colorScheme.error
                                    : c.labelPrimary,
                              ),
                          ],
                        ),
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
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({required this.item, required this.color});

  final TgaAnchorMenuItem item;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final DshPalette c = DshPalette.of(context);
    return InkWell(
      onTap: () {
        Navigator.of(context).pop();
        item.onTap();
      },
      child: SizedBox(
        height: 50,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: DshSpace.x16),
          child: Row(
            children: <Widget>[
              Icon(item.icon, size: 20, color: c.labelSecondary),
              const SizedBox(width: DshSpace.x12),
              Expanded(
                child: Text(
                  item.label,
                  style: DshType.body15.copyWith(color: color),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (item.trailing != null) item.trailing!,
            ],
          ),
        ),
      ),
    );
  }
}
