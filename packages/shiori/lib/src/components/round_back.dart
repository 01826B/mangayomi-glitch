import 'package:material_ui/material_ui.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../tokens.dart';
import 'icon.dart';

class ShioriRoundBack extends StatelessWidget {
  const ShioriRoundBack({super.key, required this.onPressed, this.buttonKey});

  final VoidCallback onPressed;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: context.shiori.density.minTarget,
    child: Material(
      color: context.shiori.color.ink2,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        key: buttonKey,
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: onPressed,
        icon: const ShioriIcon(
          Symbols.chevron_left_rounded,
          size: ShioriIconSize.large,
        ),
      ),
    ),
  );
}
