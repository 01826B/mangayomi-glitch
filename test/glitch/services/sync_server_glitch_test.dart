import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/live_sync/account_glitch.dart';
import 'package:mangayomi/glitch/services/sync_server_glitch.dart';

void main() {
  test('legacy lease is released even when progress cleanup throws', () async {
    final container = ProviderContainer(
      overrides: [
        liveSyncStoreProviderGlitch.overrideWithValue(
          LiveSyncStoreGlitch(
            read: () async => null,
            write: (_) async {},
            readMode: () async => false,
            writeMode: (_) async {},
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    final account = container.read(liveSyncAccountProviderGlitch.notifier);
    await account.ready;
    expect(await account.beginLegacy(), isTrue);
    final failure = StateError('progress was disposed');
    await expectLater(
      glitchEndLegacySync(account, () => throw failure),
      throwsA(same(failure)),
    );
    expect(await account.beginLegacy(), isTrue);
    await glitchEndLegacySync(account, () {});
    expect(await account.beginLegacy(), isTrue);
    account.endLegacy();
  });
}
