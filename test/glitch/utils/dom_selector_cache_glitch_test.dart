import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart';
import 'package:mangayomi/utils/extensions/dom_extensions.dart';

void main() {
  test('cached selectors answer like fresh ones, also from a root element', () {
    final doc = parse(
      '<div class="a"><a href="1">x</a><a href="2">y</a></div>'
      '<p class="a"><a href="3">z</a></p>',
    );
    final first = doc.select('.a > a')!.map((e) => e.attributes['href']);
    final again = doc.select('.a > a')!.map((e) => e.attributes['href']);
    expect(first, ['1', '2', '3']);
    expect(again, first);
    expect(doc.selectFirst('p:not(.b) a')?.text, 'z');
    expect(doc.selectFirst('p:not(.b) a')?.text, 'z');
    final div = doc.selectFirst('div')!;
    expect(div.select('a')!.length, 2);
    expect(div.selectFirst('a:nth-child(2)')?.text, 'y');
    expect(doc.documentElement!.select('a')!.length, 3);
    expect(parse('<i>q</i>').select('b'), isEmpty);
  });
}
