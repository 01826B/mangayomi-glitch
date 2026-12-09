import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../tokens.dart';
import 'round_back.dart';

class ShioriStatusColumn extends StatelessWidget {
  const ShioriStatusColumn({
    super.key,
    required this.visible,
    required this.backTop,
    required this.canPop,
    required this.onBack,
    this.barHeight = kToolbarHeight,
    this.backingKey,
    this.backButtonKey,
  });

  final ValueListenable<bool> visible;
  final double backTop;
  final bool canPop;
  final VoidCallback onBack;
  final double barHeight;
  final Key? backingKey;
  final Key? backButtonKey;

  @override
  Widget build(BuildContext context) {
    final target = context.shiori.density.minTarget;
    final center = ShioriLayout.columnCenter;
    final duration = ShioriMotion.of(context, ShioriMotion.standard);
    return Positioned.fill(
      child: ValueListenableBuilder(
        valueListenable: visible,
        builder: (context, shown, _) => Stack(
          children: [
            AnimatedPositioned(
              duration: duration,
              curve: ShioriMotion.standardCurve,
              top: barHeight,
              right: center - target / 2 - ShioriSpace.s4,
              width: target + ShioriSpace.s8,
              height: backTop - ShioriSpace.s16 - barHeight,
              child: shown
                  ? IgnorePointer(
                      child: DecoratedBox(
                        key: backingKey,
                        decoration: ShapeDecoration(
                          color: context.shiori.color.ink1,
                          shape: const RoundedRectangleBorder(
                            borderRadius: BorderRadius.vertical(
                              bottom: Radius.circular(ShioriShape.pill),
                            ),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            if (canPop)
              AnimatedPositioned(
                duration: duration,
                curve: ShioriMotion.standardCurve,
                top: backTop,
                right: center - target / 2,
                child: shown
                    ? ShioriRoundBack(
                        buttonKey: backButtonKey,
                        onPressed: onBack,
                      )
                    : const SizedBox.shrink(),
              ),
          ],
        ),
      ),
    );
  }
}
