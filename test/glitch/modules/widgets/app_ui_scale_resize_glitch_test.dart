import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/modules/widgets/app_ui_scale.dart';
import 'package:mangayomi/utils/platform_utils.dart';

void main() {
  for (final scale in [1.0, 1.25]) {
    testWidgets('window resizing preserves proportions at scale $scale', (
      tester,
    ) async {
      debugIsTvOverride = false;
      addTearDown(() => debugIsTvOverride = null);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final navigator = GlobalKey<NavigatorState>();
      const marker = ValueKey('square');
      Widget page() => const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(key: marker, width: 100, height: 100),
        ),
      );
      tester.view.physicalSize = const Size(1024, 1366);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          builder: (_, child) => AppUiScale(scale: scale, child: child!),
          home: page(),
        ),
      );
      for (final size in [
        const Size(1024, 1366),
        const Size(480, 1000),
        const Size(820, 600),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final box = tester.renderObject<RenderBox>(find.byKey(marker));
        final extent =
            box.localToGlobal(const Offset(100, 100)) -
            box.localToGlobal(Offset.zero);
        expect(extent.dx, closeTo(100 * scale, 0.01));
        expect(extent.dy, closeTo(extent.dx, 0.01));
        expect(
          MediaQuery.sizeOf(tester.element(find.byKey(marker))),
          Size(size.width / scale, size.height / scale),
        );
        navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => page()),
        );
        await tester.pumpAndSettle();
        final next = tester.renderObject<RenderBox>(find.byKey(marker));
        final nextExtent =
            next.localToGlobal(const Offset(100, 100)) -
            next.localToGlobal(Offset.zero);
        expect(nextExtent, extent);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }
}
