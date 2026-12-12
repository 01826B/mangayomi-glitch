import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:mangayomi/glitch/modules/more/settings/upscale_log_screen_glitch.dart';
import 'package:mangayomi/glitch/services/upscale/upscale_log_glitch.dart';

class _LogStore extends UpscaleLogStoreGlitch {
  @override
  bool enabled = false;

  @override
  final entries = <UpscaleLogEntryGlitch>[];

  @override
  Future<void> load() async {}

  @override
  Future<void> setEnabled(bool value) async {
    enabled = value;
    notifyListeners();
  }

  @override
  Future<void> clear() async {
    entries.clear();
    notifyListeners();
  }
}

void main() {
  testWidgets('log recording is opt-in and exposes a checkbox', (tester) async {
    final store = _LogStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(home: UpscaleLogScreenGlitch(store: store)),
    );
    await tester.pumpAndSettle();

    final checkbox = find.byType(CheckboxListTile);
    expect(tester.widget<CheckboxListTile>(checkbox).value, isFalse);
    expect(find.text('No saved logs'), findsOneWidget);

    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(checkbox).value, isTrue);
  });

  testWidgets('shows local time and failure details and can clear while off', (
    tester,
  ) async {
    final store = _LogStore();
    addTearDown(store.dispose);
    final time = DateTime(2026, 2, 3, 21, 8, 7).toUtc();
    store.entries.addAll([
      UpscaleLogEntryGlitch(
        time: time,
        mode: 1,
        backend: 'native',
        elapsed: const Duration(milliseconds: 70),
        failure: 'model_missing',
      ),
      UpscaleLogEntryGlitch(
        time: time.subtract(const Duration(seconds: 1)),
        mode: 3,
        backend: 'assistant',
        elapsed: const Duration(milliseconds: 200),
      ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
          child: child!,
        ),
        home: UpscaleLogScreenGlitch(store: store),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('waifu2x · Failed'), findsOneWidget);
    expect(find.text('Real-CUGAN · Success'), findsOneWidget);
    expect(find.textContaining('Model files missing'), findsOneWidget);
    expect(find.textContaining('21:08:07'), findsOneWidget);
    expect(find.textContaining('Glitch Assistant · 200 ms'), findsOneWidget);

    await tester.tap(find.text('Delete all logs'));
    await tester.pumpAndSettle();
    expect(find.text('Delete all model logs?'), findsOneWidget);
    await tester.tap(find.text('Delete logs'));
    await tester.pumpAndSettle();

    expect(store.enabled, isFalse);
    expect(find.text('No saved logs'), findsOneWidget);
    expect(find.text('waifu2x · Failed'), findsNothing);
  });
}
