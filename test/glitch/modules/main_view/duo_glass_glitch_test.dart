import 'package:flutter_test/flutter_test.dart';
import 'package:mangayomi/glitch/modules/main_view/duo_glass_glitch.dart';
import 'package:shiori/shiori.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('nav icons hand their Material Symbols code point across', () {
    expect(
      duoGlassCodeGlitch(const Icon(Symbols.book_rounded)),
      Symbols.book_rounded.codePoint,
    );
    expect(
      duoGlassCodeGlitch(
        const Tooltip(message: 'x', child: Icon(Symbols.explore_rounded)),
      ),
      Symbols.explore_rounded.codePoint,
    );
    expect(duoGlassCodeGlitch(const SizedBox()), 0);
    expect(duoBackCodeGlitch, Symbols.chevron_left_rounded.codePoint);
    expect(const DuoGlassTabGlitch(code: 1, label: 'a').toMap(), {
      'code': 1,
      'label': 'a',
    });
  });
}
