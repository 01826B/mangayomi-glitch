import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/library_update_concurrency_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/app_settings_glitch.dart';
import 'package:mangayomi/glitch/services/live_sync/settings_glitch.dart';

void main() {
  test('library_update is a glitch setting key with a validated shape', () {
    expect(liveSyncSettingKeysGlitch, contains('library_update'));
    expect(liveSyncSettingGroupGlitch('library_update'), 'library_update');
    expect(
      validLiveSyncSettingGlitch(
        'library_update',
        const LibraryUpdateConfigGlitch().toJson(),
      ),
      isTrue,
    );
    expect(
      validLiveSyncSettingGlitch('library_update', {
        'concurrency': 5,
        'per_source': 3,
      }),
      isTrue,
    );
    for (final bad in [
      {'concurrency': 6, 'per_source': 2},
      {'concurrency': 3, 'per_source': 11},
      {'concurrency': 3, 'per_source': 0},
      {'concurrency': 3},
      {'concurrency': 3, 'per_source': 2, 'extra': 1},
      {'concurrency': '3', 'per_source': 2},
      3,
    ]) {
      expect(validLiveSyncSettingGlitch('library_update', bad), isFalse);
    }
  });
}
