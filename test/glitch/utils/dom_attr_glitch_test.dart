import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' show parse;
import 'package:mangayomi/eval/javascript/service.dart';
import 'package:mangayomi/models/source.dart';
import 'package:mangayomi/utils/extensions/dom_extensions.dart';

const _html =
    '<div><a href="/x?a=1&amp;b=2">L</a>'
    '<img src="/i.png?q=1&amp;r=2" data-src="/d.png?x&amp;y" img="/m.png?p&amp;q">'
    '<span title="say &quot;hi&quot;&nbsp;now"></span></div>';

void main() {
  test('getSrc, getHref, getDataSrc and getImg decode like attr()', () {
    final div = parse(_html).selectFirst('div')!;
    expect(div.getHref, '/x?a=1&b=2');
    expect(div.getHref, div.selectFirst('a')!.attr('href'));
    expect(div.getSrc, '/i.png?q=1&r=2');
    expect(div.getDataSrc, '/d.png?x&y');
    expect(div.getImg, '/m.png?p&q');
    expect(attrValueGlitch('say &quot;hi&quot;&nbsp;now'), 'say "hi" now');
    expect(attrValueGlitch('a&amp;amp;b'), 'a&amp;b');
    expect(parse('<p>no</p>').selectFirst('p')!.getSrc, '');
  });

  test('JS getters return the decoded value', () async {
    final service = JsExtensionService(
      Source(id: 41, name: 'attr')
        ..sourceCode =
            '''
      class DefaultExtension extends MProvider {
        getPopular(page) {
          const div = new Document('$_html').selectFirst("div");
          return {list: [{name: JSON.stringify({
            href: div.getHref, src: div.getSrc, dataSrc: div.getDataSrc, img: div.getImg,
          })}], hasNextPage: false};
        }
      }
    ''',
    );
    try {
      final popular = await service.getPopular(1);
      expect(jsonDecode(popular.list.single.name!), {
        'href': '/x?a=1&b=2',
        'src': '/i.png?q=1&r=2',
        'dataSrc': '/d.png?x&y',
        'img': '/m.png?p&q',
      });
    } finally {
      service.dispose();
    }
    await Future<void>.delayed(Duration.zero);
  });
}
