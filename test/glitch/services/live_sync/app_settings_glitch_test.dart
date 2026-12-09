import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/services/live_sync/app_settings_glitch.dart';

void main() {
  test('every local manga upscale mode passes the live sync validator', () {
    for (final mode in [
      'off',
      'waifu2x',
      'anime4k',
      'realcugan',
      'realesrgan',
      'mangajanai',
      'illustrationjanai',
      'janaiSpan',
    ]) {
      expect(
        validLiveSyncSettingGlitch('manga_upscale', mode),
        isTrue,
        reason: mode,
      );
    }
    expect(validLiveSyncSettingGlitch('manga_upscale', 'remote'), isFalse);
    expect(validLiveSyncSettingGlitch('manga_upscale', 8), isFalse);
  });
}
