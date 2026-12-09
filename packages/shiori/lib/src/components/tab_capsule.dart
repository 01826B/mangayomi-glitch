import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'icon.dart';

class ShioriCapsuleItem {
  const ShioriCapsuleItem({
    required this.icon,
    required this.selectedIcon,
    required this.tooltip,
    required this.onPressed,
  });

  final Widget icon;
  final Widget selectedIcon;
  final String tooltip;
  final VoidCallback onPressed;
}

class ShioriTabCapsule extends StatelessWidget {
  const ShioriTabCapsule({
    super.key,
    required this.items,
    required this.selectedIndex,
  });

  final List<ShioriCapsuleItem> items;
  final int selectedIndex;

  @override
  Widget build(BuildContext context) {
    final color = context.shiori.color;
    final target = context.shiori.density.minTarget;
    return Material(
      color: color.ink2,
      shape: StadiumBorder(side: BorderSide(color: color.hairline)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(ShioriSpace.s4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, item) in items.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: ShioriSpace.s4),
                child: Semantics(
                  selected: i == selectedIndex,
                  child: IconButton(
                    style: IconButton.styleFrom(
                      backgroundColor: i == selectedIndex
                          ? color.ink0
                          : Colors.transparent,
                      shape: const CircleBorder(),
                    ),
                    tooltip: item.tooltip,
                    iconSize: ShioriIconSize.large.value,
                    color: i == selectedIndex ? color.accentInk : color.fg,
                    constraints: BoxConstraints.tightFor(
                      width: target,
                      height: target,
                    ),
                    onPressed: item.onPressed,
                    icon: i == selectedIndex ? item.selectedIcon : item.icon,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
