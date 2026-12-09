import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/utils/mobile_seek_shortcuts_glitch.dart';
import 'package:mangayomi/modules/reader_common/key_bindings.dart';

void main() {
  test('arrow seek shortcuts seek by the short step off TV', () {
    final seeks = <int>[];
    final map = mobileSeekShortcutsGlitch(seeks.add);
    map[PlayerShortcut.seekBackShort]!();
    map[PlayerShortcut.seekForwardShort]!();
    expect(seeks, [-5, 5]);
  });
}
