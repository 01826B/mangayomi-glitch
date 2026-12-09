import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

class ShioriStatusPill extends StatelessWidget {
  const ShioriStatusPill({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: ShioriScrim.underText,
        borderRadius: BorderRadius.circular(ShioriShape.cover),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: ShioriSpace.s8,
          vertical: ShioriSpace.s4,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: ShioriSpace.s8,
          children: children,
        ),
      ),
    ),
  );
}

class ShioriStatusDots extends StatelessWidget {
  const ShioriStatusDots(this.colors, {super.key});

  final List<Color> colors;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: ShioriSpace.s4,
    children: [for (final color in colors) ShioriStatusDot(color)],
  );
}

class ShioriStatusDot extends StatelessWidget {
  const ShioriStatusDot(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: ShioriSpace.s4,
    child: DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    ),
  );
}
