import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/anime/utils/player_exit_glitch.dart';

void main() {
  test('mpv gets the tunnel proxy of the media and none otherwise', () {
    expect(mpvExitProxyGlitch(51234), 'http://127.0.0.1:51234');
    expect(mpvExitProxyGlitch(null), '');
  });
}
