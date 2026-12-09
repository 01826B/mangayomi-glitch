import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'ad-hoc macOS login persists in login keychain across store instances',
    () async {
      String? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        final options = args['options'] as Map;
        if (options['usesDataProtectionKeychain'] == 'true') {
          throw PlatformException(
            code: 'Unexpected security result code',
            details: -34018,
          );
        }
        expect(options['usesDataProtectionKeychain'], 'false');
        if (call.method == 'write') saved = args['value'] as String;
        return call.method == 'read' ? saved : null;
      });
      final store = LiveSyncStoreGlitch();
      expect(await store.read(), isNull);
      await store.write('session');
      expect(await LiveSyncStoreGlitch().read(), 'session');
      await store.write('{"session":null}');
      expect(await LiveSyncStoreGlitch().read(), '{"session":null}');
    },
  );

  test(
    'existing protected session migrates without deleting its original',
    () async {
      String? saved;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = call.arguments as Map;
        final protected =
            (args['options'] as Map)['usesDataProtectionKeychain'] == 'true';
        if (call.method == 'read') return protected ? 'existing' : saved;
        expect(call.method, 'write');
        expect(protected, isFalse);
        saved = args['value'] as String;
        return null;
      });
      expect(await LiveSyncStoreGlitch().read(), 'existing');
      expect(saved, 'existing');
    },
  );

  test(
    'locked or denied keychains remain errors, without writing a session',
    () async {
      for (final code in [-25308, -25293]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'read');
          throw PlatformException(
            code: 'Unexpected security result code',
            details: code,
          );
        });
        await expectLater(
          LiveSyncStoreGlitch().read(),
          throwsA(isA<PlatformException>()),
        );
      }
    },
  );
}
