import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/download_engine/android_service_glitch.dart';
import 'package:mangayomi/glitch/services/translate/novel_translation_runtime_glitch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android translation holds the shared service and stops on timeout until resume', () async {
    var wifi = true;
    final calls = <String>[];
    final manager = DownloadServiceGlitch(
      supported: true,
      send: (method, _) async => calls.add(method),
    );
    final runtime = NovelTranslationRuntimeGlitch(
      ios: false,
      android: true,
      downloads: manager,
      network: () async => [
        wifi ? ConnectivityResult.wifi : ConnectivityResult.mobile,
      ],
    );
    Future<bool> check(bool foreground, {int remaining = 1}) => runtime.check(
      remaining: remaining,
      foreground: foreground,
      wifiOnly: true,
    );
    try {
      expect(await check(false), isFalse);
      expect(await check(true), isTrue);
      expect(manager.running.value, isTrue);
      expect(await check(false), isTrue);
      wifi = false;
      expect(await check(false), isFalse);
      expect(manager.running.value, isTrue);
      wifi = true;
      expect(await check(false), isTrue);
      await manager.halt();
      expect(await check(false), isFalse);
      expect(await check(true), isFalse);
      manager.didChangeAppLifecycleState(AppLifecycleState.resumed);
      runtime.resume();
      expect(await check(true), isTrue);
      expect(calls, contains('stop'));
    } finally {
      await runtime.close();
    }
  });

  test('iOS owns a separate lease and pauses on expiry without erasing pending work', () async {
    const channel = MethodChannel('test/translation-runtime');
    var active = false;
    final calls = <Map<dynamic, dynamic>>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'preparation') {
        final args = call.arguments as Map;
        calls.add(args);
        active = (args['remaining'] as int) > 0;
      }
      return active;
    });
    final runtime = NovelTranslationRuntimeGlitch(
      ios: true,
      android: false,
      channel: channel,
      enabled: () async => true,
      network: () async => [ConnectivityResult.wifi],
    );
    Future<bool> check(bool foreground) =>
        runtime.check(remaining: 2, foreground: foreground, wifiOnly: true);
    try {
      expect(await check(false), isFalse);
      expect(calls, isEmpty);
      active = true;
      expect(await check(false), isTrue);
      expect(calls.single['translation'], isTrue);
      expect(await check(false), isTrue);
      expect(calls, hasLength(1));
      active = false;
      expect(await check(false), isFalse);
      expect(await check(true), isFalse);
      runtime.resume();
      expect(await check(true), isTrue);
    } finally {
      await runtime.close();
      expect(calls.last['remaining'], 0);
      expect(calls.last['translation'], isTrue);
      messenger.setMockMethodCallHandler(channel, null);
    }
  });
  for (final ios in [false, true]) {
    test(
      'independent translation owners retain the shared lease, iOS=$ios',
      () async {
        const channel = MethodChannel('test/shared-translation-runtime');
        var active = false;
        final totals = <int>[];
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'preparation') {
            totals.add(call.arguments['remaining'] as int);
            active = totals.last > 0;
          }
          return active;
        });
        final manager = DownloadServiceGlitch(
          supported: !ios,
          send: (method, data) async {
            if (method == 'update') totals.add(data!['count'] as int);
            active = method == 'update';
          },
        );
        NovelTranslationRuntimeGlitch make() => NovelTranslationRuntimeGlitch(
          ios: ios,
          android: !ios,
          channel: channel,
          downloads: manager,
          enabled: () async => true,
          network: () async => [ConnectivityResult.wifi],
        );
        final first = make(), second = make();
        try {
          expect(
            await first.check(remaining: 2, foreground: true, wifiOnly: true),
            isTrue,
          );
          expect(
            await second.check(remaining: 1, foreground: true, wifiOnly: true),
            isTrue,
          );
          expect(totals.last, 3);
          await first.close();
          expect(active, isTrue);
          expect(totals.last, 1);
          expect(
            await second.check(remaining: 1, foreground: false, wifiOnly: true),
            isTrue,
          );
          await second.close();
          expect(active, isFalse);
        } finally {
          await first.close();
          await second.close();
          messenger.setMockMethodCallHandler(channel, null);
        }
      },
    );
  }
}
