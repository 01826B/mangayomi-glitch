import 'package:material_ui/material_ui.dart';

import '../tokens.dart';

class ShioriChromeBand extends StatelessWidget {
  const ShioriChromeBand({
    super.key,
    required this.height,
    required this.child,
  });

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.shiori.color.ink1,
    child: SizedBox(height: height, child: child),
  );
}
